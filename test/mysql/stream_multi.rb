require "stringio"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/streams"
require "cybertrain/test"
require_relative "support/tables"
require_relative "support/services"
require_relative "support/processes"

# Stream delivery across processes on one MySQL database (docs/design.md
# D173), against the server CYBERTRAIN_TEST_MYSQL_URL names. WRITERS
# children broadcast inside transactions of varying length, rolling back
# one in ROLLBACK_EVERY; this process, which broadcasts nothing itself,
# polls and delivers to a subscriber meanwhile. Every committed message
# must reach the subscriber exactly once, in increasing id order, and no
# rolled-back one. Before D173 a message whose transaction committed after
# a later one's was passed by the cursor and never delivered.

DB = Cybertrain::DB
Stream = Cybertrain::Stream
Cast = Cybertrain::Cast

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

WRITERS = 3
PER_WRITER = 60
ROLLBACK_EVERY = 7

# Broadcasts `payload` in a transaction held open for `hold` seconds, then
# commits, or rolls back when `keep` is false.
def held_broadcast(payload, hold, keep)
  DB.transaction do
    Stream.broadcast("s", payload)
    sleep hold
    raise Cybertrain::DB::Rollback unless keep
  end
  nil
end

if MultiProcess.child?
  DB.connect(URL, size: 2)
  me = MultiProcess.index
  n = 0
  while n < PER_WRITER
    # 0 to 40 ms, different per writer and message, so commits cross.
    hold = ((n * 7 + me * 13) % 5) * 0.01
    held_broadcast("w#{me}-#{n}", hold, n % ROLLBACK_EVERY != ROLLBACK_EVERY - 1)
    n += 1
  end
  DB.with { |c| c.execute("INSERT INTO ct_writers_done (writer) VALUES (?)", [me]) }
  exit(0)
end

def fresh_db
  MySQLServices.fresh_db(URL, ["ct_writers_done"])
  DB.with { |c| c.execute("CREATE TABLE ct_writers_done (writer INT NOT NULL PRIMARY KEY)") }
  Stream.install!
  Stream::Poller.reset!
  nil
end

def drain(sub, into)
  while true
    msg = sub.stream_pop(0.0)
    break if msg.nil?

    into << msg
  end
  nil
end

test "every committed broadcast of #{WRITERS} writer processes is delivered once, in id order" do
  fresh_db
  Stream::Gaps.set_limits(0.5, 10.0)
  hub = Stream::Hub.new(100_000)
  sub = hub.subscribe(["s"])
  got = Array.new(0) { Stream::Message.new(0, "", "") }
  pids = MultiProcess.start(WRITERS)
  done = 0
  while done < WRITERS
    Stream::Poller.run_once(hub)
    drain(sub, got)
    sleep 0.02
    rows = DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM ct_writers_done") }
    done = Cast.int(rows[0]["n"])
  end
  MultiProcess.wait_all(pids)
  # The last gaps settle after the grace.
  20.times do
    Stream::Poller.run_once(hub)
    drain(sub, got)
    sleep 0.1
  end
  rows = DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM cybertrain_messages") }
  committed = Cast.int(rows[0]["n"])
  kept_per_writer = PER_WRITER - PER_WRITER / ROLLBACK_EVERY
  assert_equal WRITERS * kept_per_writer, committed
  assert_equal committed, got.size
  ids = Array.new(0) { 0 }
  payloads = Array.new(0) { "" }
  got.each do |m|
    ids << m.message_id
    payloads << m.message_payload
  end
  assert_equal ids.sort, ids
  assert_equal ids.uniq.size, ids.size
  assert_equal payloads.uniq.size, payloads.size
  refute payloads.include?("w0-6")
  assert payloads.include?("w0-7")
  assert Stream::Gaps.late_ids.empty?
end

Cybertrain::Test.run!
