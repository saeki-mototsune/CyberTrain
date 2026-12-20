require "stringio"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/job"
require "cybertrain/shared_clock"
require "cybertrain/test"
require_relative "support/tables"
require_relative "support/services"
require_relative "support/processes"

# Job claims across processes on one MySQL database (docs/design.md D172),
# against the server CYBERTRAIN_TEST_MYSQL_URL names. This program runs
# itself again as WORKERS children (MultiProcess), each claiming with
# Job.work_one in a loop until nothing has been due for a second, as a
# worker on its own host would. Each handler writes one row to
# ct_job_runs (its payload, the process, its start and end in
# microseconds), so the parent can check, from the rows alone, that every
# job ran exactly once, that the claims of an unlimited kind ran side by
# side in several processes, and that a kind limited to 2 never had a
# third run at once on any host.

DB = Cybertrain::DB
Job = Cybertrain::Job
Cast = Cybertrain::Cast

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

WORKERS = 4
FREE_JOBS = 200
PAID_JOBS = 24
PAID_LIMIT = 2

def micros
  Process.clock_gettime(Process::CLOCK_REALTIME, :microsecond)
end

def record_run(kind, payload, started)
  DB.with do |c|
    c.execute("INSERT INTO ct_job_runs (kind, payload, pid, started_us, ended_us) VALUES (?, ?, ?, ?, ?)",
              Cast.binds(kind, payload, Process.pid, started, micros))
  end
  nil
end

Job.handle("free") do |payload|
  started = micros
  sleep 0.01
  record_run("free", payload, started)
end

Job.handle("paid", concurrency: PAID_LIMIT) do |payload|
  started = micros
  sleep 0.05
  record_run("paid", payload, started)
end

if MultiProcess.child?
  DB.connect(URL, size: 2)
  idle = 0
  while idle < 20
    if Job.work_one(Cybertrain::SharedClock.shared_seconds)
      idle = 0
    else
      idle += 1
      sleep 0.05
    end
  end
  exit(0)
end

OWN_TABLES = ["ct_job_runs"]

def fresh_db
  MySQLServices.fresh_db(URL, OWN_TABLES)
  DB.with do |c|
    c.execute("CREATE TABLE ct_job_runs (id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, kind VARCHAR(32) NOT NULL, " \
              "payload VARCHAR(64) NOT NULL, pid BIGINT NOT NULL, started_us BIGINT NOT NULL, ended_us BIGINT NOT NULL)")
  end
  Job.install!
  nil
end

# The most runs of `kind` that overlapped at one instant.
def max_overlap(kind)
  rows = DB.with { |c| c.execute("SELECT started_us, ended_us FROM ct_job_runs WHERE kind = ?", [kind]) }
  starts = Array.new(0) { 0 }
  ends = Array.new(0) { 0 }
  rows.each do |r|
    starts << Cast.int(r["started_us"])
    ends << Cast.int(r["ended_us"])
  end
  best = 0
  i = 0
  while i < starts.size
    at = starts[i]
    n = 0
    j = 0
    while j < starts.size
      n += 1 if starts[j] <= at && at < ends[j]
      j += 1
    end
    best = n if n > best
    i += 1
  end
  best
end

def count(sql)
  rows = DB.with { |c| c.execute(sql) }
  Cast.int(rows[0]["n"])
end

test "jobs claimed by #{WORKERS} processes each run exactly once, side by side, within the kind's limit" do
  fresh_db
  i = 0
  while i < FREE_JOBS
    Job.enqueue("free", "f#{i}", run_at: Time.at(1000))
    i += 1
  end
  i = 0
  while i < PAID_JOBS
    Job.enqueue("paid", "p#{i}", run_at: Time.at(1000))
    i += 1
  end
  MultiProcess.run(WORKERS)
  total = FREE_JOBS + PAID_JOBS
  assert_equal total, count("SELECT COUNT(*) AS n FROM cybertrain_jobs WHERE state = 'done'")
  assert_equal total, count("SELECT COUNT(*) AS n FROM ct_job_runs")
  assert_equal total, count("SELECT COUNT(DISTINCT payload) AS n FROM ct_job_runs")
  assert_equal 1, count("SELECT MAX(attempts) AS n FROM cybertrain_jobs")
  # Every process took a share of the unlimited kind, and runs overlapped.
  assert_equal WORKERS, count("SELECT COUNT(DISTINCT pid) AS n FROM ct_job_runs WHERE kind = 'free'")
  assert max_overlap("free") >= 2
  # The limited kind ran two at a time at most, across all the processes.
  assert max_overlap("paid") <= PAID_LIMIT
  assert_equal PAID_LIMIT, max_overlap("paid")
end

Cybertrain::Test.run!
