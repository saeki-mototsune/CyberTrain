require "stringio"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/scheduler"
require "cybertrain/websocket"
require "cybertrain/shared_clock"
require "cybertrain/test/websocket_receiver"
require "cybertrain/test"
require_relative "support/tables"
require_relative "support/services"
require_relative "support/processes"

# The scheduler's and the feeds' leases across processes on one MySQL
# database (docs/design.md D174), against the server
# CYBERTRAIN_TEST_MYSQL_URL names. This program runs itself again as
# children (MultiProcess), as processes on their own hosts would:
#
# - two schedulers with a 2 s lease and a task that runs 4 s each time it
#   is due: the leader's renewer keeps the lease while the task runs, so
#   the other process never runs the task beside it (ct_task_runs holds
#   each run's process, start and end);
# - two processes subscribed to one feed with a 2 s lease: one connects,
#   the other waits; once the first is killed (no stop, no release) the
#   other connects after the lease runs out (ct_feed_sessions holds each
#   connection's process, written by on_open).

DB = Cybertrain::DB
Cast = Cybertrain::Cast
S = Cybertrain::Scheduler
WS = Cybertrain::WebSocket

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

Cybertrain.logger = Cybertrain::Logger.new(ENV.fetch("LEASES_MULTI_LOG", "").empty? ? StringIO.new : STDERR)

MODE_FLAG = "LEASES_MULTI_MODE"
FEED_URL_FLAG = "LEASES_MULTI_FEED_URL"
SCHEDULER_SECONDS = 15

def micros
  Process.clock_gettime(Process::CLOCK_REALTIME, :microsecond)
end

def mono_now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

S.every(1, "slow") do
  started = micros
  sleep 4
  DB.with do |c|
    c.execute("INSERT INTO ct_task_runs (pid, started_us, ended_us) VALUES (?, ?, ?)",
              Cast.binds(Process.pid, started, micros))
  end
end

def stop_asked?
  rows = DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM ct_stop") }
  Cast.int(rows[0]["n"]) > 0
end

if MultiProcess.child?
  DB.connect(URL, size: 3)
  if ENV.fetch(MODE_FLAG, "") == "scheduler"
    config = Cybertrain::Config.new
    config.scheduler_interval = 1
    config.scheduler_lease_ttl = 2
    S.start!(config)
    sleep SCHEDULER_SECONDS
    S.stop!
  else
    WS.feed_lease_ttl = 2
    WS.subscribe("quotes", ENV.fetch(FEED_URL_FLAG, ""), allow_private: true)
      .on_open do |conn|
        DB.with { |c| c.execute("INSERT INTO ct_feed_sessions (pid, opened_us) VALUES (?, ?)", Cast.binds(Process.pid, micros)) }
      end
      .on_message { |conn, data| nil }
    WS.start!(Cybertrain::Config.new, only: ["quotes"])
    ends_at = mono_now + 60.0
    sleep 0.2 while !stop_asked? && mono_now < ends_at
    WS.stop!
  end
  exit(0)
end

OWN_TABLES = ["ct_task_runs", "ct_feed_sessions", "ct_stop"]

def fresh_db
  MySQLServices.fresh_db(URL, OWN_TABLES)
  DB.with do |c|
    c.execute("CREATE TABLE ct_task_runs (id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, pid BIGINT NOT NULL, " \
              "started_us BIGINT NOT NULL, ended_us BIGINT NOT NULL)")
    c.execute("CREATE TABLE ct_feed_sessions (id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, pid BIGINT NOT NULL, " \
              "opened_us BIGINT NOT NULL)")
    c.execute("CREATE TABLE ct_stop (id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY)")
  end
  nil
end

def count(sql)
  rows = DB.with { |c| c.execute(sql) }
  Cast.int(rows[0]["n"])
end

def await_count(sql, at_least, wait)
  ends_at = mono_now + wait
  while mono_now < ends_at
    return true if count(sql) >= at_least

    sleep 0.1
  end
  count(sql) >= at_least
end

# The most task runs that overlapped at one instant.
def max_task_overlap
  rows = DB.with { |c| c.execute("SELECT started_us, ended_us FROM ct_task_runs") }
  best = 0
  rows.each do |r|
    at = Cast.int(r["started_us"])
    n = 0
    rows.each { |o| n += 1 if Cast.int(o["started_us"]) <= at && at < Cast.int(o["ended_us"]) }
    best = n if n > best
  end
  best
end

test "a task longer than the scheduler's lease never runs in two processes at once" do
  fresh_db
  ENV[MODE_FLAG] = "scheduler"
  MultiProcess.run(2)
  ENV.delete(MODE_FLAG)
  # Two runs at least (4 s each in 15 s), and never side by side.
  runs = count("SELECT COUNT(*) AS n FROM ct_task_runs")
  assert runs >= 2, "#{runs} task runs"
  assert_equal 1, max_task_overlap
end

test "one process runs a feed; another takes it over once the first is killed" do
  fresh_db
  rx = Cybertrain::Test::WebSocketReceiver.new(max: 4, accept_window: 60.0, read_timeout: 60.0)
  rx.start
  ENV[MODE_FLAG] = "feed"
  ENV[FEED_URL_FLAG] = rx.url("/quotes")
  pids = MultiProcess.start(2)
  ENV.delete(MODE_FLAG)
  ENV.delete(FEED_URL_FLAG)
  sessions = "SELECT COUNT(*) AS n FROM ct_feed_sessions"
  assert await_count(sessions, 1, 15.0)
  # The other process waits: its standby retries find the lease renewed.
  sleep 6.0
  assert_equal 1, count(sessions)
  rows = DB.with { |c| c.execute("SELECT pid FROM ct_feed_sessions") }
  first = Cast.int(rows[0]["pid"])
  other = pids[0] == first ? pids[1] : pids[0]
  # Killed: no stop!, no release. The lease runs out after 2 s, and the
  # other process connects at its next try.
  Process.kill("KILL", first)
  Process.waitpid2(first)
  assert await_count(sessions, 2, 15.0)
  assert_equal 2, count("SELECT COUNT(DISTINCT pid) AS n FROM ct_feed_sessions")
  assert_equal 1, count("SELECT COUNT(*) AS n FROM ct_feed_sessions WHERE pid = #{other}")
  DB.with { |c| c.execute("INSERT INTO ct_stop () VALUES ()") }
  MultiProcess.wait_all([other])
  rx.stop
end

Cybertrain::Test.run!
