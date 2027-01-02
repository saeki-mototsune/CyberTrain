# Cybertrain::Mailer -- e-mail through an SMTP server, plain text or
# multipart/alternative with an HTML part, with every wait bounded, sent
# now (deliver) or by a job (deliver_later).
#
# The dialogue is Spinel's Net::SMTP (ruby/net-smtp, in the `net` package
# that ships with the compiler), over a connection this file makes with the
# outbound HTTP client's socket layer (cybertrain/net/socket.rb): the host
# name resolved once, every address dialled in order with a non-blocking
# connect, and each command's reads and writes limited by a per-wait timeout
# and by the delivery's overall deadline. A stalled SMTP server therefore
# never holds an OS worker for long (with the default SPINEL_WORKERS=1, the
# whole web server).
#
# The client sends the 220 greeting's EHLO, STARTTLS (the default mode, port
# 587) and EHLO again, AUTH PLAIN when a user is configured, MAIL FROM, one
# RCPT TO per recipient, DATA (dot-stuffed by Net::SMTP), QUIT. Implicit TLS
# (port 465) wraps the connection before the greeting; plain text (port 25)
# sends no credentials to anything but a loopback address. No SMTPUTF8
# (addresses are ASCII), no AUTH LOGIN or CRAM-MD5.
#
# net/smtp requires Spinel's openssl package, so a program that sends mail
# links libssl and libcrypto, and both TLS modes work without
# `require "cybertrain/net/tls"` (which `require "cybertrain"` loads anyway).
#
# The password is never part of an error message, a log line or the boot
# banner; the only place it travels is the AUTH PLAIN command, over TLS
# (or to a loopback address).
#
# Mailer.deliver_later and the built-in "cybertrain mail" job are in
# cybertrain/mailer/later.rb (which cybertrain.rb requires), so this file
# needs no database: a program that only sends mail links no SQLite and
# loads under CRuby.
require "base64"
require "cybertrain/clock"
require "cybertrain/config"
require "cybertrain/crypto"
require "cybertrain/net/socket"
require "cybertrain/static_binary"
require "cybertrain/truncate_bytes"
require "net/smtp"

module Cybertrain
  # Sends e-mail through an SMTP server: plain text, or with `html:` a
  # multipart/alternative message, now ({.deliver}) or from a job
  # ({.deliver_later}).
  # @example config from the environment (CYBERTRAIN_SMTP_HOST, ...)
  #   require "cybertrain/mailer"
  #
  #   begin
  #     Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello!\n")
  #   rescue Cybertrain::Mailer::Error => e
  #     Cybertrain.logger.warn("mail: #{e.message}") # never contains the password or an address
  #   end
  # @example explicit settings
  #   mailer = Cybertrain::Mailer.new(host: "smtp.example.com", user: "app", password: ENV["SMTP_PASSWORD"].to_s,
  #                                   from: "noreply@example.com")
  #   mailer.deliver(to: "a@example.com, b@example.com", subject: "Report", body: text)
  # @example HTML from a partial, sent by a job
  #   html = Cybertrain::Views.render_mail("mail/welcome", user: user)
  #   Cybertrain::Mailer.deliver_later(to: user.email, subject: "Welcome", body: "Welcome!\n", html: html)
  # @api public
  class Mailer
    # The base of every error a delivery raises. Messages name the server
    # (host:port) and the step, never the password and never a sender's or
    # recipient's address: a message goes into logs, a job's `last_error`
    # and error reports.
    # @api public
    class Error < StandardError
    end

    # Connecting, a TLS step, a read or a write took longer than `timeout`,
    # or the whole delivery longer than `deadline`.
    # @api public
    class TimeoutError < Error
    end

    # The connection could not be made (refused, unreachable, the host name
    # did not resolve) or was reset.
    # @api public
    class ConnectError < Error
    end

    # TLS was needed and failed: the handshake (including a certificate that
    # does not verify), or a server that does not offer STARTTLS.
    # @api public
    class TLSError < Error
    end

    # The server's replies are not SMTP, are too long, or the connection
    # closed in the middle of the dialogue.
    # @api public
    class ProtocolError < Error
    end

    # Credentials would travel in plain text: `tls: "none"` with a user, to
    # an address that is not loopback. Raised before anything is sent.
    # @api public
    class InsecureError < Error
    end

    # The server answered a step with a code other than the one that step
    # needs (a 4xx or 5xx): a greeting of 421, a 535 to AUTH, a 550 to RCPT.
    # The message is the server, the step and the code
    # ("smtp.example.com:465: RCPT TO rejected with 550"). The refused
    # address and the server's text, which often quotes it, are only in
    # {#smtp_recipient} and {#smtp_reply}.
    # @example
    #   rescue Cybertrain::Mailer::RejectedError => e
    #     user.update(email_bounced: true) if e.smtp_step == "RCPT TO" && e.smtp_code == 550
    # @api public
    class RejectedError < Error
      # The SMTP reply code, e.g. 550.
      # @return [Integer]
      # @api public
      attr_reader :smtp_code

      # The step the server refused: "the greeting", "EHLO", "STARTTLS",
      # "AUTH", "MAIL FROM", "RCPT TO", "DATA" or "the message" (the reply
      # after its last line).
      # @return [String]
      # @api public
      attr_reader :smtp_step

      # The server's reply, code included, its lines joined with " / ", as
      # printable ASCII and at most 300 bytes. It may quote an address, so
      # it is not in the message.
      # @return [String]
      # @api public
      attr_reader :smtp_reply

      # The recipient's address refused at "RCPT TO", "" at another step.
      # @return [String]
      # @api public
      attr_reader :smtp_recipient

      def initialize(message, code, step = "", reply = "", recipient = "")
        super(message)
        @smtp_code = code
        @smtp_step = step
        @smtp_reply = reply
        @smtp_recipient = recipient
      end
    end

    # Spinel's Net::SMTP (ruby/net-smtp, the `net` package that ships with
    # the compiler) with the waits the Mailer bounds: it dials over a socket
    # the Mailer connected ({Net::TcpStream}, every address in order, the
    # deadline counted), bounds each command's reads and writes by the
    # per-wait timeout and the delivery's deadline ({Net::Timer}), and
    # records which step each command is, so an error names it. Internal.
    class SmtpClient < ::Net::SMTP
      # The step goes into every error's message, so it never holds an
      # address: a RCPT TO's is in mail_recipient.
      def mail_step=(step)
        @mail_step = step
        @mail_recipient = ""
      end

      def mail_step
        @mail_step || "the greeting"
      end

      def start_recipient(address)
        self.mail_step = "RCPT TO"
        @mail_recipient = address
        nil
      end

      # The address of the RCPT TO under way, "" at another step.
      def mail_recipient
        @mail_recipient || ""
      end

      def mail_label
        @mail_label
      end

      # `tcp` is the connected socket the delivery dials through; `timer`
      # bounds every wait.
      def mail_setup(tcp, timer, label)
        @mail_tcp = tcp
        @mail_timer = timer
        @mail_label = label
        # The greeting's read and an implicit TLS handshake come before the
        # first command: bound them as one.
        limit = timer.wait_limit("the greeting")
        @mail_wait = limit
        self.open_timeout = limit
        self.read_timeout = limit
        nil
      end

      # The wait the last command was given, for the timeout's message.
      def mail_wait
        @mail_wait
      end

      def ehlo(domain)
        @mail_step = "EHLO"
        super
      end

      def starttls
        @mail_step = "STARTTLS"
        super
      end

      def authenticate(user, secret, authtype = :plain)
        @mail_step = "AUTH"
        unless capable_plain_auth?
          raise Mailer::ProtocolError, "#{@mail_label}: the server does not offer AUTH PLAIN"
        end

        super
      end

      def close_quietly
        @socket.close if @socket && !@socket.closed?
        @socket = nil
        @mail_tcp.close unless @mail_tcp.closed?
        nil
      rescue StandardError
        nil
      end

      private

      # The socket the Mailer connected, not a second connection.
      def tcp_socket(_address, _port)
        @mail_tcp
      end

      # A reply: at most MAX_REPLY_LINES lines of at most
      # MAX_REPLY_LINE_BYTES each (Net::SMTP reads any number of any length),
      # then parsed as Net::SMTP parses it.
      def recv_response
        buf = String.new
        count = 0
        while true
          # What is left of the deadline, line by line: a server that
          # trickles a long reply cannot hold the delivery past it.
          limit = @mail_timer.wait_limit(mail_step)
          @mail_wait = limit
          @socket.read_timeout = limit
          line = mail_read_line
          buf << line << "\n"
          count += 1
          if count > MAX_REPLY_LINES
            raise Mailer::ProtocolError, "#{@mail_label}: a reply of more than #{MAX_REPLY_LINES} lines"
          end
          break unless line.byteslice(3, 1) == "-"
        end
        ::Net::SMTP::Response.parse(buf)
      end

      # One reply line, cut off past MAX_REPLY_LINE_BYTES where the
      # protocol layer can (Spinel's readuntil takes a limit; CRuby's
      # net-protocol 0.2, under the preview, does not).
      def mail_read_line
        if defined?(::Net::ReadLimitExceeded)
          begin
            return @socket.readuntil("\n", false, limit: MAX_REPLY_LINE_BYTES).chop
          rescue ::Net::ReadLimitExceeded
            raise Mailer::ProtocolError, "#{@mail_label}: a reply line of more than #{MAX_REPLY_LINE_BYTES} bytes"
          end
        end
        @socket.readline
      end

      # DATA's reply: a refusal is the server's (RejectedError naming DATA),
      # and once it is 354 the step is the message.
      def check_continue(res)
        raise res.exception_class.new(res) unless res.continue?

        @mail_step = "the message"
        nil
      end

      # Every command's reads and writes: the per-wait timeout, or what is
      # left of the deadline when that is less. The TLS handshake too.
      def critical(&block)
        limit = @mail_timer.wait_limit(mail_step)
        @mail_wait = limit
        self.open_timeout = limit
        if @socket
          @socket.read_timeout = limit
          @socket.write_timeout = limit
        end
        super
      end
    end

    # RFC 5321 allows 512 bytes; servers send longer EHLO lines.
    MAX_REPLY_LINE_BYTES = 4096
    MAX_REPLY_LINES = 100
    MAX_REPLY_SHOWN = 300
    MAX_RECIPIENTS = 100
    # RFC 5321 4.5.3.1: 64 for the local part, 254 in all (a path is 256
    # with its angle brackets).
    MAX_LOCAL_PART_BYTES = 64
    MAX_ADDRESS_BYTES = 254
    MAX_SUBJECT_BYTES = 998
    # A line of a message may be 998 bytes before its CRLF (RFC 5322 2.1.1).
    MAX_LINE_BYTES = 998
    # Raw bytes per RFC 2047 encoded word: 60 base64 characters, a word of
    # 72 with its "=?UTF-8?B?" and "?=".
    ENCODED_WORD_BYTES = 45

    # @return [String] the SMTP server
    # @api public
    attr_reader :mail_host
    # @return [Integer] its port
    # @api public
    attr_reader :mail_port
    # @return [String] the AUTH user, "" for none
    # @api public
    attr_reader :mail_user
    # @return [String] the default sender address
    # @api public
    attr_reader :mail_from
    # @return [String] "starttls", "tls" or "none"
    # @api public
    attr_reader :mail_tls
    # @return [Float] seconds any one wait may take
    # @api public
    attr_reader :mail_timeout
    # @return [Float] seconds a whole delivery may take
    # @api public
    attr_reader :mail_deadline
    # @return [Symbol] :smtp (connect and send), :test (store in
    #   {.deliveries}) or :log (write to the log)
    # @api public
    attr_reader :mail_delivery_method

    # What {#deliver} answers for a message stored in {.deliveries}.
    # @return [String]
    # @api public
    STORED_REPLY = "250 2.0.0 stored in Mailer.deliveries"

    # What {#deliver} answers for a message written to the log.
    # @return [String]
    # @api public
    LOGGED_REPLY = "250 2.0.0 written to the log"

    # The port a mode uses when none is configured: 587 (submission) for
    # starttls, 465 (submissions) for tls, 25 for none.
    # @param tls [String]
    # @return [Integer]
    # @api public
    def self.default_port(tls)
      return 465 if tls == "tls"
      return 25 if tls == "none"

      587
    end

    # Each setting defaults to {Config}'s (`smtp_host`, `smtp_port`, ...,
    # from the CYBERTRAIN_SMTP_* environment variables).
    # @param host [String] the SMTP server's name (or an IP address; TLS
    #   checks the certificate against this name, so give a name for TLS)
    # @param port [Integer] 0 for the mode's port ({.default_port})
    # @param user [String] the AUTH PLAIN user; "" sends no AUTH
    # @param password [String] never logged or shown
    # @param from [String] the sender address {#deliver} uses by default
    # @param tls [String] "starttls" (the default), "tls" (implicit TLS) or
    #   "none" (plain text; refuses to send credentials except to loopback)
    # @param timeout [Numeric] seconds for each wait. Default 10.
    # @param deadline [Numeric] seconds for a whole delivery, name
    #   resolution included. Default 60.
    # @param helo [String] the name sent with EHLO. Default "localhost".
    # @param delivery_method [Symbol] :smtp, or :test to store each message
    #   in {.deliveries}, or :log to write it to the log (development and
    #   test only), instead of connecting (no host is needed then).
    #   Default Config#mail_delivery_method: :test in the test environment;
    #   in development, :log when neither it nor a host is given.
    # @raise [ArgumentError] an empty host, an unknown mode, a port out of
    #   range, a timeout that is not positive, a delivery method that is not
    #   :smtp, :test or :log, :log outside development and test
    # @api public
    def initialize(host: Cybertrain.config.smtp_host, port: Cybertrain.config.smtp_port,
                   user: Cybertrain.config.smtp_user, password: Cybertrain.config.smtp_password,
                   from: Cybertrain.config.smtp_from, tls: Cybertrain.config.smtp_tls,
                   timeout: 10, deadline: 60, helo: "localhost",
                   delivery_method: Cybertrain.config.mail_delivery_method_for(host.to_s))
      @mail_delivery_method = delivery_method
      unless delivery_method == :smtp || delivery_method == :test || delivery_method == :log
        refusal = "delivery_method must be :smtp, :test or :log (got #{delivery_method.inspect})"
        raise ArgumentError, refusal
      end
      # Boot refuses the setting; this covers a program that does not boot
      # (a task) and a method given here.
      if delivery_method == :log && !Cybertrain.config.local?
        raise ArgumentError, "the delivery method #{Cybertrain.config.mail_log_refusal}"
      end
      @mail_host = host.to_s.downcase
      @mail_tls = tls.to_s.downcase
      @mail_user = user.to_s
      @password = password.to_s
      @mail_from = from.to_s
      @mail_timeout = timeout.to_f
      @mail_deadline = deadline.to_f
      @helo_name = helo.to_s
      # :test and :log connect nowhere, so they need no host (a given one is
      # still checked).
      unless @mail_delivery_method != :smtp && @mail_host.empty?
        if @mail_host.empty?
          raise ArgumentError, "no SMTP host: set CYBERTRAIN_SMTP_HOST (Config#smtp_host) or pass host:"
        end
        raise ArgumentError, "the SMTP host name is malformed" unless Mailer.host_name?(@mail_host)
      end
      unless @mail_tls == "starttls" || @mail_tls == "tls" || @mail_tls == "none"
        raise ArgumentError, "tls must be \"starttls\", \"tls\" or \"none\""
      end
      raise ArgumentError, "the EHLO name is malformed" unless Mailer.host_name?(@helo_name)

      configured_port = port.to_i
      if configured_port < 0 || configured_port > 65_535
        raise ArgumentError, "the SMTP port must be from 1 to 65535 (0 for the mode's)"
      end

      @mail_port = configured_port == 0 ? Mailer.default_port(@mail_tls) : configured_port
      raise ArgumentError, "timeout must be positive" unless @mail_timeout > 0.0
      raise ArgumentError, "deadline must be positive" unless @mail_deadline > 0.0
    end

    # Sends one message with the settings in {Config} (`Mailer.new`'s
    # defaults).
    # @param to [String] one address, or several separated by commas
    # @param subject [String] UTF-8; non-ASCII is RFC 2047-encoded
    # @param body [String] UTF-8 plain text, any line endings
    # @param html [String] UTF-8 HTML; when not empty the message is
    #   multipart/alternative, `body` its text part and this its HTML part
    #   ({Message.build})
    # @param from [String] the sender; "" for Config#smtp_from
    # @param headers [Hash{String => String}] other headers, by name
    #   ({MailMessage#set_header})
    # @return [String] the server's reply to the message ("250 2.0.0 Ok:
    #   queued as ..."); with Config#mail_delivery_method :test (the test
    #   environment's default) the message is checked and stored in
    #   {.deliveries} instead, and the answer is "250 2.0.0 stored in
    #   Mailer.deliveries"; with :log (development without an SMTP host) it
    #   is checked and written to the log, and the answer is {LOGGED_REPLY}
    # @raise [Error] a subclass; ArgumentError for an address, subject or body refused
    # @api public
    def self.deliver(to:, subject:, body:, html: "", from: "", cc: "", bcc: "", reply_to: "",
                     headers: MailMessage.no_headers)
      Mailer.new.deliver(to: to, subject: subject, body: body, html: html, from: from, cc: cc, bcc: bcc,
                         reply_to: reply_to, headers: headers)
    end

    # Sends one message.
    # @param to [String] one address, or several separated by commas
    # @param subject [String] UTF-8; non-ASCII is RFC 2047-encoded
    # @param body [String] UTF-8 plain text, any line endings
    # @param html [String] UTF-8 HTML; when not empty the message is
    #   multipart/alternative (the text part, then the HTML part, both
    #   base64, {Message.build}) with a random boundary
    # @param from [String] the sender; "" for the mailer's `from:`
    # @param headers [Hash{String => String}] as {.deliver}
    # @return [String] the server's reply to the message; with the delivery
    #   method :test nothing connects: the message, checked as for SMTP, is
    #   appended to {.deliveries} and the answer is {STORED_REPLY}; with
    #   :log it is written to the log and the answer is {LOGGED_REPLY}
    # @raise [Error] a subclass; ArgumentError for an address, subject or body refused
    # @api public
    def deliver(to:, subject:, body:, html: "", from: "", cc: "", bcc: "", reply_to: "",
                headers: MailMessage.no_headers)
      deliver_message(MailMessage.new(to: to, subject: subject, body: body, html: html, from: from, cc: cc, bcc: bcc,
                                      reply_to: reply_to, headers: headers))
    end

    # Sends a {MailMessage} with the settings in {Config}: what
    # {MailMessage#deliver_now} calls, its attachments included.
    # @param message [MailMessage]
    # @return [String] as {.deliver}
    # @raise [Error] a subclass; ArgumentError for an address, subject or body refused
    # @api public
    def self.deliver_message(message)
      Mailer.new.deliver_message(message)
    end

    # Sends a {MailMessage}: {#deliver} with its attachments. With
    # attachments the message is multipart/mixed ({Message.build_mime});
    # with the delivery method :test the message itself, checked as for
    # SMTP, is appended to {.deliveries} (its `mail_from` the sender used);
    # with :log it is written to the log.
    # @param message [MailMessage]
    # @return [String] as {#deliver}
    # @raise [Error] a subclass; ArgumentError for an address, subject or body refused
    # @api public
    def deliver_message(message)
      # Rails' interceptors (D156): they may change the message or stop it.
      Mailer.run_interceptors(message)
      return "" unless message.mail_perform_deliveries

      given = message.mail_from
      sender_item = given.empty? ? @mail_from : given
      Mailer.check_mailbox(sender_item, "from")
      sender = Mailer.bare_address(message.mail_envelope_sender(sender_item))
      to = message.mail_to
      to_items = Mailer.mailboxes(to, "to")
      recipients = Mailer.envelope_recipients(to, message.mail_cc, message.mail_bcc)
      headers = Mailer.extra_headers(message.mail_cc, message.mail_reply_to, message.mail_headers)
      title = message.mail_subject
      Mailer.check_subject(title)
      text = Mailer.normalize_body(message.mail_body)
      markup = message.mail_html
      attachments = message.mail_attachments
      built = ""
      unless markup.empty? && attachments.empty?
        boundary = String.new
        boundary << "=_cybertrain_" << Crypto.random_token(16)
        built = Message.build_mime(sender_item, to, title, text, markup, attachments, boundary, headers)
      end
      if @mail_delivery_method == :test
        stored = MailMessage.new(to: to, subject: title, body: message.mail_body, html: markup, from: sender_item,
                                 attachments: attachments, cc: message.mail_cc, bcc: message.mail_bcc,
                                 reply_to: message.mail_reply_to, headers: message.mail_headers)
        stored.mark_origin(message.mail_mailer_name, message.mail_action)
        reply = Mailer.store_delivery(stored)
        Mailer.run_observers(stored)
        return reply
      end
      if @mail_delivery_method == :log
        reply = Mailer.log_delivery(message, sender_item, text)
        Mailer.run_observers(message)
        return reply
      end

      head = MailHead.new(sender_item, to_items, headers, message.header_text("Date").to_s)
      reply = perform(sender, recipients, title, text, built, head)
      Mailer.run_observers(message)
      reply
    end

    # Every message delivered with the delivery method :test, oldest first
    # (Rails' `ActionMailer::Base.deliveries`): what a test reads. The
    # test harness (cybertrain/test_help) empties it before every test.
    # Nothing else empties it, so it is for tests: a process that kept
    # :test while serving would keep every mail in memory (boot logs a
    # warning then, {Config#mail_delivery_warning}). Appends take a lock;
    # reads and `clear` do not, so read it from the test's thread while no
    # job thread runs (a test program starts none).
    # @example
    #   assert_equal "Welcome", Cybertrain::Mailer.deliveries.last.mail_subject
    # @return [Array<MailMessage>]
    # @api public
    def self.deliveries
      @deliveries
    end

    # Whether the mails that mailers build from now on are sent (Rails'
    # `perform_deliveries`); a message's own says it for that one.
    # @return [Boolean]
    # @api public
    def self.perform_deliveries = @perform_deliveries

    # @api public
    def self.perform_deliveries=(value)
      @perform_deliveries = value ? true : false
    end

    # Appends `message` to {.deliveries}, under a lock (request and job
    # threads may deliver at once), and answers {STORED_REPLY}.
    def self.store_delivery(message)
      DELIVERIES_LOCK.synchronize { @deliveries << message }
      STORED_REPLY
    end

    # The Net errors translated into the Mailer's, in a method that takes no
    # block (NOTES rules 32, 45), told apart by rescue clause (rule 47).
    # `built` is the multipart message ({Message.build}), "" for plain text
    # (built during the dialogue, its encoding depending on 8BITMIME).
    def perform(sender, recipients, title, text, built, head)
      begin
        exchange(sender, recipients, title, text, built, head)
      rescue Net::TimeoutError => e
        raise TimeoutError, e.message
      rescue Net::TlsError => e
        raise TLSError, e.message
      rescue Net::ConnectError => e
        raise ConnectError, e.message
      rescue Net::LimitError, Net::ProtocolError => e
        raise ProtocolError, e.message
      end
    end

    # "smtp.example.com:587", what error messages name.
    def mail_label
      @mail_host.include?(":") ? "[#{@mail_host}]:#{@mail_port}" : "#{@mail_host}:#{@mail_port}"
    end

    def exchange(sender, recipients, title, text, built, head)
      label = mail_label
      timer = Net::Timer.new(label, @mail_timeout, @mail_deadline)
      endpoint = Net.resolve(@mail_host, @mail_port, label)
      timer.wait_limit("resolving the host name") # the deadline, after the blocking lookup
      endpoint = Mailer.loopback_only(endpoint, label) if @mail_tls == "none" && !@mail_user.empty?
      # Every address in order, the next when one refuses (on macOS
      # `localhost` is ::1 first), as the HTTP client dials.
      tcp = Net::TcpStream.connect_to(endpoint, @mail_port, label, timer)
      client = SmtpClient.new(@mail_host, @mail_port, tls: @mail_tls == "tls",
                                                      starttls: @mail_tls == "starttls" ? :always : false)
      client.mail_setup(tcp.tcp_socket, timer, label)
      begin
        converse(client, sender, recipients, title, text, built, head)
      rescue ::Net::SMTPUnsupportedCommand
        raise TLSError, "#{label}: the server does not offer STARTTLS; use tls \"tls\" (port 465) or \"none\""
      rescue ::Net::SMTPAuthenticationError, ::Net::SMTPServerBusy, ::Net::SMTPSyntaxError,
             ::Net::SMTPFatalError => e
        raise Mailer.rejection(client, e.response.status.to_i, e.response.string)
      rescue ::Net::SMTPUnknownError
        raise ProtocolError, "#{label}: the server's reply is not SMTP"
      rescue ::Net::ReadTimeout
        timer.timed_out!("reading", client.mail_wait)
      rescue ::Net::WriteTimeout
        timer.timed_out!("writing", client.mail_wait)
      rescue ::Net::OpenTimeout
        timer.timed_out!("the TLS handshake", client.mail_wait)
      rescue OpenSSL::SSL::SSLError => e
        reason = StaticBinary.tls_failure(Mailer.printable(e.message, MAX_REPLY_SHOWN))
        raise TLSError, "#{label}: TLS handshake failed: #{reason}"
      rescue Errno::ECONNRESET, Errno::EPIPE
        raise ConnectError, "#{label}: connection reset during #{client.mail_step}"
      rescue EOFError, IOError
        raise ProtocolError, "#{label}: the connection closed during #{client.mail_step}"
      rescue SystemCallError => e
        raise ConnectError, "#{label}: #{client.mail_step} failed (errno #{e.errno})"
      ensure
        client.close_quietly
      end
    end

    # The dialogue, through Net::SMTP: the greeting, EHLO, STARTTLS and
    # EHLO again (tls "starttls"), AUTH PLAIN when a user is configured,
    # MAIL FROM (BODY=8BITMIME for an 8bit body), one RCPT TO per
    # recipient, DATA, QUIT. Net::SMTP dot-stuffs the message. After
    # STARTTLS it reads only through the TLS stream, so bytes the server
    # sent in plain text after its 220 are never read as replies.
    def converse(client, sender, recipients, title, text, built, head)
      if @mail_user.empty?
        client.start(helo: @helo_name)
      else
        client.start(helo: @helo_name, user: @mail_user, secret: @password, authtype: :plain)
      end
      # A multipart message is 7-bit: its parts are base64.
      encoding = built.empty? ? Mailer.body_encoding(text, client.capable?("8BITMIME")) : "7bit"
      client.mail_step = "MAIL FROM"
      if encoding == "8bit"
        Mailer.expect_reply(client, client.mailfrom(::Net::SMTP::Address.new(sender, "BODY=8BITMIME")), 250, 250)
      else
        Mailer.expect_reply(client, client.mailfrom(sender), 250, 250)
      end
      i = 0
      while i < recipients.size
        client.start_recipient(recipients[i])
        Mailer.expect_reply(client, client.rcptto(recipients[i]), 250, 251)
        i += 1
      end
      client.mail_step = "DATA" # "the message" once the server answers 354
      accepted = client.data(Mailer.message_for(head.head_from, head.head_to, title, text, built, encoding,
                                                head.head_extra, head.head_date))
      Mailer.expect_reply(client, accepted, 250, 250)
      Mailer.quit_quietly(client)
      Mailer.reply_summary(accepted.string)
    end

    # Net::SMTP takes any 2xx; MAIL FROM, RCPT TO and the message need the
    # code they always needed (`code`, or `also` for RCPT's 251), else
    # RejectedError with the server's code, as before.
    def self.expect_reply(client, reply, code, also)
      got = reply.status.to_i
      return nil if got == code || got == also

      raise Mailer.rejection(client, got, reply.string)
    end

    # The RejectedError for a reply of `code` to the client's current step.
    # The message leaves out the address and the server's text, which often
    # quotes it; both are in the error's readers.
    def self.rejection(client, code, raw)
      step = client.mail_step
      RejectedError.new("#{client.mail_label}: #{step} rejected with #{code}", code, step, Mailer.reply_summary(raw),
                        client.mail_recipient)
    end

    # QUIT, and its 221 if it comes; the message is already accepted, so a
    # failure here is not one of the delivery's.
    def self.quit_quietly(client)
      client.mail_step = "QUIT"
      client.quit
      nil
    rescue StandardError
      nil
    end

    # "550 5.1.1 no such user": a reply's lines, the code and separator of
    # each after the first removed, joined with " / ", at most
    # MAX_REPLY_SHOWN bytes of printable ASCII (an application may log what
    # {.deliver} answers, or {RejectedError#smtp_reply}).
    def self.reply_summary(raw)
      lines = raw.split("\n")
      text = String.new
      i = 0
      while i < lines.size
        line = lines[i].chomp("\r")
        unless line.empty?
          if text.empty?
            text << line.byteslice(0, 3).to_s
            text << " " << line.byteslice(4, line.bytesize - 4).to_s if line.bytesize > 4
          else
            text << " / " << (line.bytesize > 4 ? line.byteslice(4, line.bytesize - 4).to_s : "")
          end
        end
        i += 1
      end
      Mailer.printable(text, MAX_REPLY_SHOWN)
    end

    # The loopback addresses of `endpoint`, for credentials in plain text
    # (tls "none"): the others are skipped, and when none is left the
    # delivery is refused before connecting (InsecureError, naming the first).
    def self.loopback_only(endpoint, label)
      kept = Net::Endpoint.new
      i = 0
      while i < endpoint.endpoint_count
        ip = endpoint.endpoint_ip_at(i)
        kept.offer(ip, endpoint.endpoint_family_at(i)) if Net::Address.blocked_reason(ip) == "loopback"
        i += 1
      end
      unless kept.found?
        refusal = "#{label}: refusing to send credentials in plain text to #{endpoint.endpoint_ip}; " \
                  "use tls \"starttls\" or \"tls\" (tls \"none\" authenticates to loopback only)"
        raise InsecureError, refusal
      end
      kept
    end

    # ---- addresses ----------------------------------------------------------

    # Raises ArgumentError unless `address` is a bare ASCII address
    # (local@domain): no display name, angle brackets, spaces, CR or LF,
    # commas, quotes or other characters that could end the SMTP command or
    # the header it goes into. The message never repeats the address (a
    # header-injection attempt is a CRLF and a header).
    def self.check_address(address, field)
      problem = Mailer.address_problem(address)
      raise ArgumentError, "the #{field} address #{problem}" unless problem.empty?

      nil
    end

    # `""` when `address` is a bare ASCII address {Mailer.deliver} accepts
    # (local@domain: no display name, angle brackets, spaces, CR or LF,
    # commas or quotes; at most 254 bytes, 64 before the @), else why
    # not, as a phrase such as `"has no @"`.
    # @param address [String] one address
    # @return [String]
    # @api public
    def self.address_problem(address)
      s = address.to_s # NOTES rule 62
      n = s.bytesize
      return "is empty" if n == 0
      return "is longer than #{MAX_ADDRESS_BYTES} bytes" if n > MAX_ADDRESS_BYTES

      at = -1
      i = 0
      while i < n
        b = s.getbyte(i)
        return "contains CR or LF" if b == 13 || b == 10
        return "contains a space, a control character or a non-ASCII byte" if b <= 32 || b >= 127
        return "contains a character not allowed in a bare address (<>()[],;:\\\")" if Mailer.special_byte?(b)

        if b == 64
          return "contains more than one @" if at >= 0

          at = i
        end
        i += 1
      end
      return "has no @" if at < 0
      return "has an empty local part" if at == 0
      return "has an empty domain" if at == n - 1
      return "has a local part longer than #{MAX_LOCAL_PART_BYTES} bytes" if at > MAX_LOCAL_PART_BYTES

      ""
    end

    # RFC 5322 specials other than "@" and ".".
    def self.special_byte?(b)
      b == 60 || b == 62 || b == 40 || b == 41 || b == 91 || b == 93 || b == 44 || b == 59 ||
        b == 58 || b == 92 || b == 34
    end

    # "a@x, b@y" into its addresses, each checked; at least one, at most
    # MAX_RECIPIENTS.
    # @return [Array<String>]
    def self.split_recipients(to)
      list = Array.new(0) { "" }
      parts = to.to_s.split(",")
      i = 0
      while i < parts.size
        address = parts[i].strip
        unless address.empty?
          Mailer.check_address(address, "to")
          list << address
        end
        i += 1
      end
      raise ArgumentError, "no recipient (to: is empty)" if list.empty?
      raise ArgumentError, "more than #{MAX_RECIPIENTS} recipients" if list.size > MAX_RECIPIENTS

      list
    end

    # A host name or IPv4 literal: letters, digits, "-", ".", "_"; or an
    # IPv6 literal (hex digits, ":", ".").
    def self.host_name?(text)
      n = text.bytesize
      return false if n == 0 || n > 253

      i = 0
      while i < n
        b = text.getbyte(i)
        ok = (b >= 48 && b <= 58) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 46 || b == 95
        return false unless ok

        i += 1
      end
      true
    end

    # ---- the message ----------------------------------------------------------

    # Raises ArgumentError for a subject with CR, LF or NUL (header
    # injection), invalid UTF-8, or more than MAX_SUBJECT_BYTES bytes.
    def self.check_subject(subject)
      if subject.bytesize > MAX_SUBJECT_BYTES
        raise ArgumentError, "the subject is longer than #{MAX_SUBJECT_BYTES} bytes"
      end

      i = 0
      n = subject.bytesize
      while i < n
        b = subject.getbyte(i)
        raise ArgumentError, "the subject contains CR, LF or NUL" if b == 13 || b == 10 || b == 0
        i += 1
      end
      raise ArgumentError, "the subject is not valid UTF-8" unless Mailer.utf8?(subject)

      nil
    end

    # Valid UTF-8 whatever the String's tag (a binary String under CRuby is
    # checked as UTF-8 too; NOTES rule 52).
    def self.utf8?(text)
      s = text.to_s
      u = s.encoding.to_s == "UTF-8" ? s : s.dup.force_encoding("UTF-8")
      u.valid_encoding?
    end

    # The body with every line ending (CRLF, LF, a lone CR) made CRLF, and
    # a final CRLF. Raises ArgumentError for invalid UTF-8 or a NUL byte.
    def self.normalize_body(body)
      raise ArgumentError, "the body is not valid UTF-8" unless Mailer.utf8?(body)

      out = String.new
      n = body.bytesize
      start = 0
      i = 0
      while i < n
        b = body.getbyte(i)
        raise ArgumentError, "the body contains a NUL byte" if b == 0

        if b == 13 || b == 10
          out << body.byteslice(start, i - start) if i > start
          out << "\r\n"
          i += 1 if b == 13 && i + 1 < n && body.getbyte(i + 1) == 10
          start = i + 1
        end
        i += 1
      end
      out << body.byteslice(start, n - start) if n > start
      out << "\r\n" unless out.end_with?("\r\n")
      out
    end

    # "7bit" for ASCII lines of at most MAX_LINE_BYTES, "8bit" for UTF-8
    # ones when the server advertises 8BITMIME, else "base64".
    def self.body_encoding(text, eight_bit_ok)
      n = text.bytesize
      ascii = true
      line = 0
      i = 0
      while i < n
        b = text.getbyte(i)
        if b == 10
          line = 0
        elsif b != 13
          line += 1
          return "base64" if line > MAX_LINE_BYTES

          ascii = false if b >= 128
        end
        i += 1
      end
      return "7bit" if ascii
      return "8bit" if eight_bit_ok

      "base64"
    end

    # "Sun, 25 Oct 2026 09:05:00 +0000" (RFC 5322 3.3), in UTC.
    def self.date_header(time)
      time.getutc.strftime("%a, %d %b %Y %H:%M:%S +0000")
    end

    # The whole message: headers, a blank line and the body, every line
    # ending CRLF (not yet dot-stuffed). `text` is normalize_body's.
    # @return [String]
    def self.build_message(sender, recipients, subject, text, date, encoding, headers = "")
      to_header = Mailer.to_header(recipients)
      subject_header = Mailer.subject_header(subject)
      body = encoding == "base64" ? Mailer.base64_lines(text) : text
      out = String.new
      out << "Date: " << date << "\r\n"
      out << "From: " << Mailer.header_mailbox(sender) << "\r\n"
      out << to_header
      out << headers
      out << subject_header
      out << "MIME-Version: 1.0\r\n"
      out << "Content-Type: text/plain; charset=UTF-8\r\n"
      out << "Content-Transfer-Encoding: " << encoding << "\r\n"
      out << "\r\n"
      out << body
      out
    end

    # What goes after DATA (before dot-stuffing): the plain message, or the
    # multipart one `built` with the Date header in front (`date`, "" for
    # now).
    def self.message_for(sender, recipients, title, text, built, encoding, headers = "",
                         date = "")
      date = Mailer.date_header(Clock.now) if date.empty?
      return Mailer.build_message(sender, recipients, title, text, date, encoding, headers) if built.empty?

      out = String.new
      out << "Date: " << date << "\r\n"
      out << built
      out
    end

    # "To: a@x, b@y\r\n", folded before an address that would take the
    # line past 78 characters.
    def self.to_header(recipients)
      Mailer.address_header("To", recipients)
    end

    # "Subject: text\r\n": the text as it is when it is printable ASCII
    # without "=?", else RFC 2047 B-encoded words of at most
    # ENCODED_WORD_BYTES bytes each, split between UTF-8 characters, one per
    # folded line.
    def self.subject_header(subject)
      out = String.new
      out << "Subject: "
      if Mailer.plain_subject?(subject)
        out << subject
        out << "\r\n"
        return out
      end
      out << Mailer.encoded_words(subject).join("\r\n ")
      out << "\r\n"
      out
    end

    # Printable ASCII (and tab), no "=?", short enough for one line.
    def self.plain_subject?(text)
      n = text.bytesize
      return false if n > 900
      return false unless text.index("=?").nil?

      i = 0
      while i < n
        b = text.getbyte(i)
        return false if (b < 32 && b != 9) || b >= 127

        i += 1
      end
      true
    end

    # The body in base64, 76 characters a line (RFC 2045 6.8).
    def self.base64_lines(text)
      encoded = Base64.strict_encode64(text.to_s)
      out = String.new
      n = encoded.bytesize
      i = 0
      while i < n
        size = n - i
        size = 76 if size > 76
        out << encoded.byteslice(i, size)
        out << "\r\n"
        i += size
      end
      out
    end

    # `text` with every byte that is not printable ASCII as "?", cut to
    # `max` bytes.
    def self.printable(text, max)
      n = text.bytesize
      n = max if n > max
      out = String.new
      i = 0
      while i < n
        b = text.getbyte(i)
        if b >= 32 && b < 127
          out << text.byteslice(i, 1)
        else
          out << "?"
        end
        i += 1
      end
      out
    end
  end
end

require "cybertrain/mailer/attachment"
require "cybertrain/mailer/addresses"
require "cybertrain/mailer/headers"
require "cybertrain/mailer/message"
require "cybertrain/mailer/mail_message"
require "cybertrain/mailer/readers"
require "cybertrain/mailer/log_delivery"
require "cybertrain/mailer/previews"

module Cybertrain
  class Mailer
    # {.deliveries}: seeded with its element type (spikes/NOTES.md rule 9),
    # once MailMessage is defined.
    @deliveries = Array.new(0) { MailMessage.new(to: "", subject: "", body: "") }
    @perform_deliveries = true
    DELIVERIES_LOCK = Mutex.new

    # The header side of a delivery: the sender and To items as given
    # (display names kept), the Cc / Reply-To and own header lines (D156,
    # D292), and its own Date, "" for none.
    class MailHead
      attr_reader :head_from, :head_to, :head_extra, :head_date

      def initialize(head_from, head_to, head_extra, head_date = "")
        @head_date = head_date
        @head_from = head_from
        @head_to = head_to
        @head_extra = head_extra
      end
    end
  end
end
