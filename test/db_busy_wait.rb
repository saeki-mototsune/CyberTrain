# A writer waiting for SQLite's write lock must not hold the OS worker that
# the lock holder needs to finish (saeki-mototsune/CyberTrain#134). With one
# worker, every green thread runs on the same OS thread: a busy wait inside
# the SQLite call (the old busy handler slept there for up to about 5 s)
# keeps the holder from ever reaching its COMMIT, so the waiter gave up with
# "database is locked" and every other request stalled meanwhile. The busy
# handler waits in C again, but inside an `offload: true` call
# (cybertrain/db/sqlite_ffi.rb), which runs on a pool thread while the
# worker runs the holder (spikes/NOTES.md rule 80).
#
# SPINEL_WORKERS is read when the first Thread.new starts the scheduler, so
# it is set before anything else (spikes/NOTES.md rule 22).
ENV["SPINEL_WORKERS"] = "1"

require "stringio"
require "cybertrain/db"
require "cybertrain/logger"
require "cybertrain/test"

# This program links SQLite through FFI, so it cannot run under CRuby: its
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

DB = Cybertrain::DB

BUSY_PATH = "tmp/db_busy_wait_test.sqlite3"

def reset_busy_file
  Dir.mkdir("tmp") unless Dir.exist?("tmp")
  [BUSY_PATH, BUSY_PATH + "-wal", BUSY_PATH + "-shm"].each do |f|
    File.delete(f) if File.exist?(f)
  end
end

def monotonic
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# The holder takes the write lock, then parks its green thread (as a request
# does on I/O inside a transaction) for HOLD seconds before it commits.
HOLD = 0.3

def start_holder(log, hold = HOLD)
  Thread.new do
    DB.transaction(immediate: true) do |c|
      c.execute("INSERT INTO events (who) VALUES (?)", ["holder"])
      log << "locked"
      sleep hold
    end
    log << "committed"
  end
end

def wait_for_lock(log)
  tries = 0
  while log.empty? && tries < 1000
    sleep 0.001
    tries += 1
  end
  nil
end

test "a write waiting for the lock lets the holder commit (one worker)" do
  reset_busy_file
  DB.connect(BUSY_PATH, size: 4)
  DB.with { |c| c.exec_script("CREATE TABLE events (id INTEGER PRIMARY KEY, who TEXT);") }
  log = []
  holder = start_holder(log)
  wait_for_lock(log)
  assert_equal ["locked"], log

  DB.reset_busy_stats
  started = monotonic
  DB.with { |c| c.execute("INSERT INTO events (who) VALUES (?)", ["waiter"]) }
  waited = monotonic - started
  holder.join

  # The waiter got the lock once the holder committed: about HOLD seconds,
  # never the busy handler's 5 s give-up.
  assert waited < 2.0, "the waiter took #{waited.round(2)} s"
  assert_equal ["locked", "committed"], log
  # DB.busy_stats saw one wait, retried every 100 us, about as long as the
  # waiter's own clock saw it (docs/design.md D108).
  stats = DB.busy_stats
  assert_equal 1, stats.busy_waits
  assert stats.busy_retries >= 1, "retries: #{stats.busy_retries}"
  assert stats.busy_wait_seconds > HOLD / 2, "counted #{stats.busy_wait_seconds} s of a #{HOLD} s hold"
  assert stats.busy_wait_seconds <= waited, "counted #{stats.busy_wait_seconds} s, waited #{waited} s"
  assert_equal stats.busy_wait_seconds, stats.busy_max_wait
  assert_equal 0, stats.busy_timeouts
  rows = DB.with { |c| c.execute("SELECT who FROM events ORDER BY id") }
  assert_equal ["holder", "waiter"], rows.map { |r| r["who"].to_s }
  DB.disconnect
end

test "BEGIN IMMEDIATE waiting for the lock lets the holder commit (one worker)" do
  reset_busy_file
  DB.connect(BUSY_PATH, size: 4)
  DB.with { |c| c.exec_script("CREATE TABLE events (id INTEGER PRIMARY KEY, who TEXT);") }
  log = []
  holder = start_holder(log)
  wait_for_lock(log)

  DB.reset_busy_stats
  started = monotonic
  DB.transaction(immediate: true) do |c|
    c.execute("INSERT INTO events (who) VALUES (?)", ["second"])
  end
  waited = monotonic - started
  holder.join

  assert waited < 2.0, "the second transaction took #{waited.round(2)} s"
  # The BEGIN waited; the INSERT and COMMIT inside it did not.
  assert_equal 1, DB.busy_stats.busy_waits
  rows = DB.with { |c| c.execute("SELECT who FROM events ORDER BY id") }
  assert_equal ["holder", "second"], rows.map { |r| r["who"].to_s }
  DB.disconnect
end

# Waiting still ends: a lock held past Connection::BUSY_WAIT_LIMIT (5 s)
# fails the waiter with SQLite's own message, as the busy handler did, and
# the holder, which ran meanwhile, commits.
test "a write gives up with database is locked after the wait limit" do
  reset_busy_file
  DB.connect(BUSY_PATH, size: 4)
  DB.with { |c| c.exec_script("CREATE TABLE events (id INTEGER PRIMARY KEY, who TEXT);") }
  log = []
  holder = start_holder(log, DB::Connection::BUSY_WAIT_LIMIT + 1.0)
  wait_for_lock(log)

  DB.reset_busy_stats
  # The wait passes Connection::LOCK_WAIT_REPORT_AFTER on the way: its
  # warning (test/db_busy_wait_workers.rb) goes here, not into the output.
  saved = Cybertrain.logger
  out = StringIO.new
  Cybertrain.logger = Cybertrain::Logger.new(out, :info)
  started = monotonic
  message = ""
  begin
    DB.with { |c| c.execute("INSERT INTO events (who) VALUES (?)", ["waiter"]) }
  rescue DB::StatementTimeout => e
    message = e.message
  end
  waited = monotonic - started
  holder.join
  Cybertrain.logger = saved
  assert_includes out.string, "SQLite lock wait passed"

  assert_includes message, "database is locked"
  assert waited >= DB::Connection::BUSY_WAIT_LIMIT, "gave up after #{waited.round(2)} s"
  assert_equal ["locked", "committed"], log
  # The wait that gave up is counted as a wait and as a timeout, with its
  # whole time.
  stats = DB.busy_stats
  assert_equal 1, stats.busy_waits
  assert_equal 1, stats.busy_timeouts
  assert stats.busy_wait_seconds >= DB::Connection::BUSY_WAIT_LIMIT - 0.01, "counted #{stats.busy_wait_seconds} s"
  assert stats.busy_max_wait >= DB::Connection::BUSY_WAIT_LIMIT - 0.01, "longest #{stats.busy_max_wait} s"
  rows = DB.with { |c| c.execute("SELECT who FROM events ORDER BY id") }
  assert_equal ["holder"], rows.map { |r| r["who"].to_s }
  DB.disconnect
end

# A statement that gets its lock at once never reaches the busy handler, so
# it leaves every counter as it was; DB.reset_busy_stats sets them to zero.
test "statements that do not wait leave the busy counters alone" do
  reset_busy_file
  DB.connect(BUSY_PATH, size: 4)
  DB.with { |c| c.exec_script("CREATE TABLE events (id INTEGER PRIMARY KEY, who TEXT);") }
  log = []
  holder = start_holder(log)
  wait_for_lock(log)
  DB.reset_busy_stats
  DB.with { |c| c.execute("INSERT INTO events (who) VALUES (?)", ["waiter"]) }
  holder.join
  before = DB.busy_stats
  assert_equal 1, before.busy_waits

  DB.with do |c|
    5.times { |i| c.execute("INSERT INTO events (who) VALUES (?)", ["alone #{i}"]) }
    c.execute("SELECT who FROM events")
  end
  DB.transaction(immediate: true) { |c| c.execute("DELETE FROM events WHERE who = ?", ["alone 0"]) }
  after = DB.busy_stats
  assert_equal before.busy_waits, after.busy_waits
  assert_equal before.busy_retries, after.busy_retries
  assert_equal before.busy_wait_seconds, after.busy_wait_seconds
  assert_equal before.busy_max_wait, after.busy_max_wait
  assert_equal 0, after.busy_timeouts

  DB.reset_busy_stats
  stats = DB.busy_stats
  assert_equal 0, stats.busy_waits
  assert_equal 0, stats.busy_retries
  assert_equal 0.0, stats.busy_wait_seconds
  assert_equal 0.0, stats.busy_max_wait
  assert_equal 0, stats.busy_timeouts
  DB.with { |c| c.execute("INSERT INTO events (who) VALUES (?)", ["after reset"]) }
  assert_equal 0, DB.busy_stats.busy_waits
  assert_equal 0, DB.busy_stats.busy_retries
  DB.disconnect
end

# In a rollback journal (a file database whose switch to WAL did not take)
# an autocommit write commits in its last step, which waits for readers to
# let go of the file. An INSERT ... RETURNING has a step after its first
# that returns the row; that later step is offloaded too, so the reader's
# green thread runs and finishes while the writer waits.
test "a RETURNING write's commit waiting for a reader lets it finish (rollback journal, one worker)" do
  reset_busy_file
  writer = DB::Connection.new(BUSY_PATH)
  writer.exec_script("PRAGMA journal_mode=DELETE")
  writer.exec_script("CREATE TABLE events (id INTEGER PRIMARY KEY, who TEXT);")
  assert_equal "delete", writer.journal_mode
  # The reader is a bare handle: a Connection would switch the file back to
  # WAL as it opens.
  scratch = DB::SQLite3.malloc(8)
  DB::SQLite3.sqlite3_open_v2(BUSY_PATH, scratch, DB::SQLite3::OPEN_READWRITE, nil)
  reader = DB::SQLite3.read_ptr(scratch)
  DB::SQLite3.free(scratch)
  DB::SQLite3.sqlite3_exec(reader, "BEGIN; SELECT count(*) FROM events;", nil, nil, nil)
  log = []
  holder = Thread.new do
    log << "reading"
    sleep HOLD
    DB::SQLite3.sqlite3_exec(reader, "COMMIT", nil, nil, nil)
    log << "done"
  end
  wait_for_lock(log)

  started = monotonic
  rows = writer.execute("INSERT INTO events (who) VALUES (?) RETURNING id", ["writer"])
  waited = monotonic - started
  holder.join

  # The commit came once the reader finished: about HOLD seconds, never the
  # busy handler's 5 s give-up.
  assert waited < 2.0, "the write took #{waited.round(2)} s"
  assert_equal 1, rows.size
  assert_equal ["reading", "done"], log
  assert_equal ["writer"], writer.execute("SELECT who FROM events").map { |r| r["who"].to_s }
  writer.close
  DB::SQLite3.sqlite3_close(reader)
end

Cybertrain::Test.run!
