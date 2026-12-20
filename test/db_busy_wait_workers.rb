# Lock waits with two workers and mixed traffic (saeki-mototsune/CyberTrain#431).
#
# A statement waiting for SQLite's write lock waits inside an offloaded call,
# on one of Spinel's offload pool threads (test/db_busy_wait.rb). Spinel adds
# a pool thread only when it counts none idle, and it counts a thread it has
# just woken as idle until that thread runs: a burst of calls could queue a
# call behind waits that held every pool thread. When the queued call was
# the lock holder's next statement, the holder could not reach its COMMIT
# until a waiter gave up at the busy handler's limit, 5 s later, and every
# writer stalled meanwhile ("database is locked" on BEGIN IMMEDIATE, and on
# a statement inside a transaction that had already begun). The busy
# handler now gives its pool thread back every millisecond and the
# Connection calls again, behind the queued call (cybertrain/db/sqlite_ffi.rb).
#
# The first test is the shape of the report (requests on two workers, reads,
# BEGIN IMMEDIATE writes, a log writer thread on its own file); before the
# fix about one run in a hundred stalled, so it guards rather than proves.
#
# SPINEL_WORKERS is read when the first Thread.new starts the scheduler, so
# it is set before anything else (spikes/NOTES.md rule 22).
ENV["SPINEL_WORKERS"] = "2"

require "stringio"
require "cybertrain/db"
require "cybertrain/test"

# This program links SQLite through FFI, so it cannot run under CRuby: its
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

DB = Cybertrain::DB

WORKERS_PATH = "tmp/db_busy_wait_workers_test.sqlite3"
WORKERS_LOG_PATH = "tmp/db_busy_wait_workers_log.sqlite3"

def reset_workers_files
  Dir.mkdir("tmp") unless Dir.exist?("tmp")
  [WORKERS_PATH, WORKERS_LOG_PATH].each do |path|
    [path, path + "-wal", path + "-shm"].each { |f| File.delete(f) if File.exist?(f) }
  end
end

def workers_clock
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def connect_workers_db
  reset_workers_files
  DB.connect(WORKERS_PATH, size: 4)
  DB.with do |c|
    c.exec_script("CREATE TABLE issues (id INTEGER PRIMARY KEY, fp TEXT UNIQUE, n INTEGER); " \
                  "CREATE TABLE events (id INTEGER PRIMARY KEY, issue_id INTEGER, body TEXT);")
  end
end

# One request: two reads on connections of their own, then an upsert and an
# insert in one BEGIN IMMEDIATE transaction. Answers the error message, or "".
def ingest(i)
  issues = DB.with { |c| c.execute("SELECT id, n FROM issues ORDER BY id LIMIT 50") }
  events = DB.with { |c| c.execute("SELECT id, body FROM events ORDER BY id DESC LIMIT 200") }
  DB.transaction(immediate: true) do |c|
    c.execute("INSERT INTO issues (fp, n) VALUES (?, 1) ON CONFLICT(fp) DO UPDATE SET n = n + 1", ["fp#{i % 7}"])
    c.execute("INSERT INTO events (issue_id, body) VALUES (?, ?)", [i, "x" * (issues.size + events.size)])
  end
  ""
rescue DB::Error => e
  e.message
end

test "mixed requests on two workers never wait out the busy limit" do
  connect_workers_db
  log_db = DB::Connection.new(WORKERS_LOG_PATH)
  log_db.exec_script("CREATE TABLE logs (id INTEGER PRIMARY KEY, line TEXT);")
  lines = Thread::Queue.new
  writer = Thread.new do
    while (line = lines.pop) != "stop"
      log_db.execute("INSERT INTO logs (line) VALUES (?)", [line])
    end
  end

  errors = []
  slowest = 0.0
  lock = Mutex.new
  4.times do |round|
    # A thread per request, eight at a time, as the HTTP server starts one
    # per connection.
    slots = Thread::Queue.new
    8.times { slots << 1 }
    threads = []
    200.times do |i|
      slots.pop
      threads << Thread.new(i) do |n|
        started = workers_clock
        message = ingest(n)
        took = workers_clock - started
        lock.synchronize do
          errors << message unless message.empty?
          slowest = took if took > slowest
        end
        lines << "round #{round} request #{n}"
        slots << 1
      end
    end
    threads.each(&:join)
  end
  lines << "stop"
  writer.join

  assert_equal [], errors
  # The stall waited out the busy handler's 5 s limit; a request that is
  # only slow (the CRuby preview on a loaded runner took 2.1 s once) is
  # not it.
  assert slowest < 4.0, "the slowest request took #{slowest.round(3)} s"
  count = DB.with { |c| c.execute("SELECT count(*) AS n FROM events") }
  assert_equal 800, count[0]["n"].to_i
  log_db.close
  DB.disconnect
end

# The holder keeps the write lock for `hold` seconds after its first write.
def hold_lock(log, hold)
  Thread.new do
    DB.transaction(immediate: true) do |c|
      c.execute("INSERT INTO events (issue_id, body) VALUES (?, ?)", [0, "holder"])
      log << "locked"
      sleep hold
    end
    log << "committed"
  end
end

def wait_until_locked(log)
  tries = 0
  while log.empty? && tries < 1000
    sleep 0.001
    tries += 1
  end
  nil
end

# A wait cut into slices is still one wait in DB.busy_stats, as long as the
# lock was held, with no timeout.
test "a sliced wait counts as one wait" do
  connect_workers_db
  log = []
  holder = hold_lock(log, 0.3)
  wait_until_locked(log)
  DB.reset_busy_stats
  started = workers_clock
  DB.with { |c| c.execute("INSERT INTO events (issue_id, body) VALUES (?, ?)", [1, "waiter"]) }
  waited = workers_clock - started
  holder.join

  assert waited < 2.0, "the waiter took #{waited.round(2)} s"
  stats = DB.busy_stats
  assert_equal 1, stats.busy_waits
  assert_equal 0, stats.busy_timeouts
  assert stats.busy_wait_seconds > 0.15, "counted #{stats.busy_wait_seconds} s of a 0.3 s hold"
  assert_equal stats.busy_wait_seconds, stats.busy_max_wait
  DB.disconnect
end

# A wait past Connection::LOCK_WAIT_REPORT_AFTER logs one warning naming the
# waiting statement and the transaction that holds the lock, with its last
# statement.
test "a long lock wait logs the transactions that are open" do
  connect_workers_db
  saved = Cybertrain.logger
  out = StringIO.new
  Cybertrain.logger = Cybertrain::Logger.new(out, :info)
  log = []
  holder = hold_lock(log, DB::Connection::LOCK_WAIT_REPORT_AFTER + 0.5)
  wait_until_locked(log)
  DB.with { |c| c.execute("INSERT INTO events (issue_id, body) VALUES (?, ?)", [2, "patient"]) }
  holder.join
  Cybertrain.logger = saved

  text = out.string
  assert text.scan("SQLite lock wait passed").size == 1, text
  assert_includes text, "sql: INSERT INTO events (issue_id, body) VALUES (?, ?)); open transactions: connection "
  assert_includes text, "transaction open "
  assert_includes text, "last statement "
  DB.disconnect
end

Cybertrain::Test.run!
