# Cybertrain::MailDelivery -- what an action of a mailer class answers
# (docs/design.md D293): the mailer, the action and its arguments, and the
# mail once something reads or delivers it. {MailDelivery#deliver_later} is
# in cybertrain/mailer/later.rb, which needs the job queue.
require "cybertrain/job/arguments"
require "cybertrain/mailer"

module Cybertrain
  class Mailer
    # What `UserMailer.with(user: user)` answers; gen/mailers.rb writes one
    # per class, with its actions as methods.
    # @api private
    class Parameterized
      # @return [Hash{Symbol => Object}]
      attr_reader :mailer_params

      def initialize(params)
        @mailer_params = params
      end
    end

    # The mailer of a name that no class of the application has (a queued mail
    # of a class deleted since).
    # @api private
    class UnknownMailer
      def initialize(name)
        @unknown_name = name
      end

      def mailer_class_name = @unknown_name

      def mailer_setup(params, action) = nil

      def mailer_process(action, job_list)
        message = "#{@unknown_name} is not a mailer of this application"
        raise ArgumentError, message
      end

      def mailer_result = MailMessage.skipped(@unknown_name, "")

      def rescue_mail(error)
        raise error
      end

      def deliver_callbacks
        yield
      end
    end

    # The mailer of a class's name; gen/mailers.rb writes it again over the
    # application's classes.
    # @api private
    def self.mailer_named(name) = UnknownMailer.new(name)
  end

  # A mail that a mailer class builds (Rails' ActionMailer::MessageDelivery):
  #
  #     mail = UserMailer.with(user: user).welcome
  #     mail.deliver_later
  #
  # The action runs when something first reads the mail (`mail.subject`) or
  # {#deliver_now} sends it, once. {#deliver_later} stores only the action's
  # arguments; the job runs the action. Every reader of {MailMessage} is here
  # too, and answers the built mail's.
  # @api public
  class MailDelivery
    def initialize(mailer, action, params, arguments)
      @mail_mailer = mailer
      @mail_action_name = action
      @mail_params = params
      @mail_arguments = arguments
      @mail_built = false
      @mail_message = MailMessage.skipped("", "")
    end

    # The mail, built the first time. One that delivers nothing for an action
    # that did not call `mail`.
    # @return [MailMessage]
    # @api public
    def message
      build_mail unless @mail_built
      @mail_message
    end

    def build_mail
      @mail_mailer.mailer_setup(@mail_params, @mail_action_name)
      begin
        @mail_mailer.mailer_process(@mail_action_name, @mail_arguments)
      rescue StandardError => e
        @mail_mailer.rescue_mail(e)
      end
      @mail_message = @mail_mailer.mailer_result
      @mail_built = true
      nil
    end

    # Whether the action has run.
    # @return [Boolean]
    # @api public
    def processed? = @mail_built

    # Sends the mail now, inside the class's `before_deliver`,
    # `around_deliver` and `after_deliver`; one that throws `:abort` before it
    # is sent stops it. What they or the delivery raise goes to the class's
    # `rescue_from`s.
    # @example
    #   UserMailer.welcome(user).deliver_now
    # @return [MailMessage] the mail
    # @raise [Mailer::Error] a subclass, when the server cannot be reached or
    #   refuses the message
    # @raise [ArgumentError] for an address, subject or body refused
    # @api public
    def deliver_now
      mail = message
      begin
        deliver_inside(mail)
      rescue StandardError => e
        @mail_mailer.rescue_mail(e)
      end
      mail
    end

    # @return [MailMessage]
    # @api public
    def deliver_now! = deliver_now

    def deliver_inside(mail)
      catch(:abort) { @mail_mailer.deliver_callbacks { mail.deliver_now } }
      nil
    end

    # The built mail's, by {MailMessage}'s names.

    def to = message.to
    def cc = message.cc
    def bcc = message.bcc
    def from = message.from
    def reply_to = message.reply_to
    def subject = message.subject
    def body = message.body
    def html_part = message.html_part
    def text_part = message.text_part
    def multipart? = message.multipart?
    def mime_type = message.mime_type
    def content_type = message.content_type
    def attachments = message.attachments
    def header = message.header
    def message_id = message.message_id
    def in_reply_to = message.in_reply_to
    def references = message.references
    def perform_deliveries = message.perform_deliveries
    def [](name) = message[name]
    def header_text(name) = message.header_text(name)
    def mail_to = message.mail_to
    def mail_cc = message.mail_cc
    def mail_bcc = message.mail_bcc
    def mail_reply_to = message.mail_reply_to
    def mail_from = message.mail_from
    def mail_subject = message.mail_subject
    def mail_body = message.mail_body
    def mail_html = message.mail_html
    def mail_headers = message.mail_headers
    def mail_attachments = message.mail_attachments
    def mail_mailer_name = message.mail_mailer_name
    def mail_action = message.mail_action
    def mail_skipped? = message.mail_skipped?
    def mail_perform_deliveries = message.mail_perform_deliveries
    def set_header(name, value) = message.set_header(name, value)

    def to=(value)
      message.to = value
    end

    def cc=(value)
      message.cc = value
    end

    def bcc=(value)
      message.bcc = value
    end

    def from=(value)
      message.from = value
    end

    def reply_to=(value)
      message.reply_to = value
    end

    def subject=(value)
      message.subject = value
    end

    def body=(value)
      message.body = value
    end

    def perform_deliveries=(value)
      message.perform_deliveries = value
    end

    def []=(name, value)
      message[name] = value
    end
  end
end
