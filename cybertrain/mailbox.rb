# cybertrain/mailbox: Action Mailbox (docs/design.md D170), an optional
# subsystem: received mail routed to mailbox classes. The manifest (gen)
# requires it when app/mailboxes holds the application's mailboxes.
#
#   action_mailbox_inbound_emails   one received message: status, Message-ID,
#                                   checksum (Rails' table; the raw message
#                                   is its Active Storage `raw_email`)
#
#   Cybertrain::InboundEmail        a row, with `mail` (InboundMail) and
#                                   `source` (the raw bytes)
#   Cybertrain::Mailbox::Base       ApplicationMailbox's superclass:
#                                   `mail`, `inbound_email`, `process`,
#                                   `bounce_with`, `bounced!`
#   Cybertrain::Mailbox::Ingress    `POST /rails/action_mailbox/relay/inbound_emails`
#                                   (Rails' relay ingress: HTTP Basic
#                                   `actionmailbox` and
#                                   Config#inbound_email_password, the body
#                                   message/rfc822); 404 while no password
#                                   is set
#
# A message goes: ingress (or InboundEmail.create_and_extract_message_id!)
# -> a row `pending` and its raw_email -> the built-in job "cybertrain
# mailbox" -> Mailbox.route: `processing`, ApplicationMailbox's routing
# (written by gen into gen/mailboxes.rb, registered with
# Mailbox.register_router) picks a mailbox, its before_processing
# callbacks, `process`, after_processing -> `delivered`; `bounced` when a
# callback or `process` bounces; `failed` when no route matches or
# anything raises (the error is raised again, so the job records it).
require "json"
require "digest"
require "securerandom"
require "cybertrain/inbound_mail"
require "cybertrain/storage"
require "cybertrain/jobs"
require "cybertrain/mailer"
require "cybertrain/mailer/later"
require "cybertrain/http_basic"
require "cybertrain/feature"
require "cybertrain/middleware"

module Cybertrain
  # One row of action_mailbox_inbound_emails (see the file comment).
  # @api public
  class InboundEmail
    STATUSES = %w[pending processing delivered failed bounced].freeze
    # The record_type its raw_email attachment row carries (Rails' class).
    RECORD_TYPE = "ActionMailbox::InboundEmail"

    # @return [Integer]
    attr_reader :id
    # @return [String] "pending", "processing", "delivered", "failed" or "bounced"
    attr_reader :status
    # @return [String]
    attr_reader :message_id
    # @return [String] the SHA1 of the raw message, hex
    attr_reader :message_checksum

    def initialize(id, status, message_id, message_checksum)
      @id = id
      @status = status
      @message_id = message_id
      @message_checksum = message_checksum
      @mail = InboundMail.new("".b, InboundMail::Part.blank)
      @mail_parsed = false
      @duplicate = false
    end

    # Stores a received message: its row (`pending`) and its raw_email.
    # A message already stored (the same Message-ID and checksum) is not
    # stored again: the row that holds it is answered, {#duplicate?} true.
    # A message without a Message-ID gets one, as Rails gives it.
    # @param source [String] the raw message
    # @return [InboundEmail]
    # @raise [InboundMail::TooLarge]
    # @api public
    def self.create_and_extract_message_id!(source)
      mail = InboundMail.parse(source)
      message_id = mail.message_id
      message_id = "#{SecureRandom.uuid}@cybertrain.generated" if message_id.empty?
      checksum = Digest::SHA1.hexdigest(source.b)
      rows = DB.with do |c|
        c.execute("SELECT id, status FROM action_mailbox_inbound_emails WHERE message_id = ? AND message_checksum = ?",
                  Cast.binds(message_id, checksum))
      end
      unless rows.empty?
        found = InboundEmail.new(Cast.int(rows[0]["id"]), InboundEmail.status_name(Cast.int(rows[0]["status"])),
                                 message_id, checksum)
        found.mark_duplicate__mailbox
        return found
      end
      now = Model.now_string
      id = DB.with do |c|
        c.execute("INSERT INTO action_mailbox_inbound_emails (status, message_id, message_checksum, created_at, " \
                  "updated_at) VALUES (?, ?, ?, ?, ?)", Cast.binds(0, message_id, checksum, now, now))
        c.last_insert_id
      end
      Storage.attach_file(RECORD_TYPE, id, "raw_email", UploadedFile.new("message.eml", "message/rfc822", source.b))
      InboundEmail.new(id, "pending", message_id, checksum)
    end

    # The row `id`.
    # @param id [Integer]
    # @return [InboundEmail]
    # @raise [Storage::Error] when there is none
    # @api public
    def self.find(id)
      rows = DB.with do |c|
        c.execute("SELECT id, status, message_id, message_checksum FROM action_mailbox_inbound_emails WHERE id = ?",
                  Cast.binds(id))
      end
      raise Storage::Error, "no inbound email with id #{id}" if rows.empty?

      row = rows[0]
      InboundEmail.new(Cast.int(row["id"]), InboundEmail.status_name(Cast.int(row["status"])),
                       Cast.str(row["message_id"]), Cast.str(row["message_checksum"]))
    end

    # @api private
    def self.status_name(n)
      n >= 0 && n < STATUSES.size ? STATUSES[n] : "pending"
    end

    # @api private
    def mark_duplicate__mailbox
      @duplicate = true
      nil
    end

    # Whether {.create_and_extract_message_id!} found the message stored.
    # @return [Boolean]
    def duplicate? = @duplicate

    # @return [String] the raw message ("" when its raw_email is gone)
    def source = Storage.one(RECORD_TYPE, @id, "raw_email").download

    # The message, parsed once.
    # @return [InboundMail]
    def mail
      unless @mail_parsed
        @mail = InboundMail.parse(source)
        @mail_parsed = true
      end
      @mail
    end

    def pending? = @status == "pending"
    def processing? = @status == "processing"
    def delivered? = @status == "delivered"
    def failed? = @status == "failed"
    def bounced? = @status == "bounced"

    def processing! = assign_status__mailbox("processing")
    def delivered! = assign_status__mailbox("delivered")
    def failed! = assign_status__mailbox("failed")
    def bounced! = assign_status__mailbox("bounced")

    # @api private
    def assign_status__mailbox(name)
      @status = name
      DB.with do |c|
        c.execute("UPDATE action_mailbox_inbound_emails SET status = ?, updated_at = ? WHERE id = ?",
                  Cast.binds(STATUSES.index(name).to_i, Model.now_string, @id))
      end
      nil
    end

    # Enqueues the routing job (what the ingress does).
    # @return [Integer] the job's id
    def route_later = Job.enqueue(Mailbox::JOB_KIND, JSON.generate({ "id" => @id }))

    # Routes now, in this thread (what the job does; the test helpers too).
    # @return [nil]
    def route = Mailbox.route(self)

    # Deletes the row and its raw_email (Rails' incineration, by hand).
    # @return [nil]
    def destroy
      Storage.purge_record(RECORD_TYPE, @id, ["raw_email"])
      DB.with { |c| c.execute("DELETE FROM action_mailbox_inbound_emails WHERE id = ?", Cast.binds(@id)) }
      nil
    end
  end

  # See the file comment.
  # @api public
  module Mailbox
    # The built-in job kind that routes a stored message.
    JOB_KIND = "cybertrain mailbox"
    # The relay ingress's path (Rails' route).
    RELAY_PATH = "/rails/action_mailbox/relay/inbound_emails"
    # The user name the relay ingress takes (Rails').
    RELAY_USER = "actionmailbox"

    # Raised when no routing line matches a message: the row is `failed`.
    # @api public
    class RoutingError < StandardError
    end

    # The routing ApplicationMailbox declares, registered by
    # gen/mailboxes.rb.
    # @api private
    class Router
      attr_reader :router_block

      def initialize(router_block)
        @router_block = router_block
      end
    end

    ROUTERS = Array.new(0) { Router.new(nil) }

    # gen/mailboxes.rb's registration: the block routes one message.
    # @api private
    def self.register_router(&block)
      ROUTERS.clear
      ROUTERS << Router.new(block)
      nil
    end

    # Routes `inbound` (see the file comment).
    # @param inbound [InboundEmail]
    # @return [nil]
    # @api private
    def self.route(inbound)
      return nil unless inbound.pending?

      inbound.processing!
      begin
        raise RoutingError, "the application has no ApplicationMailbox routing" if ROUTERS.empty?

        ROUTERS[0].router_block.call(inbound)
      rescue StandardError => e
        inbound.failed!
        raise e
      end
      inbound.delivered! if inbound.processing?
      nil
    end

    # The job's block.
    # @api private
    def self.run_route_job(run) = Mailbox.route_id(Cast.int(run.run_args["id"]))

    # Routes the stored message `id` (what the job runs).
    # @param id [Integer]
    # @return [nil]
    # @api private
    def self.route_id(id) = Mailbox.route(InboundEmail.find(id))

    # Stores `source` and routes it now, as Rails' test helper
    # receive_inbound_email_from_source does with its jobs performed.
    # @param source [String]
    # @return [InboundEmail]
    # @api public
    def self.receive_inbound_email_from_source(source)
      inbound = InboundEmail.create_and_extract_message_id!(source)
      inbound.route unless inbound.duplicate?
      inbound
    end

    # A message built from the fields, stored and routed now (Rails'
    # receive_inbound_email_from_mail).
    # @return [InboundEmail]
    # @api public
    def self.receive_inbound_email_from_mail(to: "", from: "", subject: "", body: "", cc: "", message_id: "")
      id = message_id.empty? ? "#{SecureRandom.hex(12)}@cybertrain.test" : message_id
      source = +"From: #{from}\r\nTo: #{to}\r\n"
      source << "Cc: #{cc}\r\n" unless cc.empty?
      source << "Subject: #{subject}\r\nMessage-ID: <#{id}>\r\nMIME-Version: 1.0\r\n"
      source << "Content-Type: text/plain; charset=UTF-8\r\n\r\n#{body}"
      Mailbox.receive_inbound_email_from_source(source)
    end

    # What a mailbox class derives from (through ApplicationMailbox).
    # @api public
    class Base
      # @return [InboundEmail]
      attr_reader :inbound_email

      def initialize(inbound_email)
        @inbound_email = inbound_email
      end

      # `routing /^support@/i => :support`, `routing "a@b.c" => :x`,
      # `routing all: :inbox` in ApplicationMailbox: read by gen, which
      # writes the routing into gen/mailboxes.rb; nothing at run time.
      # @return [nil]
      def self.routing(**routes) = nil

      # `before_processing :method` / `after_processing :method`: read by
      # gen (run_processing__mailbox); nothing at run time.
      # @return [nil]
      def self.before_processing(name) = nil

      # @return [nil]
      def self.after_processing(name) = nil

      # @return [InboundMail] the message
      def mail = @inbound_email.mail

      # The mailbox's work; each mailbox defines it.
      # @return [nil]
      def process
        nil
      end

      # Runs the callbacks and `process` (gen writes the override with a
      # mailbox's before_processing / after_processing lines).
      # @return [nil]
      def run_processing__mailbox
        process
        nil
      end

      # @api private
      def perform_processing
        run_processing__mailbox
        nil
      end

      # Sends `message` later and marks the message bounced: a
      # before_processing callback that bounces stops the processing.
      # @param message [MailMessage]
      # @return [nil]
      def bounce_with(message)
        @inbound_email.bounced!
        message.deliver_later
        nil
      end

      # Marks the message bounced without a reply.
      # @return [nil]
      def bounced! = @inbound_email.bounced!

      # Whether a callback bounced (gen's run_processing__mailbox stops).
      # @return [Boolean]
      def bounced? = @inbound_email.bounced?
    end

    # The relay ingress (see the file comment).
    # @api private
    class Ingress < Middleware
      def call(ctx)
        request = ctx.request
        return super unless request.path == RELAY_PATH

        response = ctx.response
        password = Cybertrain.config.inbound_email_password
        if password.empty?
          response.status = 404
          response.content_type = "text/plain; charset=utf-8"
          response.body = "Not Found"
          return nil
        end
        unless request.post?
          response.status = 405
          response.set_header("Allow", "POST")
          response.body = ""
          return nil
        end
        auth = request.header("authorization")
        unless HttpBasic.present?(auth) && HttpBasic.matches?(HttpBasic.user_name(auth), RELAY_USER) &&
               HttpBasic.matches?(HttpBasic.password(auth), password)
          response.status = 401
          response.set_header("WWW-Authenticate", HttpBasic.challenge("Application"))
          response.content_type = "text/plain; charset=utf-8"
          response.body = HttpBasic::DENIED
          return nil
        end
        type = request.header("content-type").downcase
        semi = type.index(";")
        type = type[0, semi] unless semi.nil?
        unless type.strip == "message/rfc822"
          response.status = 415
          response.body = ""
          return nil
        end
        begin
          inbound = InboundEmail.create_and_extract_message_id!(request.body)
          inbound.route_later unless inbound.duplicate?
          response.status = 204
        rescue InboundMail::TooLarge
          response.status = 413
        end
        response.body = ""
        nil
      end
    end

    # The subsystem's feature: the ingress in the stack.
    # @api private
    class MailboxFeature < Feature
      def feature_name = "mailbox"
      def feature_rank = 70

      def feature_middleware(app, config)
        Ingress.new(app)
      end
    end
  end
end

# Rails' test helper names.
# @api public
def receive_inbound_email_from_mail(to: "", from: "", subject: "", body: "", cc: "", message_id: "")
  Cybertrain::Mailbox.receive_inbound_email_from_mail(to: to, from: from, subject: subject, body: body, cc: cc,
                                                      message_id: message_id)
end

# @api public
def receive_inbound_email_from_source(source)
  Cybertrain::Mailbox.receive_inbound_email_from_source(source)
end

Cybertrain::Job.register(Cybertrain::Mailbox::JOB_KIND, max_attempts: 1) do |run|
  Cybertrain::Mailbox.run_route_job(run)
end
Cybertrain::Features.register_feature(Cybertrain::Mailbox::MailboxFeature.new)
