module Cybertrain
  module Job
    # {ActiveJob.perform_all_later}.
    # @api private
    def self.enqueue_all(jobs)
      DB.transaction { |_conn| jobs.each { |job| enqueue_each(job) } }
      nil
    end

    def self.enqueue_each(job)
      case job
      when Array then job.each { |each| enqueue_each(each) }
      when Job::Base then job.enqueue_row
      else
        message = "perform_all_later takes jobs (got #{job.class.name})"
        raise ArgumentError, message
      end
      nil
    end

    # The superclass of an application's job classes (app/jobs/*.rb), which
    # may call it ActiveJob::Base:
    #
    #   class WelcomeJob < ApplicationJob
    #     queue_as :mail
    #     retry_on Cybertrain::Mailer::TimeoutError, wait: 1.minute, attempts: 5
    #     discard_on ActiveJob::DeserializationError
    #
    #     def perform(user, greeting: "Welcome")
    #       Cybertrain::Mailer.deliver(to: user.email, subject: greeting, body: "Hello!\n")
    #     end
    #   end
    #
    #   WelcomeJob.perform_later(user)
    #   WelcomeJob.set(wait: 1.hour, queue: :low).perform_later(user)
    #
    # `perform` takes what it declares: records, which the row holds as the
    # name of the model and the id and the job finds again
    # ({DeserializationError} when one is gone), and the values of JSON, of
    # which a Symbol, Time, Date, BigDecimal or Range comes back as what it was.
    #
    # `spin run gen` reads the class as text and writes its other half into
    # gen/jobs.rb: `perform_later`, `perform_now` and `set`, and as methods
    # what the declarations below ask for. Those do nothing at run time; they
    # exist so that the class body loads.
    # @api public
    class Base
      # Declares a retry policy: when `perform` raises one of the classes (or
      # a subclass), the job is queued again after `wait:` seconds (default 3;
      # `:polynomially_longer` waits `executions ** 4 + 2`, a lambda is given
      # the number of executions), until it has run `attempts:` times (default
      # 5, the first included; `:unlimited`). Then the block, if there is
      # one, is called with the job and the error and the row is `discarded`;
      # without one it is `failed`. `queue:` and `priority:` are the retry's.
      # Of several declarations that match, the last one counts, those of the
      # superclass after the class's own.
      # @example
      #   retry_on Cybertrain::HttpClient::TimeoutError, wait: :polynomially_longer, attempts: 10
      # @return [nil]
      # @api public
      def self.retry_on(*args)
        nil
      end

      # Declares that an exception of one of the classes ends the job at once,
      # `discarded`. A block is called with the job and the error.
      # @example
      #   discard_on ActiveJob::DeserializationError
      # @return [nil]
      # @api public
      def self.discard_on(*args)
        nil
      end

      # Declares what handles an exception: a method (`with: :name`) or a
      # block, given the error, which may `raise` it again. The job is done
      # when the handler returns.
      # @example
      #   rescue_from(Paid::Refused) { |error| Cybertrain.logger.warn(error.message) }
      # @return [nil]
      # @api public
      def self.rescue_from(*args)
        nil
      end

      # Accepted as Rails spells it, and changes nothing: a job is a row of the
      # application's own database, so one that is queued in a transaction is
      # there when the transaction commits, and gone when it rolls back.
      # @param value [Boolean]
      # @return [Boolean] the value
      # @api public
      def self.enqueue_after_transaction_commit=(value)
        value
      end

      # Declares a concurrency limit: at most `to:` jobs (default 1) of one
      # `key:` running at once across every process. The key is a String, or
      # a lambda that is given the job's arguments and answers a record or a
      # value; `group:` is counted together in several classes. The other
      # jobs wait, or with `on_conflict: :discard` are dropped.
      # @example
      #   limits_concurrency key: ->(account) { account }
      # @return [nil]
      # @api public
      def self.limits_concurrency(*args)
        nil
      end

      # The queue of the class's jobs, `"default"` without one, which a worker
      # may be told to take ({Config#job_queues}); or a block that answers it.
      # @return [nil]
      # @api public
      def self.queue_as(*args)
        nil
      end

      # The priority of the class's jobs, 0 without one: the smallest first
      # among the due jobs.
      # @return [nil]
      # @api public
      def self.queue_with_priority(*args)
        nil
      end

      # @!method self.before_perform(*args)
      # @!method self.after_perform(*args)
      # @!method self.around_perform(*args)
      # @!method self.before_enqueue(*args)
      # @!method self.after_enqueue(*args)
      # @!method self.around_enqueue(*args)
      # Callbacks: methods' names or a block, with `if:` and `unless:`. A
      # before callback that throws `:abort` stops the job.
      # @return [nil]
      # @api public
      def self.before_perform(*args) = nil
      def self.after_perform(*args) = nil
      def self.around_perform(*args) = nil
      def self.before_enqueue(*args) = nil
      def self.after_enqueue(*args) = nil
      def self.around_enqueue(*args) = nil

      # Declares what is called with the job and the error when the job will
      # not be tried again.
      # @return [nil]
      # @api public
      def self.after_discard(*args) = nil

      # What `perform` is given, the keyword arguments as a Hash at the end.
      # @return [Array]
      # @api public
      attr_reader :arguments

      # The id of the job's row, in what `perform_later` answers
      # and in the running job; nil before.
      # @return [Integer, nil]
      # @api public
      attr_reader :provider_job_id

      # How often the job has run, the run that goes on included.
      # @return [Integer]
      # @api public
      attr_reader :executions

      # When the job is due, nil for at once.
      # @return [Time, nil]
      # @api public
      attr_reader :scheduled_at

      # A job that is not queued yet, for {#enqueue} and
      # `ActiveJob.perform_all_later`.
      # @example
      #   ActiveJob.perform_all_later(users.map { |user| WelcomeJob.new(user) })
      # @api public
      def initialize(*arguments)
        @arguments = arguments
        @provider_job_id = nil
        @executions = 0
        @scheduled_at = nil
        @job_queue = ""
        @job_priority = 0
        @job_prioritized = false
        @enqueued = false
        # The claimed attempt this object runs; run_id -1 for none.
        @job_run = Run.new(-1, "", "", 0, "", 0)
        @job_unread = false
        @job_wait = -1
        @job_error = ""
      end

      # Options for the next {#enqueue}.
      # @param wait [Integer] seconds from now
      # @param wait_until [Time]
      # @param queue [String, Symbol]
      # @param priority [Integer]
      # @return [Job::Base] the job
      # @api public
      def set(wait: nil, wait_until: nil, queue: nil, priority: nil)
        @scheduled_at = Time.current + wait.to_i unless wait.nil?
        @scheduled_at = wait_until.to_time unless wait_until.nil?
        @job_queue = queue.to_s unless queue.nil?
        unless priority.nil?
          @job_priority = priority.to_i
          @job_prioritized = true
        end
        self
      end

      # @return [String]
      # @api public
      def queue_name = @job_queue.empty? ? default_queue_name : @job_queue

      # @return [Integer]
      # @api public
      def priority = @job_prioritized ? @job_priority : default_priority

      # Queues the job, with its callbacks; the options are {#set}'s.
      # @return [Job::Base, false] the job, or false when a callback stopped
      #   it or a limit's `on_conflict: :discard` dropped it
      # @raise [SerializationError] for an argument no row can hold
      # @api public
      def enqueue(wait: nil, wait_until: nil, queue: nil, priority: nil)
        set(wait: wait, wait_until: wait_until, queue: queue, priority: priority)
        @enqueued = false
        catch(:abort) { enqueue_callbacks { enqueue_row } }
        @enqueued ? self : false
      end

      # Whether the last {#enqueue} queued the job.
      # @return [Boolean]
      # @api public
      def successfully_enqueued? = @enqueued

      # Queues the job again, for a handler of `rescue_from` or `perform`
      # itself. The running job's row is used again, so what `perform` still
      # does after it decides nothing. The options are {#set}'s.
      # @return [Job::Base, false]
      # @api public
      def retry_job(wait: nil, wait_until: nil, queue: nil, priority: nil)
        @job_wait = wait.nil? ? -1 : wait.to_i
        enqueue(wait: wait, wait_until: wait_until, queue: queue, priority: priority)
      end

      # Runs the job here, its callbacks and policies included.
      # @return [Object] what `perform` answers; the error when a policy took
      #   it; nil when a callback stopped it
      # @api public
      def perform_now
        @executions += 1
        perform_with_callbacks
      rescue StandardError, NotImplementedError, SystemStackError, ScriptError => e
        rescue_perform(e)
      end

      # Runs when a `retry_on` without a block has used its last attempt,
      # once the row is `failed`. The default does nothing.
      # @param error [StandardError] the exception of the last attempt
      # @return [nil]
      # @api public
      def retries_exhausted(error)
        nil
      end

      # The log the job's lines go to.
      # @return [Logger]
      # @api public
      def logger = Cybertrain.logger

      # What gen/jobs.rb writes again in the classes that declare it.

      # @api private
      def job_kind = ""
      # @api private
      def default_queue_name = "default"
      # @api private
      def default_priority = 0
      # @api private
      def concurrency_limit = 0
      # @api private
      def concurrency_group = job_kind
      # @api private
      def concurrency_discards? = false
      # @api private
      def concurrency_parameter = nil
      # @api private
      def most_attempts = 0
      # @api private
      def positional_arguments? = true

      # Whether a policy took the error.
      # @api private
      def job_rescued?(error) = false

      # @api private
      def discard_callbacks(error) = nil

      # @api private
      def perform_callbacks
        yield
      end

      # @api private
      def enqueue_callbacks
        yield
      end

      # Calls `perform` with the values of the list.
      # @api private
      def perform_list(job_list)
        message = "#{self.class.name}#perform is not defined"
        raise NotImplementedError, message
      end

      # @api private
      def assign_arguments(list)
        @arguments = list
        nil
      end

      # What a row of a limited class is counted under: the group, and the
      # key after a slash; "" without a limit.
      # @return [String]
      # @api public
      def concurrency_key
        return "" if concurrency_limit == 0

        text = Arguments.key_text(concurrency_parameter)
        text.empty? ? concurrency_group : "#{concurrency_group}/#{text}"
      end

      # Queues the job without its callbacks.
      # @api private
      def enqueue_row
        if @job_run.run_id >= 0 && !@job_run.run_outcome_written?
          requeue_row
          return nil
        end
        at = @scheduled_at.nil? ? Time.current.to_i : @scheduled_at.to_i
        limit = concurrency_discards? ? concurrency_limit : 0
        id = Store.insert(job_kind, Arguments.payload(job_kind, @arguments), at, concurrency_key,
                          Logger.current_scope.scope_request_id, queue_name, priority, @executions, limit)
        @enqueued = id > 0
        @provider_job_id = id if id > 0
        nil
      end

      # @api private
      def requeue_row
        run = @job_run
        at = run.run_now
        if @job_wait >= 0
          at += @job_wait
        elsif !@scheduled_at.nil?
          at = SharedClock.from_local(@scheduled_at.to_i)
        end
        @enqueued = Executor.requeue(run, at, queue_name, priority, @job_error)
        nil
      end

      # A payload that is not from `perform_later` (Scheduler.cron,
      # {Job.enqueue}), queued for the epoch second `at`; the row's id, 0 for
      # none.
      # @api private
      def enqueue_payload(payload, at)
        @arguments = Arguments.load_payload(payload, positional_arguments?)
        @scheduled_at = Time.at(at)
        enqueue
        @enqueued ? Cast.int(@provider_job_id) : 0
      end

      # Runs a claimed attempt.
      # @api private
      def run_claimed(run)
        @job_run = run
        @job_unread = true
        @provider_job_id = run.run_id
        @executions = run.run_attempts - 1
        @job_queue = run.run_queue
        @job_priority = run.run_priority
        @job_prioritized = true
        Arguments.use_locale(Cast.json_hash(run.run_payload))
        perform_now
        nil
      end

      # @api private
      def perform_with_callbacks
        if @job_unread
          @job_unread = false
          @arguments = Arguments.load_payload(@job_run.run_payload, positional_arguments?)
        end
        out = nil
        catch(:abort) { perform_callbacks { out = perform_list(@arguments) } }
        out
      end

      # The error, or its cause, that a policy took; else it is raised.
      # @api private
      def rescue_perform(error)
        each = error
        until each.nil?
          return each if job_rescued?(each)

          each = each.cause
        end
        discard_callbacks(error) if @executions >= Cybertrain.config.job_max_attempts
        raise error
      end

      # Whether a `retry_on` tries the job once more, which this then does.
      # `limit` is its `attempts:`.
      # @api private
      def retried?(error, wait, limit, queue = "", priority = nil)
        return false if @executions >= limit

        Executor.report_attempt(job_kind, error, limit)
        @job_error = RetryPolicy.error_text(error.class.name, error.message)
        of = limit == RetryPolicy::UNLIMITED ? "" : " of #{limit}"
        logger.error("job #{job_title} attempt #{@executions}#{of} failed: #{@job_error}; retrying in #{wait} s")
        @job_queue = queue unless queue.empty?
        retry_job(wait: wait, priority: priority)
        true
      end

      # The end of a `retry_on` without a block, its last attempt used: the
      # row becomes `failed`, and nothing more happens when another claim has
      # it. Without a row the error is raised.
      # @api private
      def retries_end(error)
        queued = @job_run.run_id >= 0
        attempts = @job_run.run_attempts
        return true if queued && Executor.retry_later(@job_run, error, 0, false, attempts) != OUTCOME_FAILED

        retries_exhausted(error)
        discard_callbacks(error)
        raise error unless queued

        true
      end

      # The end of a job that a `discard_on`, or a `retry_on` with a block,
      # gives up. Its caller runs the block and the callbacks, unless this
      # answers false: another claim has the row.
      # @api private
      def discard_row(error)
        return Executor.discard(@job_run, error) == OUTCOME_FAILED if @job_run.run_id >= 0

        logger.error("job #{job_title} discarded: #{RetryPolicy.error_text(error.class.name, error.message)}")
        true
      end

      # @api private
      def job_title = @job_run.run_id >= 0 ? "#{@job_run.run_id} (#{job_kind})" : "(#{job_kind})"
    end
  end
end
