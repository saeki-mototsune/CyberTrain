require "stringio"
require "cybertrain"
require "cybertrain/test"
require_relative "support/log_capture"

# Cybertrain::Job's thread pool (Job.start! / Job.stop!), with real
# threads against a temporary database file: rows a dead process left are
# requeued at start, two job threads run a slow and a fast job at once
# (the fast one is not held up by the slow one), the heartbeat thread
# moves a running job's heartbeat_at, stop! waits at most
# job_drain_timeout and leaves an unfinished job `running` for staleness
# recovery, the scheduler no longer runs jobs as a task, and a keyed
# limit runs two keys at once but never two rows of one key. Assertions
# are on order and bounds; no time is printed. Compiled with the whole
# framework (NOTES rule 41); it links SQLite through FFI, so its snapshot
# comes from the compiled binary (rule 23).

DB = Cybertrain::DB
Job = Cybertrain::Job

# What the handlers did, in order (constants: NOTES rule 64), and the lock
# the job threads take to append to it.
EVENTS = Array.new(0) { "" }
EVENTS_LOCK = Mutex.new

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

DIR = "tmp/job_threads_test"
PATH = "#{DIR}/jobs.sqlite3"

def record_event(text)
  EVENTS_LOCK.synchronize { EVENTS << text }
  nil
end

def events_text
  text = ""
  EVENTS_LOCK.synchronize { text = EVENTS.join(",") }
  text
end

def clear_events
  EVENTS_LOCK.synchronize { EVENTS.pop until EVENTS.empty? }
  nil
end

# The event at `index`, "" past the end.
def event_at(index)
  text = ""
  EVENTS_LOCK.synchronize { text = EVENTS[index] if index < EVENTS.size }
  text
end

# Where `text` is among the events; the event count when it is missing.
def event_position(text)
  at = 0
  EVENTS_LOCK.synchronize do
    at = EVENTS.size
    i = 0
    while i < EVENTS.size
      if EVENTS[i] == text
        at = i
        break
      end
      i += 1
    end
  end
  at
end

# The heartbeat of the running `beat` row less its claim time.
def beat_lag
  rows = DB.with { |c| c.execute("SELECT heartbeat_at - updated_at AS d FROM cybertrain_jobs WHERE kind = 'beat' AND state = 'running'") }
  return -1 if rows.empty?

  Cybertrain::Cast.int(rows[0]["d"])
end

Job.handle("record") { |payload| record_event(payload) }
Job.handle("slow") do |payload|
  sleep 1
  record_event("slow")
end
Job.handle("fast") { |payload| record_event("fast") }
# Keeps its thread busy for 3 ms without parking it (no I/O, no sleep), as
# a job that only computes and writes to SQLite does.
Job.handle("busy") do |payload|
  ends_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.003
  spins = 0
  spins += 1 while Process.clock_gettime(Process::CLOCK_MONOTONIC) < ends_at
  record_event("busy")
end
Job.handle("beat") do |payload|
  sleep 2
  record_event(beat_lag >= 1 ? "beat moved" : "beat still")
end
# One at a time per "exchange": records its start and end.
class PerKeyJob < Job::Base
  def job_kind = "per key"
  def concurrency_limit = 1
  def concurrency_parameter = arguments[0]["exchange"]

  def perform_list(job_list)
    name = Cybertrain::Cast.str(job_list[0]["name"])
    record_event("start #{name}")
    sleep 1
    record_event("end #{name}")
    nil
  end
end
Job.register_class("per key", PerKeyJob.new, proc { |payload, at| PerKeyJob.new.enqueue_payload(payload, at) }) { |run| PerKeyJob.new.run_claimed(run) }
Job.handle("long") do |payload|
  sleep 3
  record_event("long")
end
Job.handle("half") do |payload|
  sleep 0.5
  record_event("half")
end
# Exceptions outside StandardError: one run_handler takes the default
# policy for, and one that only the job thread's own rescue survives.
class JobAbort < Exception
end
Job.handle("unwritten") { |payload| raise NotImplementedError, "notify is not written yet" }
Job.handle("abort") { |payload| raise JobAbort, "abandon ship" }

def monotonic
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# Polls the condition every 20 ms for at most `seconds`; true once it holds.
def wait_until(seconds, &condition)
  ends_at = monotonic + seconds
  while monotonic < ends_at
    return true if condition.call

    sleep 0.02
  end
  condition.call
end

def fresh_db
  Dir.mkdir("tmp") unless File.directory?("tmp")
  Dir.mkdir(DIR) unless File.directory?(DIR)
  ["", "-wal", "-shm"].each { |suffix| File.delete("#{PATH}#{suffix}") if File.exist?("#{PATH}#{suffix}") }
  DB.connect(PATH)
  clear_events
  nil
end

def pool_config(threads)
  config = Cybertrain::Config.new
  config.job_threads = threads
  config.job_poll_interval = 1
  config.job_heartbeat_interval = 1
  config.job_drain_timeout = 1
  config
end

def enqueue_now(kind, payload)
  Job.enqueue(kind, payload, run_at: Time.at(Time.now.to_i - 1))
end

def job_state(id)
  rows = DB.with { |c| c.execute("SELECT state FROM cybertrain_jobs WHERE id = ?", [id]) }
  Cybertrain::Cast.str(rows[0]["state"])
end

test "start! requeues a dead process's stale rows, runs them, and starts only once" do
  fresh_db
  Job.install!
  DB.with do |c|
    c.execute("INSERT INTO cybertrain_jobs (kind, payload, run_at, state, attempts, created_at, updated_at, claimed_by, heartbeat_at) " \
              "VALUES ('record', 'left over', 1000, 'running', 1, 1000, 1000, 'gone:1:1', 1000)")
  end
  config = pool_config(1)
  refute Job.running?
  assert Job.start!(config)
  assert Job.running?
  refute Job.start!(config)
  assert_logged LOG.string, "WARN", "Requeued 1 job(s) whose process stopped sending heartbeats"
  assert_logged LOG.string, "INFO", "Job threads started: 1 (#{Job.process_label})"
  assert wait_until(2.0) { Job.state_count("done") == 1 }
  assert_equal "left over", events_text
  Job.stop!
  refute Job.running?
  assert_equal 0, Job.live_loops
end

test "two job threads: a slow and a fast job are claimed together, and the fast one ends first" do
  fresh_db
  slow = enqueue_now("slow", "")
  fast = enqueue_now("fast", "")
  assert Job.start!(pool_config(2))
  assert wait_until(0.5) { Job.state_count("queued") == 0 }
  assert wait_until(3.0) { Job.state_count("done") == 2 }
  assert_equal "fast,slow", events_text
  assert_equal "done", job_state(slow)
  assert_equal "done", job_state(fast)
  Job.stop!
  assert_equal 0, Job.live_loops
end

test "an idle job thread picks up a job enqueued after it started within the poll interval" do
  fresh_db
  assert Job.start!(pool_config(1))
  sleep 0.2
  enqueue_now("fast", "")
  assert wait_until(1.5) { Job.state_count("done") == 1 }
  assert_equal "fast", events_text
  Job.stop!
end

# A job thread draining a backlog lets the other threads of its worker run
# between two jobs. One that went straight from a job to the next claim
# held a one-worker server for the whole drain, and the requests that came
# meanwhile waited for it (the comment POST's 50 ms tail, docs/benchmark.md).
# The main thread looks every 1 ms at how many jobs are done; it must see
# most of the counts from 0 to 30, not a third of them.
test "a job thread draining a backlog lets the other threads run between jobs" do
  fresh_db
  30.times { enqueue_now("busy", "") }
  assert Job.start!(pool_config(1))
  seen = Array.new(0) { 0 }
  ends_at = monotonic + 5.0
  done = 0
  while done < 30 && monotonic < ends_at
    done = Job.state_count("done")
    seen << done if seen.empty? || seen[-1] != done
    sleep 0.001
  end
  Job.stop!
  assert_equal 30, done
  # 31 with the yield (every count from 0 to 30); 10 without it.
  assert seen.size >= 20, "the main thread saw #{seen.size} of the 31 counts"
end

test "a job raising NotImplementedError or another Exception does not end its job thread" do
  fresh_db
  unwritten = enqueue_now("unwritten", "")
  aborted = enqueue_now("abort", "")
  assert Job.start!(pool_config(1))
  assert wait_until(3.0) { LOG.string.include?("JobAbort: abandon ship") }
  assert_equal "failed", job_state(unwritten)
  assert_includes LOG.string, "(unwritten) failed after 1 attempt: NotImplementedError: notify is not written yet"
  assert_logged LOG.string, "ERROR", "Job thread 0: JobAbort: abandon ship"
  # Left running for heartbeat recovery.
  assert_equal "running", job_state(aborted)
  # The one job thread is still there and runs the next job.
  assert_equal 1, Job.live_loops
  enqueue_now("fast", "")
  assert wait_until(3.0) { events_text == "fast" }
  assert_equal 1, Job.live_loops
  Job.stop!
  assert_equal 0, Job.live_loops
end

test "the heartbeat thread moves a running job's heartbeat_at" do
  fresh_db
  enqueue_now("beat", "")
  assert Job.start!(pool_config(1))
  assert wait_until(4.0) { Job.state_count("done") == 1 }
  assert_equal "beat moved", events_text
  Job.stop!
end

test "the scheduler no longer runs jobs as a task" do
  fresh_db
  assert_equal(-1, Cybertrain::Scheduler.task_index("cybertrain jobs"))
  # Handlers alone start it (its ticks recover jobs), with no task of its
  # own. `require "cybertrain"` registers the cache prune task, so it is
  # set aside for this start and put back after.
  prune_index = Cybertrain::Scheduler.task_index("cybertrain cache prune")
  assert prune_index >= 0
  prune = Cybertrain::Scheduler::TASKS[prune_index]
  Cybertrain::Scheduler::TASKS.delete_at(prune_index)
  assert Cybertrain::Scheduler.start!(pool_config(1))
  assert_equal(-1, Cybertrain::Scheduler.task_index("cybertrain jobs"))
  assert_logged LOG.string, "INFO", "Scheduler started: no scheduled tasks (job recovery only)"
  Cybertrain::Scheduler.stop!
  Cybertrain::Scheduler::TASKS << prune
end

test "a keyed limit: two keys run at once, the same key does not" do
  fresh_db
  enqueue_now("per key", "{\"exchange\":\"a\",\"name\":\"a1\"}")
  enqueue_now("per key", "{\"exchange\":\"a\",\"name\":\"a2\"}")
  enqueue_now("per key", "{\"exchange\":\"b\",\"name\":\"b1\"}")
  assert Job.start!(pool_config(3))
  # a1 and b1 run together; a2 waits for a1 although a thread is free.
  assert wait_until(0.5) { Job.running_count("per key") == 2 }
  assert_equal 1, Job.state_count("queued")
  assert wait_until(5.0) { Job.state_count("done") == 3 }
  Job.stop!
  assert_equal "start a1,start b1", [event_at(0), event_at(1)].sort.join(",")
  assert event_position("end a1") < event_position("start a2")
  assert event_position("start b1") < event_position("end a1")
end

test "request_stop (the TERM trap) starts the drain: stop! waits only what is left of it" do
  fresh_db
  id = enqueue_now("beat", "")
  assert Job.start!(pool_config(1))
  assert wait_until(0.5) { Job.running_count("beat") == 1 }
  asked = monotonic
  Job.request_stop
  refute Job.running?
  # A job that becomes due after the stop is claimed by no thread (#184).
  late = enqueue_now("record", "late")
  # The drain clock starts when a thread of the pool sees the request (the
  # trap reads no clock), not at stop!: the heartbeat thread sees it while
  # the beat job's thread is still in its 2 s job. Waited for, not assumed
  # to take at most WAIT_SLICE: a loaded runner can hold the heartbeat
  # thread's wake-up for longer than that.
  assert wait_until(1.0) { Cybertrain::Job::Worker.stop_seen_at > 0.0 }
  seen = Cybertrain::Job::Worker.stop_seen_at
  assert seen >= asked
  assert_equal 1, Job.live_loops
  # The requests drain meanwhile (Application#serve's Server#wait), for
  # 0.6 s of the drain's 1 s.
  while monotonic < seen + 0.6
    sleep 0.02
  end
  before_stop = monotonic
  Job.stop!
  done_at = monotonic
  # job_drain_timeout is 1 s from the request, not from stop!: stop!
  # waits what is left of it (0.4 s), never a whole timeout of its own.
  assert done_at - before_stop < 1.0
  assert done_at - seen >= 0.99
  assert done_at - asked >= 0.9
  assert_equal "running", job_state(id)
  # The beat job's thread finishes on its own.
  assert wait_until(3.0) { Job.live_loops == 0 }
  # ... and the thread ended without taking the late job.
  assert_equal "queued", job_state(late)
  refute events_text.include?("late")
  assert_equal 1, Job.state_count("queued")
  clear_events
end

test "a claim waiting for the write lock when the stop comes takes nothing" do
  fresh_db
  assert Job.start!(pool_config(1))
  # The thread's first poll found nothing; its next is a poll interval
  # (1 s) after it.
  sleep 0.2
  pending = enqueue_now("record", "pending")
  # Hold the write lock over that next poll: the thread sees the due row
  # (a read), passes its pool check and waits in the claim's BEGIN
  # IMMEDIATE. The stop comes while it waits there.
  DB.transaction(immediate: true) do |c|
    sleep 1.3
    Job.request_stop
    sleep 0.1
  end
  # The lock is free: the waiting claim goes on, and must take nothing.
  assert wait_until(3.0) { Job.live_loops == 0 }
  assert_equal "queued", job_state(pending)
  refute events_text.include?("pending")
  Job.stop!
  clear_events
end

# Last: the long job's thread outlives stop!, so the program waits for it.
test "stop! waits at most job_drain_timeout and leaves an unfinished job running for recovery" do
  fresh_db
  long = enqueue_now("long", "")
  assert Job.start!(pool_config(1))
  assert wait_until(0.5) { Job.running_count("long") == 1 }
  started = monotonic
  Job.stop!
  waited = monotonic - started
  assert waited >= 0.9
  assert waited < 1.5
  refute Job.running?
  assert_equal "running", job_state(long)
  assert_equal 1, Job.live_loops
  assert_logged LOG.string, "WARN", "1 job(s) still running at shutdown; left to heartbeat recovery"
  now = Time.now.to_i
  # Its heartbeat is fresh: no other process may take it yet.
  assert_equal 0, Job.recover!(now, 300)
  # Once it is stale, one recover! requeues it.
  assert_equal 1, Job.recover!(now + 301, 300)
  assert_equal "queued", job_state(long)
  # The old thread finishes the job it had and ends.
  assert wait_until(4.0) { Job.live_loops == 0 }
  assert_equal "long", events_text
  # Its outcome is fenced off: the requeued row stays queued.
  assert_equal "queued", job_state(long)
  assert_logged LOG.string, "WARN", "job #{long} (long) finished after it was reclaimed; outcome discarded"
end

# After the test above, on purpose: a stop! that timed out, then a restart.
test "a thread of the pool before a restart does not start the new pool's drain clock" do
  fresh_db
  long = enqueue_now("long", "")
  assert Job.start!(pool_config(1))
  assert wait_until(0.5) { Job.running_count("long") == 1 }
  Job.stop!
  assert_equal 1, Job.live_loops
  # The restart, while the first pool's thread is still in its job. That
  # thread ends about 2 s from here and notes the stop it saw: a stop of
  # the pool before this one.
  assert Job.start!(pool_config(1))
  assert wait_until(4.0) { events_text == "long" }
  assert wait_until(1.0) { Job.live_loops == 1 }
  # More than job_drain_timeout (1 s) later, the new pool is stopped with
  # a job running: it is still given its drain.
  sleep 1.2
  half = enqueue_now("half", "")
  assert wait_until(1.5) { Job.running_count("half") == 1 }
  Job.stop!
  assert_equal 0, Job.live_loops
  assert_equal "done", job_state(half)
  assert_equal "long,half", events_text
end

Cybertrain::Test.run!
