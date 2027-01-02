require "cybertrain/test"
require "cybertrain/test/test_case"
require "cybertrain/cast"
require "cybertrain/db/base"
require "cybertrain/job"

# Rails' namespace of the jobs' tests.
# @api public
module ActiveJob
  # Rails' module of the job assertions: every test has them, so including it
  # adds nothing.
  # @api public
  module TestHelper
  end

  # Rails' base class for job tests: every assertion of
  # ActiveSupport::TestCase, the job ones included.
  # @example test/jobs/welcome_job_test.rb
  #   class WelcomeJobTest < ActiveJob::TestCase
  #     test "welcomes the user" do
  #       perform_enqueued_jobs { WelcomeJob.perform_later(users(:ann)) }
  #       assert users(:ann).reload.welcomed?
  #     end
  #   end
  # @api public
  class TestCase < ActiveSupport::TestCase
  end
end

module Cybertrain
  module Test
    # Which jobs an assertion is about: `only:` or `except:` (a job class, its
    # name, or an Array of them), `queue:` and `at:`. Not API.
    class JobFilter
      attr_reader :filter_floor

      def initialize(only, except, queue, at, floor)
        @filter_only = Jobs.kinds_of(only)
        @filter_except = Jobs.kinds_of(except)
        @filter_queue = queue.to_s
        # An epoch second; -1 for any.
        @filter_at = at.nil? ? -1 : SharedClock.from_local(at.to_time.to_i)
        # Only jobs with a larger id.
        @filter_floor = floor
        return if only.nil? || except.nil?

        message = "Cannot specify both `:only` and `:except` options."
        raise ArgumentError, message
      end

      def takes?(job)
        kind = job.job_row_kind
        return false if @filter_only.any? && !@filter_only.include?(kind)
        return false if @filter_except.include?(kind)
        return false unless @filter_queue.empty? || @filter_queue == job.job_row_queue

        @filter_at < 0 || job.job_row_at <= @filter_at
      end
    end

    # A row of cybertrain_jobs, as the assertions read it. Not API.
    class JobRow
      attr_reader :job_row_id, :job_row_kind, :job_row_payload, :job_row_queue, :job_row_at, :job_row_priority,
                  :job_row_state, :job_row_attempts

      def initialize(row)
        @job_row_id = Cast.int(row["id"])
        @job_row_kind = Cast.str(row["kind"])
        @job_row_payload = Cast.str(row["payload"])
        @job_row_queue = Cast.str(row["queue"])
        @job_row_at = Cast.int(row["run_at"])
        @job_row_priority = Cast.int(row["priority"])
        @job_row_state = Cast.str(row["state"])
        @job_row_attempts = Cast.int(row["attempts"])
      end

      # "WelcomeJob (1, \"hi\") on low"
      def describe
        text = "#{@job_row_kind} (#{Job::Arguments.shown(@job_row_payload)})"
        @job_row_queue == "default" ? text : "#{text} on #{@job_row_queue}"
      end
    end

    # Reads behind the job helpers (top-level helpers below): the rows of the
    # database the application is connected to. Not API.
    module Jobs
      # The names of `only:`'s classes.
      # @return [Array<String>]
      def self.kinds_of(given)
        out = Array.new(0) { "" }
        return out if given.nil?
        return out << given.to_s unless given.is_a?(Array)

        given.each { |kind| out << kind.to_s }
        out
      end

      # Whether cybertrain_jobs exists in the connected database (read
      # without creating it: an assertion leaves a database that never used
      # jobs as it was).
      # @return [Boolean]
      def self.table?
        DB.connected? && DB.with { |c| DB::Dialect.table_exists?(c, "cybertrain_jobs") }
      end

      # The rows the filter takes, oldest first: those still queued, or with
      # `performed` those that ran.
      # @return [Array<JobRow>]
      def self.rows(filter, performed = false)
        out = Array.new(0) { JobRow.new(Cast.empty_hash) }
        return out unless table?

        which = performed ? "attempts > 0" : "state = 'queued'"
        found = DB.with do |c|
          c.execute("SELECT id, kind, payload, queue, run_at, priority, state, attempts FROM cybertrain_jobs " \
                    "WHERE #{which} AND id > ? ORDER BY id", [filter.filter_floor])
        end
        found.each do |row|
          job = JobRow.new(row)
          out << job if filter.takes?(job)
        end
        out
      end

      # How often the jobs the filter takes have run.
      # @return [Integer]
      def self.runs(filter)
        count = 0
        rows(filter, true).each { |job| count += job.job_row_attempts }
        count
      end

      # The largest id in cybertrain_jobs, 0 when it is empty or missing:
      # what a block helper reads before its block, so that the jobs queued
      # during the block are the ones above it.
      # @return [Integer]
      def self.max_id
        return 0 unless table?

        rows = DB.with { |c| c.execute("SELECT COALESCE(MAX(id), 0) AS n FROM cybertrain_jobs") }
        Cast.int(rows[0]["n"])
      end

      # Whether the payload is of a job given `args`. An Array is the whole
      # list of arguments. A Hash names fields ({Job::Arguments.fields}) that
      # must be there with an equal value, compared as Cast.str of both
      # sides; a Symbol key is read as its name.
      def self.args_match?(payload, args)
        return Job::Arguments.same?(payload, args) if args.is_a?(Array)

        have = Job::Arguments.fields(payload)
        args.each do |k, v|
          name = k.to_s
          return false unless have.key?(name)
          return false unless Cast.str(have[name]) == Cast.str(v)
        end
        true
      end

      # The most runs one call performs.
      PERFORM_LIMIT = 10_000

      # Performs the queued jobs the filter takes, in enqueue order, whatever
      # their run_at, and the jobs those queue, until none is left, and answers
      # how many distinct jobs ran. A retry that a job's `retry_on` queues runs
      # at once too, as with Rails' inline jobs. A job that ends `failed`, or a
      # framework job the framework discarded ({check_performed}; an
      # application's `discard_on` counts as performed), fails the test, naming
      # `helper`, the job's kind and its recorded error. Fails after
      # PERFORM_LIMIT runs too.
      # @return [Integer]
      def self.perform_all(filter, helper)
        seen = Array.new(0) { 0 }
        runs = 0
        jobs = rows(filter)
        until jobs.empty?
          id = jobs[0].job_row_id
          break unless Job.work_id(id)

          runs += 1
          seen << id unless seen.include?(id)
          check_performed(id, helper)
          if runs >= PERFORM_LIMIT
            text = "#{helper} ran #{PERFORM_LIMIT} jobs; a job re-enqueues itself"
            Cybertrain::Test.fail_with(text)
          end
          jobs = rows(filter)
        end
        seen.size
      end

      # Performs the jobs the filter takes now, each once: what they queue, and
      # their retries, stay queued.
      # @return [Integer] how many ran
      def self.perform_queued(filter, helper)
        count = 0
        rows(filter).each do |job|
          next unless Job.work_id(job.job_row_id)

          count += 1
          check_performed(job.job_row_id, helper)
        end
        count
      end

      # The framework's own job kinds (Mailer::JOB_KIND), whose discard is
      # the framework's: a mail that the server refuses. The store records the
      # kind with the discard, so a discarded row of one of these is told from
      # an application's `discard_on`.
      FRAMEWORK_KINDS = ["cybertrain mail"].freeze

      # Fails the test when the job `id` failed, or the framework discarded
      # it: `perform_enqueued_jobs: the job "BoomJob" (id 3) raised
      # RuntimeError: boom (now failed)`.
      # @return [nil]
      def self.check_performed(id, helper)
        rows = DB.with { |c| c.execute("SELECT kind, state, last_error FROM cybertrain_jobs WHERE id = ?", [id]) }
        return nil if rows.empty?

        row = rows[0]
        state = Cast.str(row["state"])
        return nil if state == "done" || state == "queued"
        return nil if state == "discarded" && !FRAMEWORK_KINDS.include?(Cast.str(row["kind"]))

        text = "#{helper}: the job #{Cast.str(row["kind"]).inspect} (id #{id}) raised #{Cast.str(row["last_error"])} (now #{state})"
        Cybertrain::Test.fail_with(text)
        nil
      end

      # Fails unless one of `jobs` has all that is asked for (nil: not asked).
      # @return [nil]
      def self.check_found(jobs, done, job, args, at, queue, priority)
        Cybertrain::Test.count_assertion
        asked = Array.new(0) { "" }
        asked << "job: #{job}" unless job.nil?
        asked << "args: #{describe_args(args)}" unless args.nil?
        asked << "at: #{at.to_time.utc}" unless at.nil?
        asked << "queue: #{queue}" unless queue.nil?
        asked << "priority: #{priority}" unless priority.nil?
        jobs.each do |row|
          next unless job.nil? || row.job_row_kind == job.to_s
          next unless args.nil? || args_match?(row.job_row_payload, args)
          next unless at.nil? || row.job_row_at == SharedClock.from_local(at.to_time.to_i)
          next unless queue.nil? || row.job_row_queue == queue.to_s
          next unless priority.nil? || row.job_row_priority == priority

          return nil
        end

        same = jobs.select { |row| job.nil? || row.job_row_kind == job.to_s }
        found = if jobs.empty?
                  "No jobs were #{done}"
                elsif same.empty?
                  "No jobs of class #{job} were #{done}, job classes #{done}: #{jobs.map { |row| row.job_row_kind }.uniq.join(", ")}"
                else
                  "Potential matches: #{same.map { |row| row.describe }.join("\n")}"
                end
        text = "No #{done} job found with {#{asked.join(", ")}}\n\n#{found}"
        Cybertrain::Test.fail_with(text)
        nil
      end

      # Rails' count of jobs: "2 jobs expected, but 1 were enqueued".
      # @return [nil]
      def self.check_count(expected, got, done)
        Cybertrain::Test.count_assertion
        return nil if got == expected

        text = "#{expected} jobs expected, but #{got} were #{done}"
        Cybertrain::Test.fail_with(text)
        nil
      end

      # The `only:` of an assertion that got a kind by position, as the tests
      # of cybertrain-authentication 0.1.5 write the framework's own. Any
      # other kind is refused: it was 0.6.1's form.
      def self.framework_kind(kind, only)
        return only if kind.to_s == ""
        return kind.to_s if FRAMEWORK_KINDS.include?(kind.to_s)

        raise ArgumentError, "a job class is given as `only: #{kind}`"
      end

      # `{"user_id" => 1}` as the failure message shows the wanted args.
      def self.describe_args(args)
        return "[#{Job::Arguments.shown(Job::Arguments.payload("", args))}]" if args.is_a?(Array)

        parts = Array.new(0) { "" }
        args.each { |k, v| parts << "#{k.inspect} => #{v.inspect}" }
        "{#{parts.join(", ")}}"
      end
    end
  end
end

# Passes when `number` jobs are queued (not yet run); with a block, when the
# block queued that many.
# @example
#   assert_enqueued_jobs 1, only: NotifyCommentJob do
#     post "/comments", params: { comment: { body: "Hi" } }
#   end
# @param number [Integer]
# @param kind [String] for the framework's own tests; use `only:`
# @param only [Class, String, Array, nil] counts these job classes alone; a
#   job that is no class by its kind, as {Cybertrain::Job.enqueue} was given it
# @param except [Class, String, Array, nil] counts all others
# @param queue [String, Symbol, nil] counts the jobs of this queue
# @return [void]
# @api public
def assert_enqueued_jobs(number, kind = "", only: nil, except: nil, queue: nil)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  filter = Cybertrain::Test::JobFilter.new(Cybertrain::Test::Jobs.framework_kind(kind, only), except, queue, nil, floor)
  Cybertrain::Test::Jobs.check_count(number, Cybertrain::Test::Jobs.rows(filter).size, "enqueued")
end

# Passes when no job is queued; with a block, when the block queued none. The
# options are {assert_enqueued_jobs}'s.
# @example
#   assert_no_enqueued_jobs only: WelcomeJob
# @return [void]
# @api public
def assert_no_enqueued_jobs(kind = "", only: nil, except: nil, queue: nil)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  filter = Cybertrain::Test::JobFilter.new(Cybertrain::Test::Jobs.framework_kind(kind, only), except, queue, nil, floor)
  Cybertrain::Test::Jobs.check_count(0, Cybertrain::Test::Jobs.rows(filter).size, "enqueued")
end

# Passes when a job is queued that has all that is asked for; with a block,
# one that the block queued.
# @example
#   assert_enqueued_with(job: WelcomeJob, args: [user], queue: "low") do
#     WelcomeJob.set(queue: :low).perform_later(user)
#   end
# @param job [Class, String, nil] the job class, or its kind
# @param args [Array, Hash, nil] all the arguments of `perform`, its keywords
#   as a Hash at the end, a record as its class and id. A Hash names some
#   fields of the last argument, or of a JSON payload, and their values.
# @param at [Time, nil] when the job is due, to the second
# @param queue [String, Symbol, nil]
# @param priority [Integer, nil]
# @return [void]
# @api public
def assert_enqueued_with(job: nil, args: nil, at: nil, queue: nil, priority: nil)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  rows = Cybertrain::Test::Jobs.rows(Cybertrain::Test::JobFilter.new(nil, nil, nil, nil, floor))
  Cybertrain::Test::Jobs.check_found(rows, "enqueued", job, args, at, queue, priority)
end

# Passes when `number` jobs ran; with a block, when that many ran of those the
# block queued, which are performed after it (as {perform_enqueued_jobs} does).
# A retry counts as one more.
# @example
#   assert_performed_jobs 2, only: WelcomeJob do
#     users.each { |user| WelcomeJob.perform_later(user) }
#   end
# @return [void]
# @api public
def assert_performed_jobs(number, only: nil, except: nil, queue: nil)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  filter = Cybertrain::Test::JobFilter.new(only, except, queue, nil, floor)
  Cybertrain::Test::Jobs.perform_all(filter, "assert_performed_jobs") if block_given?
  Cybertrain::Test::Jobs.check_count(number, Cybertrain::Test::Jobs.runs(filter), "performed")
end

# Passes when no job ran; with a block, when the block queued none to run.
# @return [void]
# @api public
def assert_no_performed_jobs(only: nil, except: nil, queue: nil)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  filter = Cybertrain::Test::JobFilter.new(only, except, queue, nil, floor)
  Cybertrain::Test::Jobs.perform_all(filter, "assert_no_performed_jobs") if block_given?
  Cybertrain::Test::Jobs.check_count(0, Cybertrain::Test::Jobs.runs(filter), "performed")
end

# Passes when a job ran that has all that is asked for, as
# {assert_enqueued_with}; with a block, one that the block queued.
# @return [void]
# @api public
def assert_performed_with(job: nil, args: nil, at: nil, queue: nil, priority: nil)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  filter = Cybertrain::Test::JobFilter.new(nil, nil, nil, nil, floor)
  Cybertrain::Test::Jobs.perform_all(filter, "assert_performed_with") if block_given?
  rows = Cybertrain::Test::Jobs.rows(filter, true)
  Cybertrain::Test::Jobs.check_found(rows, "performed", job, args, at, queue, priority)
end

# With a block: runs it, then performs on the calling thread the jobs queued
# during it, and the jobs those queue, whatever their time, in the order they
# were queued. Jobs queued before the block stay queued.
#
# Without a block: performs the jobs that are queued now, each once, whatever
# their time; what they queue stays queued.
#
# Either form takes only the jobs its options name, and fails the test when a
# job fails: `perform_enqueued_jobs: the job "BoomJob" (id 3) raised
# RuntimeError: boom (now failed)`. A job that the application discards on
# purpose (`discard_on`) counts as performed.
# @example
#   perform_enqueued_jobs { ReminderJob.set(wait: 1.hour).perform_later(1) }
# @example
#   post "/signup", params: { user: { email: "ann@example.com" } }
#   perform_enqueued_jobs only: WelcomeJob
# @param only [Class, String, Array, nil]
# @param except [Class, String, Array, nil]
# @param queue [String, Symbol, nil]
# @param at [Time, nil] only the jobs due by then
# @return [Integer] how many jobs ran
# @raise [Cybertrain::Test::AssertionFailed] after 10,000 runs in one call
# @api public
def perform_enqueued_jobs(only: nil, except: nil, queue: nil, at: nil)
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
    filter = Cybertrain::Test::JobFilter.new(only, except, queue, at, floor)
    return Cybertrain::Test::Jobs.perform_all(filter, "perform_enqueued_jobs")
  end

  filter = Cybertrain::Test::JobFilter.new(only, except, queue, at, 0)
  Cybertrain::Test::Jobs.perform_queued(filter, "perform_enqueued_jobs")
end

# Deletes every queued job, so the next test starts from an empty queue.
# @return [Integer] how many rows were deleted
# @api public
def clear_enqueued_jobs
  Cybertrain::Job.ensure_installed
  removed = 0
  Cybertrain::DB.with do |c|
    c.execute("DELETE FROM cybertrain_jobs WHERE state = 'queued'")
    removed = c.changes
  end
  removed
end
