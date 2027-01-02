# Cybertrain::Mailer.deliver_later -- a mail sent by the job queue: the
# built-in job kind "cybertrain mail", registered when this file is
# required. cybertrain.rb requires it, so an application has it without
# doing anything; it is apart from cybertrain/mailer.rb because the queue
# is cybertrain/jobs (SQLite through Spinel FFI, and the core), and a
# program that only sends mail should neither link SQLite nor stop loading
# under CRuby. It requires cybertrain/jobs, not only cybertrain/job, so the
# server role starts the job threads that send it (JobsFeature).
#
# Registering the kind means a process that runs jobs (`./<app> server`
# unless Config#worker is off, and `./<app> worker`) starts its job threads
# even when the application defines no job of its own.
require "json"
require "base64"
require "cybertrain/cast"
require "cybertrain/i18n"
require "cybertrain/jobs"
require "cybertrain/mailer"
require "cybertrain/mailer/delivery"

module Cybertrain
  class Mailer
    # The job kind {.deliver_later} enqueues.
    JOB_KIND = "cybertrain mail"

    # Sends one message later, from a job: enqueues the built-in kind
    # "cybertrain mail" with the five fields as a JSON object (`to`,
    # `subject`, `body`, `html`, `from`), and a job thread (`./<app>
    # server` or `./<app> worker`) delivers it with {.deliver} and the
    # settings in {Config} at that time. The fields are checked now, as
    # {.deliver} checks them, so a refused address or subject raises here
    # and nothing is enqueued. Render the bodies before calling
    # ({Views.render_mail}): the job has no view context.
    #
    # The whole message, body and HTML included, is stored in the
    # database (the `cybertrain_jobs` row's payload, shown on the jobs
    # page) until the job finishes, and for as long as the finished row is
    # kept.
    #
    # The job's policy:
    # - a {TimeoutError}, a {ConnectError}, or a {RejectedError} with a 4xx
    #   reply (421, greylisting's 450 / 451, 452: RFC 5321 calls them
    #   transient) is retried 60 seconds later, until 5 attempts have
    #   failed, when the row is `failed`;
    # - a {RejectedError} with a 5xx reply (a refused address will not
    #   become deliverable, a refused login needs the configuration fixed)
    #   discards the row;
    # - any other error follows the default policy ({Job}), `failed` at once
    #   unless Config#job_max_attempts says otherwise: one of the mailer's
    #   action or its views, an empty from: with no Config#smtp_from, no
    #   Config#smtp_host, a payload changed in the database.
    #
    # One message goes to all the recipients in one SMTP transaction, so
    # when the server refuses one of several recipients with a 5xx, the
    # whole job is discarded and the other recipients do not get the mail
    # either (with a 4xx it is retried for all of them). Enqueue one
    # message per recipient when they should not depend on each other.
    # @example
    #   id = Cybertrain::Mailer.deliver_later(to: user.email, subject: "Welcome", body: text, html: html)
    # @param to [String] one address, or several separated by commas
    # @param subject [String] UTF-8
    # @param body [String] UTF-8 plain text
    # @param html [String] UTF-8 HTML, "" for a plain-text message
    # @param from [String] the sender; "" for Config#smtp_from when the job runs
    # @param headers [Hash{String => String}] as {.deliver}
    # @return [Integer] the job's id
    # @raise [ArgumentError] for an address, subject or body refused
    # @raise [Cybertrain::DB::Error] when the database is not connected or
    #   the insert fails
    # @api public
    def self.deliver_later(to:, subject:, body:, html: "", from: "", cc: "", bcc: "", reply_to: "",
                           headers: MailMessage.no_headers)
      message = MailMessage.new(to: to, subject: subject, body: body, html: html, from: from, cc: cc, bcc: bcc,
                                reply_to: reply_to, headers: headers)
      Mailer.deliver_message_later(message, Time.current, "default", 0)
    end

    # {.deliver_later} for a {MailMessage}, its attachments included (in
    # the payload's `attachments` field, {.encode_attachments}), due at
    # `run_at`. The payload also names the mailer and action that built it
    # (`mailer`, `action`; "" for a message built by hand).
    # @param message [MailMessage]
    # @param run_at [Time]
    # @param queue [String]
    # @param priority [Integer]
    # @return [Integer] the job's id
    # @raise [ArgumentError] for an address, subject or body refused
    # @raise [Cybertrain::DB::Error] when the database is not connected or
    #   the insert fails
    # @api public
    def self.deliver_message_later(message, run_at, queue, priority)
      sender = message.mail_from
      recipients = message.mail_to
      title = message.mail_subject
      text = message.mail_body
      markup = message.mail_html
      Mailer.check_mailbox(sender, "from") unless sender.empty?
      Mailer.envelope_recipients(recipients, message.mail_cc, message.mail_bcc)
      Mailer.extra_headers(message.mail_cc, message.mail_reply_to, message.mail_headers)
      Mailer.check_subject(title)
      Mailer.normalize_body(text)
      Mailer.normalize_body(markup) unless markup.empty?
      fields = { "to" => recipients, "subject" => title, "body" => text, "html" => markup, "from" => sender }
      attachments = message.mail_attachments
      fields["attachments"] = Mailer.encode_attachments(attachments) unless attachments.empty?
      fields["cc"] = message.mail_cc unless message.mail_cc.empty?
      fields["bcc"] = message.mail_bcc unless message.mail_bcc.empty?
      fields["reply_to"] = message.mail_reply_to unless message.mail_reply_to.empty?
      fields["headers"] = JSON.generate(message.mail_headers) unless message.mail_headers.empty?
      fields["mailer"] = message.mail_mailer_name unless message.mail_mailer_name.empty?
      fields["action"] = message.mail_action unless message.mail_action.empty?
      Job.enqueue(JOB_KIND, JSON.generate(fields), run_at: run_at, queue: queue, priority: priority)
    end

    # When a mail of `deliver_later`'s options is due.
    # @return [Time]
    def self.later_time(wait, wait_until)
      return wait_until.to_time unless wait_until.nil?

      wait.nil? ? Time.current : Time.current + wait.to_i
    end

    # The payload of a {MailDelivery}: the mailer, its action, and what both
    # were given, as a job class's arguments are stored (Job::Arguments). The
    # locale is this thread's: the mail is rendered in it.
    # @return [String]
    # @raise [Job::SerializationError] for a value no row can hold
    def self.delivery_payload(mailer_name, action, params, arguments)
      fields = { "mailer" => mailer_name, "action" => action, "params" => Job::Arguments.dump(params),
                 "arguments" => arguments.map { |value| Job::Arguments.dump(value) } }
      Job::Arguments.add_locale(fields)
      JSON.generate(fields)
    end

    # Builds and sends the mail of a {.delivery_payload}. A record deleted
    # since, as the exception it is, is given to the class's `rescue_from`s.
    # @return [nil]
    def self.deliver_stored(args)
      Job::Arguments.use_locale(args)
      mailer = Mailer.mailer_named(Cast.str(args["mailer"]))
      action = Cast.str(args["action"])
      arguments = Job::Arguments.list
      params = Job::Arguments.keys
      begin
        Cast.array(args["arguments"]).each { |value| arguments << Job::Arguments.load_safely(value) }
        params = Job::Arguments.load_safely(args["params"])
      rescue Job::DeserializationError => e
        mailer.mailer_setup(Job::Arguments.keys, action)
        mailer.rescue_mail(e)
        return nil
      end
      MailDelivery.new(mailer, action, params, arguments).deliver_now
      nil
    end

    # Gives a message the headers its job's payload has (`headers`, a JSON
    # object in a String; "" without any).
    def self.stored_headers(message, encoded)
      return nil if encoded.empty?

      Cast.hash(JSON.parse(encoded)).each { |name, text| message.set_header(name, Cast.str(text)) }
      nil
    end

    # The "cybertrain mail" job: {.mail_job_with_timeout} with the
    # mailer's default timeout (10 s each wait).
    # @param run [Job::Run]
    # @return [nil]
    def self.run_mail_job(run)
      Mailer.mail_job_with_timeout(run, 10.0)
    end

    # The job's work: a Mailer with the settings in {Config} and `timeout`
    # seconds a wait sends the payload's fields, or {.deliver_stored} builds
    # a mailer's mail and sends it; its policy is the rescue
    # arms the job generator writes for `retry_on` / `discard_on`
    # (cybertrain/generator/jobs_emitter.rb), each class anchored at the
    # top level (spikes/NOTES.md rule 89), in a method that takes no block
    # (rules 32, 45). (A parameter rather than a constant so a test can reach the
    # TimeoutError arm quickly.)
    # @param run [Job::Run]
    # @param timeout [Float]
    # @return [nil]
    def self.mail_job_with_timeout(run, timeout)
      args = run.run_args
      begin
        if args.key?("arguments")
          Mailer.deliver_stored(args)
        else
          message = Mailer.stored_message(args)
          Mailer.new(timeout: timeout).deliver_message(message)
        end
      rescue ::Cybertrain::Mailer::TimeoutError, ::Cybertrain::Mailer::ConnectError => e
        Cybertrain::Job.retry_later(run, e, 60, false, 5)
      rescue ::Cybertrain::Mailer::RejectedError => e
        # 5xx is permanent, 4xx transient (RFC 5321 4.2.1).
        if e.smtp_code >= 500
          Cybertrain::Job.discard(run, e)
        else
          Cybertrain::Job.retry_later(run, e, 60, false, 5)
        end
      end
      nil
    end

    # The message of a {.deliver_message_later} payload.
    # @return [MailMessage]
    def self.stored_message(args)
      message = MailMessage.new(to: Cast.str(args["to"]), subject: Cast.str(args["subject"]),
                                body: Cast.str(args["body"]), html: Cast.str(args["html"]),
                                from: Cast.str(args["from"]),
                                attachments: Mailer.decode_attachments(Cast.str(args["attachments"])),
                                cc: Cast.str(args["cc"]), bcc: Cast.str(args["bcc"]),
                                reply_to: Cast.str(args["reply_to"]))
      Mailer.stored_headers(message, Cast.str(args["headers"]))
      message.mark_origin(Cast.str(args["mailer"]), Cast.str(args["action"]))
      message
    end
  end

  # {#deliver_later} here, beside the job it enqueues; the fields and
  # {#deliver_now} are in cybertrain/mailer/mail_message.rb.
  class MailMessage
    # Enqueues the message for a job thread to send
    # ({Mailer.deliver_message_later}: the fields are checked now, so a
    # refused one raises and nothing is queued), attachments included. A
    # skipped message ({MailMessage.skipped}) enqueues nothing and answers 0.
    # @example
    #   Cybertrain::MailMessage.new(to: "a@example.com", subject: "Hi", body: "Hi").deliver_later(wait: 5.minutes)
    # @param wait [Integer, nil] seconds from now (`5.minutes`)
    # @param wait_until [Time, nil]
    # @param queue [String, Symbol, nil]
    # @param priority [Integer, nil]
    # @return [Integer] the job's id, 0 for a skipped message
    # @raise [ArgumentError] for an address, subject or body refused
    # @raise [Cybertrain::DB::Error] when the database is not connected or
    #   the insert fails
    # @api public
    def deliver_later(wait: nil, wait_until: nil, queue: nil, priority: nil)
      return 0 if @mail_skipped

      Mailer.deliver_message_later(self, Mailer.later_time(wait, wait_until), (queue || "default").to_s, priority.to_i)
    end
  end

  class MailDelivery
    # Queues the action with its arguments; a job thread builds the mail and
    # sends it. The arguments are stored as a job's are: a record as its model
    # and id, which the job finds again. Whether the mail can be sent shows
    # there, in the job's row.
    # @example
    #   PasswordsMailer.reset(user).deliver_later
    #   UserMailer.with(user: user).welcome.deliver_later(wait: 5.minutes, queue: :low)
    # @param wait [Integer, nil] seconds from now (`5.minutes`)
    # @param wait_until [Time, nil]
    # @param queue [String, Symbol, nil]
    # @param priority [Integer, nil]
    # @return [Integer] the job's id
    # @raise [RuntimeError] when the mail was read before: a change made to it
    #   would be lost
    # @raise [Job::SerializationError] for an argument no row can hold
    # @api public
    def deliver_later(wait: nil, wait_until: nil, queue: nil, priority: nil)
      if @mail_built
        message = "You've accessed the message before asking to deliver it later, so you may have made local " \
                  "changes that would be silently lost: only the arguments of the mailer's action are passed to the " \
                  "job. Call deliver_later first, or change the message within the mailer"
        raise message
      end

      name = @mail_mailer.mailer_class_name
      payload = Mailer.delivery_payload(name, @mail_action_name, @mail_params, @mail_arguments)
      Job.enqueue(Mailer::JOB_KIND, payload, run_at: Mailer.later_time(wait, wait_until),
                                             queue: (queue || "default").to_s, priority: priority.to_i)
    end

    # @return [Integer]
    # @api public
    def deliver_later!(wait: nil, wait_until: nil, queue: nil, priority: nil)
      deliver_later(wait: wait, wait_until: wait_until, queue: queue, priority: priority)
    end
  end
end

# The built-in mail job, registered when this file is required; its block
# calls the concrete method (spikes/NOTES.md rule 88).
Cybertrain::Job.register(Cybertrain::Mailer::JOB_KIND, max_attempts: 5) { |run| Cybertrain::Mailer.run_mail_job(run) }
