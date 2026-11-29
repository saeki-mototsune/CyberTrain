# The MySQL driver on its own (docs/design.md D100): a program that loads
# cybertrain/db/mysql/session and nothing else of the framework (no
# DB::Error, no Cast, no cybertrain/net, no spinel-http, no test harness)
# builds, runs a session over a scripted stream, tells the driver's error
# classes apart, and connects for real to a port where nothing listens.
# It is what the driver must still do once it is spinel-mysql, a library of
# its own; script/check-mysql-driver checks the same boundary under CRuby.
require "cybertrain/db/mysql/session"

MySQL = Cybertrain::DB::MySQL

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

def frame(seq, payload)
  out = MySQL::Wire.int_le(payload.bytesize, 3)
  out << MySQL::Wire.int_le(seq, 1)
  out << payload
  out
end

# OK: `affected` rows changed, insert id `id`, these status flags, no warnings.
def ok_packet(affected, id, status)
  out = unhex("00")
  out << MySQL::Wire.lenenc_int(affected)
  out << MySQL::Wire.lenenc_int(id)
  out << MySQL::Wire.int_le(status, 2)
  out << MySQL::Wire.int_le(0, 2)
  out
end

# COM_STMT_PREPARE's OK: statement `id`, no columns, `params` parameters.
def prepare_ok(id, params)
  out = unhex("00")
  out << MySQL::Wire.int_le(id, 4)
  out << MySQL::Wire.int_le(0, 2)
  out << MySQL::Wire.int_le(params, 2)
  out << unhex("000000")
  out
end

# One parameter's definition after a prepare OK with parameters: a
# MySQL 8.0 server's, from test/mysql_protocol.rb's recording.
PARAM_DEFINITION = "03646566000000013f000c3f00170000000580001f0000"

def err_packet(code, state, message)
  out = unhex("ff")
  out << MySQL::Wire.int_le(code, 2)
  out << "#"
  out << state
  out << message
  out
end

# Answers one chunk per read, and keeps what the client sent.
class ScriptStream < Cybertrain::DB::MySQL::Net::Stream
  def initialize
    @chunks = Array.new(0) { "" }
    @next_chunk = 0
    @sent = String.new
  end

  def answer(bytes)
    @chunks << bytes
    nil
  end

  def stream_read(max, timer)
    return "" if @next_chunk >= @chunks.size

    @next_chunk += 1
    @chunks[@next_chunk - 1]
  end

  def stream_write(data, timer)
    @sent << data
    nil
  end

  def stream_label
    "fake:3306"
  end

  def sent_bytes
    @sent.bytesize
  end
end

module Scripted
  def self.stream
    @stream
  end

  def self.stream=(stream)
    @stream = stream
  end
end

class ScriptedSession < Cybertrain::DB::MySQL::Session
  def open_packet_io(url)
    Cybertrain::DB::MySQL::PacketIO.new(Scripted.stream, 30, 120)
  end
end

def session_failure(session, sql)
  session.execute(sql)
  "nothing raised"
rescue Cybertrain::DB::MySQL::UniqueViolation => e
  "UniqueViolation: #{e.message}"
rescue Cybertrain::DB::MySQL::ConnectionLost => e
  "ConnectionLost: #{e.message}"
rescue Cybertrain::DB::MySQL::Error => e
  "Error: #{e.message}"
end

stream = ScriptStream.new
stream.answer(frame(1, ok_packet(0, 0, 0x0002))) # the session settings
stream.answer(frame(1, prepare_ok(1, 1)) + frame(2, unhex(PARAM_DEFINITION)))
stream.answer(frame(1, ok_packet(3, 0, 0x0002)))
stream.answer(frame(1, prepare_ok(2, 1)) + frame(2, unhex(PARAM_DEFINITION)))
stream.answer(frame(1, ok_packet(1, 42, 0x0002)))
stream.answer(frame(1, prepare_ok(3, 0)))
stream.answer(frame(1, err_packet(1062, "23000", "Duplicate entry '1' for key 't.PRIMARY'")))
Scripted.stream = stream

session = ScriptedSession.new("mysql://app:s3cret-pw@10.0.0.5:3306/shop?ssl_mode=disabled")
puts "open: #{!session.closed?}"
rows = session.execute("UPDATE t SET n = ? WHERE n > 0", [7])
puts "update: #{rows.size} rows, #{session.changes} changed"
session.execute("INSERT INTO t (b) VALUES (?)", [Cybertrain::DB::MySQL::Blob.new("a\u0000b")])
puts "insert: id #{session.last_insert_id}"
puts session_failure(session, "INSERT INTO t (id) VALUES (1)")
puts "still open: #{!session.closed?}, statements #{session.statements_run}"
session.close
puts "closed: #{session.closed?}"
puts session_failure(session, "SELECT 1")

puts "datetime: #{Cybertrain::DB::MySQL::Session.sql_datetime(Time.at(86_400, 250_000).utc)}"
puts "epoch: #{Cybertrain::DB::MySQL::Session.epoch_us("1969-12-31 23:59:59.500000")}"
puts "url: #{Cybertrain::DB::MySQL::Url.parse("mysql://app:s3cret-pw@[::1]:3307/shop").inspect}"

# Nothing listens on port 1: a refused connect is ConnectionLost, named by
# host:port and without the password.
begin
  Cybertrain::DB::MySQL::Session.new("mysql://app:s3cret-pw@127.0.0.1:1/shop?ssl_mode=disabled&connect_timeout=5")
  puts "refused: nothing raised"
rescue Cybertrain::DB::MySQL::ConnectionLost => e
  puts "refused: ConnectionLost: #{e.message}"
end
