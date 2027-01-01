require "stringio"
require "cybertrain"
require "cybertrain/test"
require "cybertrain/test/jobs"

# The job test helpers (cybertrain/test/jobs): assert_enqueued_jobs,
# assert_enqueued_with, assert_no_enqueued_jobs, perform_enqueued_jobs and
# clear_enqueued_jobs, each with its pass and its failure message, on a
# temporary in-memory database. Compiled with the framework (NOTES rule 41);
# it links SQLite through FFI, so its snapshot comes from the compiled
# binary (spikes/NOTES.md rule 23).

DB = Cybertrain::DB
Job = Cybertrain::Job

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

# What the handlers saw (a constant: NOTES rule 64).
SEEN = Array.new(0) { "" }

Job.register("welcome") { |run| SEEN << "welcome #{Cybertrain::Cast.str(run.run_args["user_id"])}" }
Job.register("digest") { |run| SEEN << "digest" }
Job.register("flaky") { |run| raise "not yet" }
# Enqueues itself again, due at once.
Job.register("again") { |run| Job.enqueue("again", "{}", run_at: Time.at(1000)) }

def fresh_db
  DB.connect(":memory:")
  SEEN.pop until SEEN.empty?
  nil
end

def welcome_args(user_id)
  args = Cybertrain::Cast.empty_hash
  args["user_id"] = user_id
  args["mode"] = "ok"
  args
end

test "assert_enqueued_jobs counts queued rows, of a kind when given" do
  fresh_db
  assert_enqueued_jobs 0
  Job.enqueue("welcome", "{\"user_id\":1}")
  Job.enqueue("welcome", "{\"user_id\":2}")
  Job.enqueue("digest", "{}")
  assert_enqueued_jobs 3
  assert_enqueued_jobs 2, only: "welcome"
  assert_enqueued_jobs 1, only: "digest"
  assert_enqueued_jobs 0, only: "flaky"
  message = assert_raises("AssertionFailed") { assert_enqueued_jobs 2 }
  assert_equal "2 jobs expected, but 3 were enqueued", message
  message = assert_raises("AssertionFailed") { assert_enqueued_jobs 1, only: "welcome" }
  assert_equal "1 jobs expected, but 2 were enqueued", message
end

test "assert_no_enqueued_jobs passes on an empty queue and names what is queued" do
  fresh_db
  assert_no_enqueued_jobs
  Job.enqueue("digest", "{}")
  assert_no_enqueued_jobs only: "welcome"
  message = assert_raises("AssertionFailed") { assert_no_enqueued_jobs }
  assert_equal "0 jobs expected, but 1 were enqueued", message
  message = assert_raises("AssertionFailed") { assert_no_enqueued_jobs only: "digest" }
  assert_equal "0 jobs expected, but 1 were enqueued", message
end

test "a kind by position: the framework's own counts, any other names the form to write" do
  fresh_db
  assert_no_enqueued_jobs "cybertrain mail"
  Job.enqueue("digest", "{}")
  Job.enqueue("cybertrain mail", "{}")
  assert_enqueued_jobs 1, "cybertrain mail"
  message = assert_raises("AssertionFailed") { assert_no_enqueued_jobs "cybertrain mail" }
  assert_equal "0 jobs expected, but 1 were enqueued", message
  message = assert_raises("ArgumentError") { assert_enqueued_jobs 1, "digest" }
  assert_equal "a job class is given as `only: digest`", message
  assert_raises("ArgumentError") { assert_no_enqueued_jobs "digest" }
end

test "assert_enqueued_with matches a kind and args by Cast.str, so 1 matches a JSON 1" do
  fresh_db
  Job.enqueue("welcome", "{\"user_id\":1,\"mode\":\"ok\"}")
  Job.enqueue("welcome", "{\"user_id\":2,\"mode\":\"ok\"}")
  assert_enqueued_with(job: "welcome")
  assert_enqueued_with(job: "welcome", args: { "user_id" => 1 })
  assert_enqueued_with(job: "welcome", args: { "user_id" => "2", "mode" => "ok" })
  assert_enqueued_with(job: "welcome", args: welcome_args(2))
  message = assert_raises("AssertionFailed") { assert_enqueued_with(job: "welcome", args: { "user_id" => 3 }) }
  assert_includes message, "No enqueued job found with {job: welcome, args: {\"user_id\" => 3}}"
  assert_includes message, "{\"user_id\":2,\"mode\":\"ok\"}"
  message = assert_raises("AssertionFailed") { assert_enqueued_with(job: "digest") }
  assert_includes message, "No jobs of class digest were enqueued, job classes enqueued: welcome"
  # Only queued rows count: a job that ran is no longer enqueued.
  perform_enqueued_jobs
  message = assert_raises("AssertionFailed") { assert_enqueued_with(job: "welcome", args: { "user_id" => 1 }) }
  assert_includes message, "No jobs were enqueued"
end

test "perform_enqueued_jobs runs what is queued whatever its time, or what its options name" do
  fresh_db
  later = Time.now + 3600
  Job.enqueue("welcome", "{\"user_id\":1}")
  Job.enqueue("digest", "{}", queue: "low")
  Job.enqueue("welcome", "{\"user_id\":9}", run_at: later)
  assert_equal 2, perform_enqueued_jobs(at: Time.now)
  assert_equal "welcome 1,digest", SEEN.join(",")
  assert_enqueued_with(job: "welcome", args: { "user_id" => 9 }, at: later, queue: "default", priority: 0)
  assert_equal 0, perform_enqueued_jobs(only: "digest")
  assert_equal 0, perform_enqueued_jobs(except: ["welcome"])
  assert_equal 0, perform_enqueued_jobs(queue: :low)
  assert_equal 1, perform_enqueued_jobs
  assert_equal "welcome 9", SEEN[2]
  assert_no_enqueued_jobs
  both = assert_raises("ArgumentError") { perform_enqueued_jobs(only: "digest", except: "welcome") }
  assert_equal "Cannot specify both `:only` and `:except` options.", both
end

test "the assertions with a block are about the jobs it queues" do
  fresh_db
  Job.enqueue("digest", "{}")
  assert_enqueued_jobs(1, only: %w[digest welcome]) { Job.enqueue("welcome", "{\"user_id\":1}") }
  assert_no_enqueued_jobs(except: "welcome") { Job.enqueue("welcome", "{\"user_id\":2}") }
  assert_enqueued_jobs(1, queue: :low) { Job.enqueue("digest", "{}", queue: "low") }
  assert_enqueued_with(job: "welcome") { Job.enqueue("welcome", "{\"user_id\":3}") }
  message = assert_raises("AssertionFailed") { assert_enqueued_with(job: "welcome") { nil } }
  assert_includes message, "No jobs were enqueued"
end

test "assert_performed_jobs and assert_performed_with count what ran" do
  fresh_db
  assert_no_performed_jobs
  assert_performed_jobs 2 do
    Job.enqueue("welcome", "{\"user_id\":1}")
    Job.enqueue("digest", "{}")
  end
  assert_performed_jobs 1, only: "digest"
  assert_performed_with(job: "welcome", args: { user_id: 1 })
  assert_performed_with(job: "welcome", args: { user_id: 2 }) { Job.enqueue("welcome", "{\"user_id\":2}") }
  assert_no_performed_jobs(only: "digest") { Job.enqueue("welcome", "{\"user_id\":3}") }
  message = assert_raises("AssertionFailed") { assert_performed_jobs(2) { Job.enqueue("digest", "{}") } }
  assert_equal "2 jobs expected, but 1 were performed", message
  message = assert_raises("AssertionFailed") { assert_performed_with(job: "flaky") }
  assert_includes message, "No performed job found with {job: flaky}"
end

test "assert_enqueued_with reads Symbol keys as their names" do
  fresh_db
  Job.enqueue("welcome", "{\"user_id\":1,\"mode\":\"ok\"}")
  assert_enqueued_with(job: "welcome", args: { user_id: 1 })
  assert_enqueued_with(job: "welcome", args: { user_id: "1", mode: "ok" })
  message = assert_raises("AssertionFailed") { assert_enqueued_with(job: "welcome", args: { user_id: 2 }) }
  assert_includes message, "No enqueued job found with {job: welcome, args: {:user_id => 2}}"
end

test "perform_enqueued_jobs fails after 10,000 jobs instead of running for ever" do
  fresh_db
  message = assert_raises("AssertionFailed") { perform_enqueued_jobs { Job.enqueue("again", "{}") } }
  assert_equal "perform_enqueued_jobs ran 10000 jobs; a job re-enqueues itself", message
  assert_enqueued_jobs 1, only: "again"
  assert_equal 10_000, Job.state_count("done")
end

test "without a block each job runs once: what it queues, and its retry, stay queued" do
  fresh_db
  Cybertrain.config.job_max_attempts = 3
  Job.enqueue("flaky", "{}")
  Job.enqueue("again", "{}")
  assert_equal 2, perform_enqueued_jobs
  assert_enqueued_jobs 1, only: "flaky"
  assert_enqueued_jobs 1, only: "again"
  Cybertrain.config.job_max_attempts = 1
  failed = assert_raises("AssertionFailed") { perform_enqueued_jobs only: "flaky" }
  assert_equal "perform_enqueued_jobs: the job \"flaky\" (id 1) raised RuntimeError: not yet (now failed)", failed
end

test "clear_enqueued_jobs deletes the queued rows and returns how many" do
  fresh_db
  Job.enqueue("welcome", "{\"user_id\":1}")
  Job.enqueue("digest", "{}")
  assert_equal 2, clear_enqueued_jobs
  assert_no_enqueued_jobs
  assert_equal 0, clear_enqueued_jobs
  assert_equal 0, perform_enqueued_jobs
  assert_equal 0, SEEN.length
end

Cybertrain::Test.run!
