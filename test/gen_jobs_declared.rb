require "stringio"
require "cybertrain"
require "cybertrain/active_job"
require "cybertrain/test"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/jobs_emitter"

# What a job class declares (docs/design.md D291), compiled and run: blocks
# and lambdas, callbacks, policies with their order, a concern, queues,
# priorities and a limit with a group. AllJob of the fixture declares one of
# each; every line that runs writes into ApplicationJob::LOG. The order of
# the lines is what Rails 8.1 answers for the same classes. SQLite is FFI, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture defines ApplicationJob
require_relative "fixtures/gen_jobs_declared/gen/lifted/jobs/concerns/net_retries"
require_relative "fixtures/gen_jobs_declared/gen/lifted/jobs/application_job"
require_relative "fixtures/gen_jobs_declared/gen/lifted/jobs/all_job"
require_relative "fixtures/gen_jobs_declared/app/jobs/plain_job"
require_relative "fixtures/gen_jobs_declared/gen/jobs"

FIXTURE = "test/fixtures/gen_jobs_declared"
DB = Cybertrain::DB

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

def logged
  text = ApplicationJob::LOG.join(" | ")
  ApplicationJob::LOG.clear
  text
end

def fresh_db
  DB.connect(":memory:")
  ApplicationJob::LOG.clear
  nil
end

# What `perform_now` answers or raises, then what was logged.
def now(what)
  answer = AllJob.perform_now(1, what)
  ["#{answer.class.name} #{answer}", logged]
rescue StandardError => e
  ["raised #{e.class.name} #{e.message}", logged]
end

def rows
  DB.with do |c|
    c.execute("SELECT kind, state, attempts, queue, priority, concurrency_key FROM cybertrain_jobs ORDER BY id")
  end.map { |r| r.map { |_name, value| value.to_s }.join(" ") }
end

test "the checked-in gen/jobs.rb matches the emitter (fixture stale otherwise)" do
  source = Cybertrain::Gen::JobsEmitter.emit(Cybertrain::Gen::JobScan.scan_dir(FIXTURE + "/app/jobs"))
  Cybertrain::Test.count_assertion
  flunk("fixture stale: gen/jobs.rb") unless File.read(FIXTURE + "/gen/jobs.rb") == source
end

test "callbacks run in Rails' order, and a concern gives the class its declarations and class methods" do
  fresh_db
  assert_equal 6, AllJob.perform_now(3)
  assert_equal "app before | a< 1 | perform 3 ok nil | after | a>", logged
  assert_equal "hello AllJob", AllJob.hello
end

test "perform_now: the last declaration that matches takes the error" do
  fresh_db
  before = "app before | a< 1 | perform 1"
  # Queued for its next attempt, at the queue and the priority of the line.
  assert_equal ["AllJob::Two two", "#{before} two nil"], now(:two)
  assert_equal ["AllJob::Three three", "#{before} three nil"], now(:three)
  assert_equal ["AllJob queued 1 slow 9 G/k1", "AllJob queued 1 one 5 G/k1"], rows
  assert_equal ["ArgumentError arg", "#{before} arg nil | dropped one | discarded AllJob arg"], now(:arg)
  assert_equal ["TypeError type", "#{before} type nil | typed"], now(:type)
  assert_equal ["ApplicationJob::Boom boom", "#{before} boom nil | app rescue boom"], now(:boom)
  # The concern's policy.
  assert_equal ["IOError io", "#{before} io nil"], now(:io)
  # An error raised while another was handled: its cause is asked too.
  assert_equal ["TypeError inner", "#{before} wrapped nil | typed"], now(:wrapped)
  # A handler that raises again.
  assert_equal ["raised ApplicationJob::Boom again", "#{before} again nil | app rescue again"], now(:again)
  assert_equal 3, rows.size
end

test "a callback that aborts, or a limit that discards, answers false" do
  fresh_db
  Cybertrain::Job.install!
  assert_equal false, AllJob.perform_later(1, :stop)
  assert_equal Array.new(0) { "" }, rows
  job = AllJob.perform_later(1, :two)
  assert_equal [true, "one", 5], [job.successfully_enqueued?, job.queue_name, job.priority]
  assert_equal false, AllJob.perform_later(1, :two)
  assert_equal ["AllJob queued 0 one 5 G/k1"], rows
end

test "set and perform_all_later: when, where and how soon, for one job" do
  fresh_db
  AllJob.set(wait: 60, queue: :z, priority: 1).perform_later(4, tag: :x)
  ActiveJob.perform_all_later([PlainJob.new("a"), PlainJob.new("b").set(queue: "low")], AllJob.new(9))
  assert_equal ["AllJob queued 0 z 1 G/k4", "PlainJob queued 0 default 0 ", "PlainJob queued 0 low 0 ",
                "AllJob queued 0 other 5 G/k9"], rows
  # A month is the seconds of an average one here, as in Rails.
  month = PlainJob.new("c").set(wait: 1.month).scheduled_at.to_i - Time.now.to_i
  assert [2_629_745, 2_629_746].include?(month)
end

test "a retry_on with a block: its wait, queue and priority, then the block, and the row is discarded" do
  fresh_db
  AllJob.perform_later(1, :two)
  at = Time.now.to_i + 10
  assert Cybertrain::Job.work_one(at)
  assert_equal ["AllJob queued 1 slow 9 G/k1"], rows
  assert_equal "app before | a< 1 | perform 1 two nil", logged
  assert_equal false, Cybertrain::Job.work_one(at + 13)
  assert Cybertrain::Job.work_one(at + 14)
  assert_equal ["AllJob discarded 2 slow 9 G/k1"], rows
  assert_equal "app before | a< 2 | perform 1 two nil | gave up [1, :two] two | discarded AllJob two", logged
end

test "a job whose error no policy takes is failed at once" do
  fresh_db
  PlainJob.perform_later("a")
  assert Cybertrain::Job.work_one(Time.now.to_i + 10)
  assert_equal ["PlainJob done 1 default 0 "], rows
  assert_equal "app before | plain a", logged
  PlainJob.perform_later("fail")
  assert Cybertrain::Job.work_one(Time.now.to_i + 10)
  assert_equal "app before | plain fail | discarded PlainJob no policy takes this", logged
  assert_equal ["PlainJob done 1 default 0 ", "PlainJob failed 1 default 0 "], rows
end

Cybertrain::Test.run!
