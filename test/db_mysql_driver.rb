# The MySQL Connection over a scripted session: no server, no sockets. A
# subclass of the driver's Session replaces Session#open_packet_io, the one
# place a session's stream is opened, with a PacketIO over StallStream,
# whose answers come one chunk per read and where a chunk can be a stall
# (Net::TimeoutError, the read_timeout passed) followed by what the server
# sends once it recovers; a subclass of the Connection opens that session
# (Connection#open_mysql_session), so the adapter's own part, the driver's
# errors raised as cybertrain's and the binds, runs too.
# Each answer is framed as MySQL frames it, in the layout of the packets
# spinel-mysql's test/protocol.rb recorded from a MySQL 8.0 server.
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/test"

DB = Cybertrain::DB
Wire = SpinelMysql::Wire

# Binary-tagged, as a socket's bytes are.
def unhex(text)
  s = text.to_s
  out = "0" * (s.bytesize / 2)
  out.force_encoding("BINARY")
  i = 0
  while i < out.bytesize
    out.setbyte(i, s.byteslice(2 * i, 2).to_i(16))
    i += 1
  end
  out
end

def hex(s)
  out = String.new
  i = 0
  while i < s.bytesize
    out << (s.getbyte(i) + 256).to_s(16).byteslice(1, 2)
    i += 1
  end
  out
end

def binary(text)
  out = String.new
  out << text.to_s
  out.force_encoding("BINARY")
  out
end

def frame(seq, payload)
  out = Wire.int_le(payload.bytesize, 3)
  out << Wire.int_le(seq, 1)
  out << payload
  out
end

# An OK packet: no rows changed, no insert id, these status flags
# (0x0002 autocommit, 0x0001 in a transaction), no warnings.
def ok_packet(status)
  out = unhex("000000")
  out << Wire.int_le(status, 2)
  out << Wire.int_le(0, 2)
  out
end

# COM_STMT_PREPARE's OK: statement `id`, no columns, no parameters.
def prepare_ok(id)
  out = unhex("00")
  out << Wire.int_le(id, 4)
  out << Wire.int_le(0, 2)
  out << Wire.int_le(0, 2)
  out << unhex("000000")
  out
end

def err_packet(code, state, message)
  out = unhex("ff")
  out << Wire.int_le(code, 2)
  out << "#"
  out << binary(state)
  out << binary(message)
  out
end

class StallStream < SpinelMysql::Net::Stream
  def initialize
    @chunks = Array.new(0) { "" }
    @stalls = Array.new(0) { false }
    @next_chunk = 0
    @sent = String.new
  end

  def answer(bytes)
    @chunks << bytes
    @stalls << false
    nil
  end

  def stall
    @chunks << ""
    @stalls << true
    nil
  end

  def stream_read(max, timer)
    return "" if @next_chunk >= @chunks.size

    i = @next_chunk
    @next_chunk += 1
    raise SpinelMysql::Net::TimeoutError, "fake:3306: reading timed out after 30s" if @stalls[i]

    @chunks[i]
  end

  def stream_write(data, timer)
    @sent << data
    nil
  end

  def stream_close
    nil
  end

  def stream_label
    "fake:3306"
  end

  def stall_sent
    @sent
  end

  def chunks_left
    @chunks.size - @next_chunk
  end
end

# The stream the next ScriptedConnection runs over.
module Scripted
  def self.stream
    @stream
  end

  def self.stream=(stream)
    @stream = stream
  end
end

class ScriptedSession < SpinelMysql::Session
  def open_packet_io(url)
    SpinelMysql::PacketIO.new(Scripted.stream, 30, 120)
  end
end

class ScriptedConnection < Cybertrain::DB::Connection
  def open_mysql_session(target)
    ScriptedSession.new(target)
  end
end

URL_TEXT = "mysql://app:s3cret-pw@10.0.0.5:3306/shop?ssl_mode=disabled"

# A stream whose first answer is the session settings' OK.
def session_stream
  stream = StallStream.new
  stream.answer(frame(1, ok_packet(0x0002)))
  Scripted.stream = stream
  stream
end

def failure(conn, sql)
  got = "nothing raised"
  begin
    conn.execute(sql)
  rescue Cybertrain::DB::Error => e
    got = "#{e.class.name}: #{e.message}"
  end
  got
end

# COM_PING as the client frames it.
PING_REQ = "010000000e"

test "a statement stopped by KILL QUERY is a StatementTimeout; a closed connection opens and runs nothing" do
  stream = session_stream
  stream.answer(frame(1, prepare_ok(1)))
  stream.answer(frame(1, err_packet(1317, "70100", "Query execution was interrupted")))
  conn = ScriptedConnection.new(URL_TEXT)
  assert_equal "Cybertrain::DB::StatementTimeout: Query execution was interrupted (MySQL 1317, 70100) (sql: SELECT 1)",
               failure(conn, "SELECT 1")
  conn.close
  assert_equal "connection closed (sql: SELECT 1)", assert_raises(DB::NotConnected) { conn.exec_script("SELECT 1") }
  assert_equal "connection closed (begin!)", assert_raises(DB::NotConnected) { conn.begin! }
  assert_equal "connection closed (commit!)", assert_raises(DB::NotConnected) { conn.commit! }
end

test "a ping that times out after an error inside a transaction closes the connection" do
  stream = session_stream
  stream.answer(frame(1, ok_packet(0x0003))) # BEGIN
  stream.answer(frame(1, prepare_ok(1)))
  stream.answer(frame(1, err_packet(1062, "23000", "Duplicate entry '1' for key 't.PRIMARY'")))
  stream.stall # the ping's answer, past read_timeout
  # What the server sends once it recovers: the ping's OK, late, then what a
  # ROLLBACK would get. None of it may be read as another command's answer.
  stream.answer(frame(1, ok_packet(0x0003)))
  stream.answer(frame(1, ok_packet(0x0002)))
  conn = ScriptedConnection.new(URL_TEXT)
  conn.begin!
  assert_equal "Cybertrain::DB::UniqueViolation: Duplicate entry '1' for key 't.PRIMARY' (MySQL 1062, 23000) " \
               "(sql: INSERT INTO t (id) VALUES (1))",
               failure(conn, "INSERT INTO t (id) VALUES (1)")
  assert_equal true, conn.closed?
  # Nothing was sent after the ping, and the late answers stay unread.
  assert hex(stream.stall_sent).end_with?(PING_REQ), "the ping is the last thing sent"
  assert_equal 2, stream.chunks_left
  # What DB.transaction's rescue and Pool#check_in then do: nothing is open
  # on a closed connection, so nothing is sent.
  assert_nil conn.rollback!
  assert_equal :clean, conn.abandon_transaction!
  assert_equal 2, stream.chunks_left
  assert_equal "Cybertrain::DB::NotConnected: connection closed (sql: SELECT 1)", failure(conn, "SELECT 1")
end

test "a ping that answers OK after an error inside a transaction keeps the connection" do
  stream = session_stream
  stream.answer(frame(1, ok_packet(0x0003))) # BEGIN
  stream.answer(frame(1, prepare_ok(1)))
  stream.answer(frame(1, err_packet(1062, "23000", "Duplicate entry '1' for key 't.PRIMARY'")))
  stream.answer(frame(1, ok_packet(0x0003))) # the ping: the transaction is still open
  stream.answer(frame(1, ok_packet(0x0002))) # ROLLBACK
  conn = ScriptedConnection.new(URL_TEXT)
  conn.begin!
  assert_includes failure(conn, "INSERT INTO t (id) VALUES (1)"), "UniqueViolation"
  assert_equal false, conn.closed?
  assert_equal :rolled_back, conn.abandon_transaction!
  assert_equal 0, stream.chunks_left
end

# A statement the server refuses with ERR `code` when it is prepared.
def refused(code, state, message)
  session_stream.answer(frame(1, err_packet(code, state, message)))
  failure(ScriptedConnection.new(URL_TEXT), "UPDATE t SET n = 1")
end

test "each of the driver's errors is raised as cybertrain's class of the same name, with its message" do
  assert_equal "Cybertrain::DB::UniqueViolation: Duplicate entry '1' for key 't.PRIMARY' (MySQL 1062, 23000) " \
               "(sql: UPDATE t SET n = 1)", refused(1062, "23000", "Duplicate entry '1' for key 't.PRIMARY'")
  assert_equal "Cybertrain::DB::ForeignKeyViolation: Cannot add or update a child row (MySQL 1452, 23000) " \
               "(sql: UPDATE t SET n = 1)", refused(1452, "23000", "Cannot add or update a child row")
  assert_equal "Cybertrain::DB::Deadlock: Deadlock found when trying to get lock (MySQL 1213, 40001) " \
               "(sql: UPDATE t SET n = 1)", refused(1213, "40001", "Deadlock found when trying to get lock")
  assert_equal "Cybertrain::DB::LockTimeout: Lock wait timeout exceeded (MySQL 1205, HY000) " \
               "(sql: UPDATE t SET n = 1)", refused(1205, "HY000", "Lock wait timeout exceeded")
  assert_equal "Cybertrain::DB::ConnectionLost: Server shutdown in progress (MySQL 1053, 08S01) " \
               "(sql: UPDATE t SET n = 1)", refused(1053, "08S01", "Server shutdown in progress")
  assert_equal "Cybertrain::DB::Error: Table 'shop.t' doesn't exist (MySQL 1146, 42S02) " \
               "(sql: UPDATE t SET n = 1)", refused(1146, "42S02", "Table 'shop.t' doesn't exist")
end

test "a URL that does not parse is a DB::NotConnected naming the fault, without the password" do
  got = "nothing raised"
  begin
    Cybertrain::DB::Connection.new("mysql://app:s3cret-pw@db.internal:99999/shop")
  rescue Cybertrain::DB::Error => e
    got = "#{e.class.name}: #{e.message}"
  end
  assert got.start_with?("Cybertrain::DB::NotConnected: MySQL URL: "), got
  assert !got.include?("s3cret-pw"), got
end

test "a log record names the URL's database, and nothing for a URL without one or that does not parse" do
  assert_equal "shop", Cybertrain::DB::Connection.database_label(URL_TEXT)
  assert_equal "", Cybertrain::DB::Connection.database_label("mysql://app@db.internal")
  assert_equal "", Cybertrain::DB::Connection.database_label("mysql://app:s3cret-pw@db.internal:99999/shop")
end

def blob_bytes_of(value)
  case value
  when SpinelMysql::Blob then value.blob_bytes
  else ""
  end
end

test "the adapter's binds: a DB::Blob as the driver's Blob, a Time as UTC text, true and false as 1 and 0" do
  wire = Cybertrain::DB::Connection.wire_binds([Cybertrain::DB::Blob.new("a\u0000b"), Time.at(86_400, 250_000).utc,
                                                 true, false, nil, 7, 1.5, "s"])
  assert_equal "SpinelMysql::Blob", wire[0].class.name
  assert_equal "a\u0000b", blob_bytes_of(wire[0])
  assert_equal "1970-01-02 00:00:00.250000", wire[1].to_s
  assert_equal [1, 0], [wire[2], wire[3]]
  assert_nil wire[4]
  assert_equal [7, 1.5, "s"], [wire[5], wire[6], wire[7]]
end

# The driver answers a DECIMAL as a Float, and the server compares a text
# parameter with one as doubles, so the column is refused until both are
# dealt with (docs/design.md D187).
test "an exact_decimal column is refused by the MySQL DDL" do
  message = assert_raises("ArgumentError") do
    DB::MySQL::DDL.column_sql("total", :exact_decimal, false, nil, 0, 18, 2)
  end
  assert_includes message, "total: exact_decimal columns are SQLite only"
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- its ScriptedConnection subclasses the MySQL DB::Connection, whose initialize the SQLite driver other tests load redefines (D143)
