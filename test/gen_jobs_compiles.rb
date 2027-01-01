require "stringio"
require "cybertrain"
require "cybertrain/mailer"
require "cybertrain/active_job"
require "cybertrain/test"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/jobs_emitter"
require_relative "support/schema_tables"

# Proves the job generator's output compiles and runs: the fixture app's
# job classes and its checked-in gen/jobs.rb, in the order gen/app.rb
# loads them (cybertrain/mailer first: WelcomeJob names its TimeoutError),
# worked through Job.work_one with chosen epoch times against an
# in-memory database. SQLite is FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23). Then
# test/fixtures/gen_jobs_models: TouchPostJob over the fixture app's Post
# model (loaded before it, as gen/app.rb loads app/models before the jobs),
# whose discard_on names Cybertrain::RecordNotFound. Post encrypts
# secret_note, so a key is set below. Then test/fixtures/gen_jobs_lib:
# PullTradesJob, whose retry_on names Counterparties::FetchError, a class
# of the fixture's lib/ that its config/app.rb requires (loaded first, as
# bin/<app>.rb loads config/app.rb before gen/app.rb).
# cybertrain-test: standalone -- its fixture's gen/app.rb makes every bundled test that boots an application need an encryption key (D143)
require_relative "fixtures/gen_app/app/jobs/admin/report_job"
require_relative "fixtures/gen_app/app/jobs/digest_job"
require_relative "fixtures/gen_app/gen/lifted/jobs/welcome_job"
require_relative "fixtures/gen_app/gen/jobs"
require_relative "fixtures/gen_app/db/schema"
require_relative "fixtures/gen_app/gen/models/comment"
require_relative "fixtures/gen_app/gen/models/post"
require_relative "fixtures/gen_app/gen/concerns/models/concerns/visible"
require_relative "fixtures/gen_app/app/models/comment"
require_relative "fixtures/gen_app/app/models/post"
require_relative "fixtures/gen_jobs_models/app/jobs/share_job"
require_relative "fixtures/gen_jobs_models/app/jobs/touch_post_job"
require_relative "fixtures/gen_jobs_models/gen/jobs"
require_relative "fixtures/gen_jobs_lib/config/app"
require_relative "fixtures/gen_jobs_lib/app/jobs/pull_trades_job"
require_relative "fixtures/gen_jobs_lib/gen/jobs"

FIXTURE = "test/fixtures/gen_app"
MODELS_FIXTURE = "test/fixtures/gen_jobs_models"
LIB_FIXTURE = "test/fixtures/gen_jobs_lib"
DB = Cybertrain::DB
Job = Cybertrain::Job

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)
Cybertrain.config.encryption_key = "8f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"

def fresh_db
  DB.connect(":memory:")
  WELCOME_LOG.pop until WELCOME_LOG.empty?
  nil
end

def job_value(id, column)
  rows = DB.with { |c| c.execute("SELECT #{column} AS v FROM cybertrain_jobs WHERE id = ?", [id]) }
  rows[0]["v"]
end

def job_state(id) = Cybertrain::Cast.str(job_value(id, "state"))
def job_run_at(id) = Cybertrain::Cast.int(job_value(id, "run_at"))
def job_attempts(id) = Cybertrain::Cast.int(job_value(id, "attempts"))

def set_attempts(id, attempts)
  DB.with { |c| c.execute("UPDATE cybertrain_jobs SET attempts = ? WHERE id = ?", Cybertrain::Cast.binds(attempts, id)) }
  nil
end

def exhausted_count
  WELCOME_LOG.count { |line| line.start_with?("exhausted ") }
end

test "the checked-in gen/jobs.rb matches the emitter (fixture stale otherwise)" do
  source = Cybertrain::Gen::JobsEmitter.emit(Cybertrain::Gen::JobScan.scan_dir(FIXTURE + "/app/jobs"), ["Comment", "Post"])
  Cybertrain::Test.count_assertion
  flunk("fixture stale: gen/jobs.rb") unless File.read(FIXTURE + "/gen/jobs.rb") == source
end

test "the checked-in gen/jobs.rb of gen_jobs_models matches the emitter (fixture stale otherwise)" do
  source = Cybertrain::Gen::JobsEmitter.emit(Cybertrain::Gen::JobScan.scan_dir(MODELS_FIXTURE + "/app/jobs"), ["Comment", "Post"])
  Cybertrain::Test.count_assertion
  flunk("fixture stale: gen_jobs_models/gen/jobs.rb") unless File.read(MODELS_FIXTURE + "/gen/jobs.rb") == source
end

test "the checked-in gen/jobs.rb of gen_jobs_lib matches the emitter (fixture stale otherwise)" do
  source = Cybertrain::Gen::JobsEmitter.emit(Cybertrain::Gen::JobScan.scan_dir(LIB_FIXTURE + "/app/jobs"))
  Cybertrain::Test.count_assertion
  flunk("fixture stale: gen_jobs_lib/gen/jobs.rb") unless File.read(LIB_FIXTURE + "/gen/jobs.rb") == source
end

test "perform_later enqueues the class kind with the JSON args and perform runs it" do
  fresh_db
  assert_equal "WelcomeJob", WelcomeJob.new.job_kind
  assert_equal "Admin::ReportJob", Admin::ReportJob.new.job_kind
  id = WelcomeJob.perform_later({ "user_id" => 7, "mode" => "ok" }).provider_job_id
  assert_equal "WelcomeJob", Cybertrain::Cast.str(job_value(id, "kind"))
  assert_equal "{\"job_class\":\"WelcomeJob\",\"arguments\":[{\"user_id\":7,\"mode\":\"ok\",\"_aj_symbol_keys\":[]}]}", Cybertrain::Cast.str(job_value(id, "payload"))
  assert_equal "queued", job_state(id)
  assert Job.work_one(Time.now.to_i + 1)
  assert_equal "perform 7 ok", WELCOME_LOG.join("|")
  assert_equal "done", job_state(id)
  report = Admin::ReportJob.perform_later({}).provider_job_id
  assert_equal "{\"job_class\":\"Admin::ReportJob\",\"arguments\":[{\"_aj_symbol_keys\":[]}]}",
               Cybertrain::Cast.str(job_value(report, "payload"))
end

test "set(wait_until:) and set(wait:) set run_at; perform_now runs here, its policies included" do
  fresh_db
  at = WelcomeJob.set(wait_until: Time.at(5000)).perform_later({ "user_id" => 1 }).provider_job_id
  assert_equal 5000, job_run_at(at)
  before = Time.now.to_i
  later = WelcomeJob.set(wait: 30).perform_later({ "user_id" => 2 }).provider_job_id
  assert job_run_at(later) >= before + 30
  assert job_run_at(later) <= Time.now.to_i + 30
  refute Job.work_one(4999)
  assert_nil WelcomeJob.perform_now({ "user_id" => 3, "mode" => "now" })
  assert_equal "perform 3 now", WELCOME_LOG.join("|")
  # discard_on answers the error and writes no row; retry_on queues the
  # next attempt.
  assert_equal "no such user", WelcomeJob.perform_now({ "user_id" => 4, "mode" => "bad" }).message
  assert_equal 2, Job.state_count("queued")
  before = Time.now.to_i
  assert_equal "smtp timed out", WelcomeJob.perform_now({ "user_id" => 5, "mode" => "timeout" }).message
  assert_equal 3, Job.state_count("queued")
  assert_equal 1, job_attempts(later + 1)
  assert job_run_at(later + 1) >= before + 60
  assert_equal 0, exhausted_count
end

test "retry_on requeues with the declared wait and attempts; retries_exhausted runs once" do
  fresh_db
  id = WelcomeJob.set(wait_until: Time.at(1000)).perform_later({ "user_id" => 9, "mode" => "timeout" }).provider_job_id
  now = 1000
  4.times do |i|
    assert Job.work_one(now)
    assert_equal "queued", job_state(id)
    assert_equal i + 1, job_attempts(id)
    assert_equal now + 60, job_run_at(id)
    now += 60
  end
  assert_equal 0, exhausted_count
  assert Job.work_one(now)
  assert_equal "failed", job_state(id)
  assert_equal 5, job_attempts(id)
  assert_equal "Cybertrain::Mailer::TimeoutError: smtp timed out", Cybertrain::Cast.str(job_value(id, "last_error"))
  assert_equal 1, exhausted_count
  assert_equal "exhausted smtp timed out", WELCOME_LOG.last
  refute Job.work_one(999_999)
  assert_equal 1, exhausted_count
end

test "retries_exhausted does not run for a stale attempt" do
  fresh_db
  id = WelcomeJob.set(wait_until: Time.at(1000)).perform_later({ "user_id" => 9, "mode" => "steal" }).provider_job_id
  set_attempts(id, 4)
  assert Job.work_one(1000)
  # The 5th attempt's write was fenced off: the thief's claim stands.
  assert_equal "running", job_state(id)
  assert_equal "thief:1:1:abcdef", Cybertrain::Cast.str(job_value(id, "claimed_by"))
  assert_equal 0, exhausted_count
  assert_includes LOG.string, "job #{id} (WelcomeJob) finished after it was reclaimed; outcome discarded"
end

test "discard_on writes discarded without a retry" do
  fresh_db
  id = WelcomeJob.set(wait_until: Time.at(1000)).perform_later({ "user_id" => 9, "mode" => "bad" }).provider_job_id
  assert Job.work_one(1000)
  assert_equal "discarded", job_state(id)
  assert_equal 1, job_attempts(id)
  assert_equal "ArgumentError: no such user", Cybertrain::Cast.str(job_value(id, "last_error"))
  assert_equal 0, exhausted_count
  refute Job.work_one(999_999)
end

test "discard_on Cybertrain::RecordNotFound: a post deleted before the job runs is discarded, not retried" do
  fresh_db
  DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
  TOUCH_LOG.pop until TOUCH_LOG.empty?
  post = Post.create!(title: "Hello", body: "first")
  kept = TouchPostJob.set(wait_until: Time.at(1000)).perform_later({ "post_id" => post.id }).provider_job_id
  gone = TouchPostJob.set(wait_until: Time.at(1000)).perform_later({ "post_id" => post.id + 1 }).provider_job_id
  assert Job.work_one(1000)
  assert Job.work_one(1000)
  assert_equal ["touched Hello"], TOUCH_LOG
  assert_equal "done", job_state(kept)
  assert_equal "discarded", job_state(gone)
  assert_equal 1, job_attempts(gone)
  assert_equal "Cybertrain::RecordNotFound: Couldn't find Post with id=#{post.id + 1}",
               Cybertrain::Cast.str(job_value(gone, "last_error"))
  refute Job.work_one(999_999)
end

test "retry_on a lib/ error class: retried with its wait, then done; failed after its attempts" do
  fresh_db
  PULL_LOG.pop until PULL_LOG.empty?
  Counterparties::FAILURES[0] = 2
  id = PullTradesJob.set(wait_until: Time.at(1000)).perform_later({ "name" => "cp1" }).provider_job_id
  assert Job.work_one(1000)
  assert_equal "queued", job_state(id)
  assert_equal 1060, job_run_at(id)
  assert_equal "Counterparties::FetchError: cp1: connection refused", Cybertrain::Cast.str(job_value(id, "last_error"))
  refute Job.work_one(1059)
  assert Job.work_one(1060)
  assert_equal 1120, job_run_at(id)
  assert Job.work_one(1120)
  assert_equal "done", job_state(id)
  assert_equal ["trades of cp1"], PULL_LOG
  Counterparties::FAILURES[0] = 3
  failed = PullTradesJob.set(wait_until: Time.at(2000)).perform_later({ "name" => "cp2" }).provider_job_id
  3.times { |i| assert Job.work_one(2000 + i * 60) }
  assert_equal "failed", job_state(failed)
  assert_equal 3, job_attempts(failed)
end

test "the last declared policy that matches wins" do
  fresh_db
  # Admin::ReportJob: retry_on StandardError after discard_on ArgumentError.
  id = Admin::ReportJob.set(wait_until: Time.at(1000)).perform_later({ "fail" => "argument", "name" => "q3" }).provider_job_id
  assert Job.work_one(1000)
  assert_equal "queued", job_state(id)
  # Polynomially longer: 1 ** 4 + 2 seconds after the first attempt.
  assert_equal 1003, job_run_at(id)
  assert_equal "ArgumentError: bad report q3", Cybertrain::Cast.str(job_value(id, "last_error"))
end

test "a grandchild enqueues under its own kind and runs its parent's perform and arms after its own" do
  fresh_db
  assert_equal "DigestJob", DigestJob.new.job_kind
  id = DigestJob.set(wait_until: Time.at(1000)).perform_later({ "fail" => "argument", "name" => "weekly" }).provider_job_id
  assert_equal "DigestJob", Cybertrain::Cast.str(job_value(id, "kind"))
  assert Job.work_one(1000)
  # Admin::ReportJob#perform raised ArgumentError; DigestJob's own KeyError
  # arm did not match, the parent's retry_on StandardError did.
  assert_equal "queued", job_state(id)
  assert_equal 1003, job_run_at(id)
  assert_equal "ArgumentError: bad report weekly", Cybertrain::Cast.str(job_value(id, "last_error"))
  assert_equal 20, Job.recovery_limit("DigestJob")
end

test "limits_concurrency key: the lambda is given the arguments and its value keys the row" do
  fresh_db
  id = WelcomeJob.perform_later({ "user_id" => 3 }).provider_job_id
  assert_equal "WelcomeJob/3", Cybertrain::Cast.str(job_value(id, "concurrency_key"))
  id = Job.enqueue("WelcomeJob", "{\"mode\":\"ok\"}")
  assert_equal "WelcomeJob", Cybertrain::Cast.str(job_value(id, "concurrency_key"))
  report = Admin::ReportJob.perform_later({ "user_id" => 3 }).provider_job_id
  assert_equal "", Cybertrain::Cast.str(job_value(report, "concurrency_key"))
end

test "a stale row of Admin::ReportJob at attempt 5 is requeued (max_attempts 20)" do
  fresh_db
  assert_equal 20, Job.recovery_limit("Admin::ReportJob")
  assert_equal 5, Job.recovery_limit("WelcomeJob")
  report = Admin::ReportJob.set(wait_until: Time.at(1000)).perform_later({}).provider_job_id
  welcome = WelcomeJob.set(wait_until: Time.at(1000)).perform_later({ "user_id" => 1 }).provider_job_id
  DB.with do |c|
    c.execute("UPDATE cybertrain_jobs SET state = 'running', attempts = 5, claimed_by = 'gone:1:1:aaaaaa', heartbeat_at = 1000")
  end
  assert_equal 1, Job.recover!(5000, 300)
  assert_equal "queued", job_state(report)
  assert_equal "failed", job_state(welcome)
end

def payload_of(job) = Cybertrain::Cast.str(job_value(job.provider_job_id, "payload"))

def last_error_of(job) = Cybertrain::Cast.str(job_value(job.provider_job_id, "last_error"))

def fresh_posts
  fresh_db
  DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
  SHARE_LOG.pop until SHARE_LOG.empty?
  Post.create!(title: "Hello", body: "first")
end

test "records, a default of perform's own, *rest, keywords and **options come back as they were given" do
  post = fresh_posts
  job = Post::ShareJob.perform_later(post, by: :owner)
  assert_equal "{\"job_class\":\"Post::ShareJob\",\"arguments\":[{\"_aj_globalid\":\"gid://cybertrain/Post/#{post.id}\"}," \
               "{\"by\":{\"_aj_serialized\":\"ActiveJob::Serializers::SymbolSerializer\",\"value\":\"owner\"}," \
               "\"_aj_symbol_keys\":[\"by\"]}]}", payload_of(job)
  assert_equal 2, job.arguments.size
  assert_equal 0, job.executions
  Post::ShareJob.perform_later(post, nil, Date.new(2027, 1, 1), Date.new(2027, 1, 2), by: "me", at: Time.utc(2027, 1, 1, 9), extra: 1)
  Post::ReshareJob.perform_later(post, nil, by: nil)
  3.times { assert Job.work_one(Time.now.to_i + 1) }
  assert_equal ["Hello none  :owner 1 0 1",
                "Hello none 2027-01-01,2027-01-02 \"me\" 2027-01-01 09:00:00 UTC 1 1",
                "Hello none  nil 1 0 1"], SHARE_LOG
end

test "a Hash keeps its String and Symbol keys, and a range and a list of records come back" do
  post = fresh_posts
  TallyJob.perform_later({ since: Time.utc(2027, 1, 1), "kind" => :all, range: 1...3 }, posts: [post])
  TallyJob.perform_later({ since: nil })
  # No keyword: a Hash without braces is the one argument, as in Ruby.
  2.times { assert Job.work_one(Time.now.to_i + 1) }
  assert_equal ["2027-01-01 00:00:00 UTC :all 1...3 Hello", "nil nil nil "], SHARE_LOG
end

test "a deleted record raises DeserializationError: discarded where the job says so, else retried" do
  post = fresh_posts
  shared = Post::ShareJob.perform_later(post, by: 1)
  tally = TallyJob.perform_later({}, posts: [post])
  id = post.id
  post.destroy
  2.times { assert Job.work_one(Time.now.to_i + 1) }
  error = "Cybertrain::Job::DeserializationError: Error while trying to deserialize arguments: Couldn't find Post with id=#{id}"
  assert_equal "discarded", job_state(shared.provider_job_id)
  assert_equal error, last_error_of(shared)
  assert_equal "queued", job_state(tally.provider_job_id)
  assert_equal error, last_error_of(tally)
end

test "perform_now gives perform the values themselves and answers what it answers" do
  post = fresh_posts
  assert_equal 1, Post::ShareJob.perform_now(post, by: :me, more: 1)
  assert_equal ["Hello none  :me 1 1 1"], SHARE_LOG
  assert_equal 0, Job.state_count("queued")
end

test "what no row can hold is refused as the job is enqueued" do
  fresh_posts
  msg = assert_raises("SerializationError") { Post::ShareJob.perform_later(Post.new(title: "New"), by: 1) }
  assert_equal "A Post that is not saved cannot be a job's argument", msg
  msg = assert_raises("SerializationError") { TallyJob.perform_later({ 1 => 2 }) }
  assert_equal "Only string and symbol hash keys may be serialized as job arguments, but 1 is a Integer", msg
  msg = assert_raises("SerializationError") { TallyJob.perform_later({ "_aj_globalid" => 2 }) }
  assert_equal "Can't serialize a Hash with reserved key \"_aj_globalid\"", msg
  msg = assert_raises("SerializationError") { TallyJob.perform_later(StringIO.new) }
  assert_equal "Unsupported argument type: StringIO", msg
  assert_equal 0, Job.state_count("queued")
end

test "a payload written by hand is the one argument, or the keywords, or nothing" do
  post = fresh_posts
  Job.enqueue("TouchPostJob", "{\"post_id\":#{post.id}}")
  Job.enqueue("SweepJob", "{}")
  few = Job.enqueue("TallyJob", "{\"job_class\":\"TallyJob\",\"arguments\":[]}")
  TOUCH_LOG.pop until TOUCH_LOG.empty?
  3.times { assert Job.work_one(Time.now.to_i + 1) }
  assert_equal ["touched Hello"], TOUCH_LOG
  assert_equal ["sweep"], SHARE_LOG
  assert_equal "ArgumentError: wrong number of arguments (given 0, expected 1)", Cybertrain::Cast.str(job_value(few, "last_error"))
end

Cybertrain::Test.run!
