module Cybertrain
  module Job
    # The superclass of an application's job classes (app/jobs/*.rb):
    #
    #   class WelcomeJob < Cybertrain::Job::Base
    #     retry_on Cybertrain::Mailer::TimeoutError, wait: 60, attempts: 5
    #     discard_on ArgumentError
    #     limits_concurrency to: 1
    #
    #     def perform(user, greeting: "Welcome")
    #       Cybertrain::Mailer.deliver(to: user.email, subject: greeting, body: "Hello!\n")
    #     end
    #   end
    #
    #   WelcomeJob.perform_later(user)
    #
    # `perform` takes what it declares: records, which the row holds as the
    # name of the model and the id and the job finds again
    # ({DeserializationError} when one is gone), and the values of JSON, of
    # which a Symbol, Time, Date, BigDecimal or Range comes back as what it was.
    #
    # `spin run gen` reads the class as text and writes its other half into
    # gen/jobs.rb: `job_kind`, `perform_later`, `perform_at`, `perform_in`,
    # `perform_now` and `run_job`, with the policies as literal `rescue`
    # arms, and the {Job.register} call. The macros here do nothing at run
    # time; they exist so that the class body loads. Write each on one line
    # with literal values (an Integer or `:polynomially_longer` for `wait:`,
    # an Integer for `attempts:` and `to:`, a String for `key:`), and name
    # only exception classes the program defines before the job: core
    # classes, the framework's own (the mailer's, the HTTP client's, the
    # socket layer's), or a class under app/models, in
    # app/jobs/application_job.rb, above the macro in the job's file, or in
    # a file config/app.rb loads (its `require_relative` lines, followed:
    # a lib/ error class it requires).
    # @api public
    class Base
      # Declares a retry policy, read by `spin run gen`: when `perform`
      # raises the class (or a subclass), the job is queued again after
      # `wait:` seconds (default 3; `:polynomially_longer` waits
      # `attempts ** 4 + 2`), until `attempts:` attempts (default 5, the
      # first included) have failed; then the row is `failed` and
      # {#retries_exhausted} runs. Several lines may be given: the first
      # whose class matches wins.
      # @example
      #   retry_on Cybertrain::HttpClient::TimeoutError, wait: :polynomially_longer, attempts: 10
      # @param args [Array] the exception class and the `wait:` / `attempts:` options
      # @return [nil]
      # @api public
      def self.retry_on(*args)
        nil
      end

      # Declares that an exception of the class (or a subclass) ends the
      # job at once, `discarded`, with no retry and no {#retries_exhausted}.
      # @example
      #   discard_on ArgumentError
      # @param args [Array] the exception class
      # @return [nil]
      # @api public
      def self.discard_on(*args)
        nil
      end

      # Declares a concurrency limit, read by `spin run gen`: at most `to:`
      # jobs of the class running at once across every process, counted per
      # value of the field `key:` of a Hash given to the job, or of a keyword ({Job.register}).
      # @example
      #   limits_concurrency to: 1, key: "user_id"
      # @param opts [Hash] `to:` (Integer, default 1) and `key:` (String)
      # @return [nil]
      # @api public
      def self.limits_concurrency(**opts)
        nil
      end

      # What `perform` was given, the keyword arguments as a Hash at the end.
      # @return [Array]
      # @api public
      attr_reader :arguments

      # The id of the job's row, in what `perform_later` answers
      # and in the running job; nil before.
      # @return [Integer, nil]
      # @api public
      attr_reader :provider_job_id

      # Which attempt runs: 1 for the first; 0 outside the queue.
      # @return [Integer]
      # @api public
      def executions = @executions || 0

      # Enqueues `job` for its class's `perform_later` and answers it.
      # @api private
      def self.enqueue_list(job, kind, list, run_at)
        job.assign_row(list, Job.enqueue(kind, Arguments.payload(kind, list), run_at: run_at), 0)
        job
      end

      # Takes over a claimed row and answers its arguments.
      # @raise [DeserializationError] when one cannot be made again
      # @api private
      def take_run(run, single)
        assign_row(Arguments.list, run.run_id, run.run_attempts)
        @arguments = Arguments.load_payload(run.run_payload, single)
        @arguments
      end

      # @api private
      def assign_row(list, id, attempts)
        @arguments = list
        @provider_job_id = id
        @executions = attempts
        nil
      end

      # Runs once when a `retry_on` policy has used its last attempt and the
      # row became `failed` (never for an attempt whose row was taken over
      # by another worker, nor for `discard_on`). The default does nothing.
      # @param error [StandardError] the exception of the last attempt
      # @return [nil]
      # @api public
      def retries_exhausted(error)
        nil
      end
    end
  end
end
