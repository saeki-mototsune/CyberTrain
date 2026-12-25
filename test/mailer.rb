# Cybertrain::Mailer against scripted SMTP servers on 127.0.0.1: a thread
# that accepts one connection and plays a fixed dialogue (send a reply, read
# a command, read the DATA payload), recording what the client sent. Nothing
# here may hang: every wait the mailer makes is bounded by its timeout, and
# every wait the scripted servers make by wait_readable(5). Ports and
# timings are never printed.
#
# The TLS layer is in the program (cybertrain/net/tls requires Spinel's
# openssl package), so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23). HTML mail (multipart/alternative) is
# delivered to Cybertrain::Test::SmtpReceiver and parsed back with
# ReceivedMessage#message_parts; test/mailer_job.rb has deliver_later.
# STARTTLS and implicit TLS run against a TLS server in this program, with a
# test CA and certificate (below), and are also tested up to the handshake
# against servers that answer it in plain text.
#
# The test CA is test/support/tls_test_ca.rb's. The client trusts it through
# SSL_CERT_FILE, as it would the operating system's store; the file and the
# variable come before openssl loads, since CRuby's default store reads them
# then.
require_relative "support/tls_test_ca"
ENV["SSL_CERT_FILE"] = TlsTestCa.write_ca_file("mailer")
require "socket"
require "cybertrain/mailer"
require "cybertrain/net/tls"
require "cybertrain/test"
require "cybertrain/test/smtp_receiver"

# A server that plays `steps` on one connection:
#   "> text"  sends text and CRLF (text may hold more CRLF-separated lines)
#   "<"       reads one command line and records it
#   "<data"   reads the DATA payload up to and including CRLF.CRLF
#   "<any"    waits for any bytes (a TLS ClientHello) and drops them
#   "close"   closes the connection
class SmtpScript
  attr_reader :script_port, :commands

  def initialize(steps)
    @listener = TCPServer.new("127.0.0.1", 0)
    @script_port = @listener.addr[1]
    @steps = steps
    @commands = Array.new(0) { "" }
    @data = String.new
    @inbuf = String.new
  end

  def data
    @data
  end

  def start
    listener = @listener
    @thread = Thread.new { serve_one(listener) }
    self
  end

  def serve_one(listener)
    sock = listener.accept
    i = 0
    while i < @steps.size
      step = @steps[i]
      if step.start_with?("> ")
        line = String.new
        line << step.byteslice(2, step.bytesize - 2) << "\r\n"
        sock.write(line)
      elsif step == "<"
        got = take_until(sock, "\r\n")
        break if got == "\u0000"

        @commands << got
      elsif step == "<data"
        payload = take_until(sock, "\r\n.\r\n")
        break if payload == "\u0000"

        @data << payload << "\r\n.\r\n"
      elsif step == "<any"
        break if sock.wait_readable(5).nil?

        sock.readpartial(16_384)
      elsif step == "pause"
        sleep 0.25
      elsif step == "close"
        break
      end
      i += 1
    end
    sock.close
    listener.close
    nil
  rescue EOFError, IOError, SystemCallError
    nil
  end

  # The bytes before the next `marker` (consumed with it), or "\0" when the
  # client went quiet or away.
  def take_until(sock, marker)
    while @inbuf.byteindex(marker).nil?
      return "\u0000" if sock.wait_readable(5).nil?

      @inbuf << sock.readpartial(16_384)
    end
    at = @inbuf.byteindex(marker)
    head = @inbuf.byteslice(0, at)
    rest_from = at + marker.bytesize
    rest = @inbuf.byteslice(rest_from, @inbuf.bytesize - rest_from)
    @inbuf = String.new
    @inbuf << rest
    head
  end

  def finish
    @thread.join(5)
    nil
  end
end

# What a delivery ended with: "ok" or the error's kind, and the message (the
# server's reply for "ok"). The rescue ladder lives in a method that
# receives the block as a Proc (spikes/NOTES.md rule 32) and tells the
# classes apart by clause (rule 47).
class MailerOutcome
  attr_reader :kind, :text, :refused_step, :refused_reply, :refused_recipient

  def initialize(kind, text)
    @kind = kind
    @text = text
    @refused_step = ""
    @refused_reply = ""
    @refused_recipient = ""
  end

  # A RejectedError's readers beside its message.
  def refused_with(step, reply, recipient)
    @refused_step = step
    @refused_reply = reply
    @refused_recipient = recipient
    self
  end
end

def outcome(&action)
  begin
    reply = action.call
    return MailerOutcome.new("ok", reply)
  rescue Cybertrain::Mailer::RejectedError => e
    refused = MailerOutcome.new("rejected #{e.smtp_code}", e.message)
    return refused.refused_with(e.smtp_step, e.smtp_reply, e.smtp_recipient)
  rescue Cybertrain::Mailer::TimeoutError => e
    return MailerOutcome.new("timeout", e.message)
  rescue Cybertrain::Mailer::ConnectError => e
    return MailerOutcome.new("connect", e.message)
  rescue Cybertrain::Mailer::TLSError => e
    return MailerOutcome.new("tls", e.message)
  rescue Cybertrain::Mailer::InsecureError => e
    return MailerOutcome.new("insecure", e.message)
  rescue Cybertrain::Mailer::ProtocolError => e
    return MailerOutcome.new("protocol", e.message)
  rescue ArgumentError => e
    return MailerOutcome.new("argument", e.message)
  end
  MailerOutcome.new("none", "")
end

def plain_mailer(port, user = "", password = "", host = "127.0.0.1")
  Cybertrain::Mailer.new(host: host, port: port, user: user, password: password, tls: "none",
                         from: "app@example.com", timeout: 2, deadline: 5)
end

# A port nothing listens on: a mailer that gets as far as connecting to it
# is refused, so an error of another kind shows nothing was dialled.
def closed_port
  gone = TCPServer.new("127.0.0.1", 0)
  port = gone.addr[1]
  gone.close
  port
end

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# The steps of a successful dialogue: greeting, EHLO (with `caps`), MAIL,
# one RCPT per recipient, DATA, the payload, QUIT.
def delivery_steps(caps, recipients)
  steps = Array.new(0) { "" }
  steps << "> 220 mail.test ESMTP ready"
  steps << "<"
  ehlo = String.new
  ehlo << "250-mail.test greets you"
  j = 0
  while j < caps.size
    ehlo << "\r\n250-" << caps[j]
    j += 1
  end
  ehlo << "\r\n250 HELP"
  steps << "> #{ehlo}"
  steps << "<"
  steps << "> 250 2.1.0 Ok"
  i = 0
  while i < recipients
    steps << "<"
    steps << "> 250 2.1.5 Ok"
    i += 1
  end
  steps << "<"
  steps << "> 354 End data with <CR><LF>.<CR><LF>"
  steps << "<data"
  steps << "> 250 2.0.0 Ok: queued as ABC123"
  steps << "<"
  steps << "> 221 2.0.0 Bye"
  steps
end

# The payload without its first line (the Date header, which is the clock's).
def after_date(payload)
  first = payload.byteindex("\r\n")
  payload.byteslice(first + 2, payload.bytesize - first - 2)
end

# ---- successful deliveries --------------------------------------------------

test "a delivery over tls none to loopback: the commands and the message bytes" do
  srv = SmtpScript.new(delivery_steps(["SIZE 1000000"], 1)).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "Hello", body: "Hi Bob,\n.hidden\r..two\r\nend") }
  srv.finish
  assert_equal "ok", got.kind
  assert_equal "250 2.0.0 Ok: queued as ABC123", got.text
  assert_equal ["EHLO localhost", "MAIL FROM:<app@example.com>", "RCPT TO:<bob@example.org>", "DATA", "QUIT"], srv.commands
  assert srv.data.start_with?("Date: ")
  expected = "From: app@example.com\r\nTo: bob@example.org\r\nSubject: Hello\r\nMIME-Version: 1.0\r\n" \
             "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: 7bit\r\n\r\n" \
             "Hi Bob,\r\n..hidden\r\n...two\r\nend\r\n.\r\n"
  assert_equal expected, after_date(srv.data)
end

test "several recipients get one RCPT each and share the To header" do
  srv = SmtpScript.new(delivery_steps(["8BITMIME"], 3)).start
  got = outcome do
    plain_mailer(srv.script_port).deliver(to: "a@example.org, b@example.org,,c@example.org", subject: "All",
                                          body: "x", from: "boss@example.com")
  end
  srv.finish
  assert_equal "ok", got.kind
  assert_equal ["EHLO localhost", "MAIL FROM:<boss@example.com>", "RCPT TO:<a@example.org>",
                "RCPT TO:<b@example.org>", "RCPT TO:<c@example.org>", "DATA", "QUIT"], srv.commands
  assert_includes srv.data, "\r\nFrom: boss@example.com\r\nTo: a@example.org, b@example.org, c@example.org\r\n"
end

test "a UTF-8 body is 8bit with BODY=8BITMIME when the server offers it" do
  srv = SmtpScript.new(delivery_steps(["8BITMIME"], 1)).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "café", body: "café\n") }
  srv.finish
  assert_equal "ok", got.kind
  assert_equal "MAIL FROM:<app@example.com> BODY=8BITMIME", srv.commands[1]
  assert_includes srv.data, "Content-Transfer-Encoding: 8bit\r\n"
  assert_includes srv.data, "Subject: =?UTF-8?B?Y2Fmw6k=?=\r\n"
  assert_equal "café\r\n.\r\n".bytes, srv.data.byteslice(srv.data.bytesize - 10, 10).bytes
end

test "without 8BITMIME a UTF-8 body goes as base64" do
  srv = SmtpScript.new(delivery_steps(["SIZE 10"], 1)).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "x", body: "café\n") }
  srv.finish
  assert_equal "ok", got.kind
  assert_equal "MAIL FROM:<app@example.com>", srv.commands[1]
  assert_includes srv.data, "Content-Transfer-Encoding: base64\r\n\r\nY2Fmw6kNCg==\r\n.\r\n"
end

test "AUTH PLAIN over tls none is allowed to loopback" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250-mail.test\r\n250 AUTH LOGIN PLAIN", "<", "> 235 2.7.0 Authentication successful",
                        "<", "> 250 Ok", "<", "> 250 Ok", "<", "> 354 go", "<data", "> 250 queued", "<", "> 221 Bye"]).start
  got = outcome { plain_mailer(srv.script_port, "alice", "s3cr3t").deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "ok", got.kind
  assert_equal "AUTH PLAIN AGFsaWNlAHMzY3IzdA==", srv.commands[1]
  assert_equal "MAIL FROM:<app@example.com>", srv.commands[2]
end

test "Mailer.deliver takes its settings from Config" do
  srv = SmtpScript.new(delivery_steps(["SIZE 10"], 1)).start
  c = Cybertrain.config
  c.smtp_host = "localhost"
  c.smtp_port = srv.script_port
  c.smtp_tls = "none"
  c.smtp_from = "config@example.com"
  got = outcome { Cybertrain::Mailer.deliver(to: "bob@example.org", subject: "From config", body: "b") }
  srv.finish
  c.smtp_host = ""
  c.smtp_port = 0
  c.smtp_tls = "starttls"
  c.smtp_from = ""
  assert_equal "ok", got.kind
  assert_equal "MAIL FROM:<config@example.com>", srv.commands[1]
end

# ---- what the server refuses ------------------------------------------------

test "a 550 to RCPT is a RejectedError: the address and the reply only in its readers" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250 mail.test", "<", "> 250 Ok", "<", "> 550 5.1.1 <nobody@example.org>: no such user"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "nobody@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "rejected 550", got.kind
  assert_equal "127.0.0.1:#{srv.script_port}: RCPT TO rejected with 550", got.text
  assert_equal "RCPT TO", got.refused_step
  assert_equal "550 5.1.1 <nobody@example.org>: no such user", got.refused_reply
  assert_equal "nobody@example.org", got.refused_recipient
end

test "smtp_recipient is the address refused, not the ones accepted before it" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250 mail.test", "<", "> 250 Ok", "<", "> 250 Ok", "<", "> 550 unknown"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "ann@example.org, bob@example.org, cy@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "rejected 550", got.kind
  assert_equal "bob@example.org", got.refused_recipient
end

test "a refused MAIL FROM names that step; the sender the server quotes is in smtp_reply only" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250 mail.test", "<", "> 550 5.7.1 <app@example.com>: not yours"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "127.0.0.1:#{srv.script_port}: MAIL FROM rejected with 550", got.text
  assert_equal "MAIL FROM", got.refused_step
  assert_equal "550 5.7.1 <app@example.com>: not yours", got.refused_reply
  assert_equal "", got.refused_recipient
end

test "a connection closed during RCPT TO: no address in the message" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250 mail.test", "<", "> 250 Ok", "<", "close"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "protocol", got.kind
  assert_equal "127.0.0.1:#{srv.script_port}: the connection closed during RCPT TO", got.text
end

# The message of a RCPT TO whose delivery's deadline has already passed. A
# whole delivery nearly always ends inside a read ("... passed while
# reading"), so this drives the client: the check before the command names
# the step. The socket is never written to.
def late_recipient(address)
  sock = Socket.new(Socket::AF_INET, Socket::SOCK_STREAM, 0)
  client = Cybertrain::Mailer::SmtpClient.new("127.0.0.1", 25, tls: false, starttls: false)
  client.mail_setup(sock, Cybertrain::Net::Timer.new("mail.test:25", 5.0, 0.2), "mail.test:25")
  client.start_recipient(address)
  sleep 0.3
  begin
    client.rcptto(address)
  rescue Cybertrain::Net::TimeoutError => e
    return e.message
  ensure
    sock.close
  end
  "no timeout"
end

test "a deadline passed before RCPT TO: no address in the message" do
  assert_equal "mail.test:25: the 0.2s deadline passed while RCPT TO", late_recipient("bob@example.org")
end

test "a refused DATA, or a refused message, names that step" do
  head = ["> 220 ready", "<", "> 250 mail.test", "<", "> 250 Ok", "<", "> 250 Ok", "<"]
  srv = SmtpScript.new(head + ["> 554 5.7.1 no thanks"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "rejected 554", got.kind
  assert_equal "127.0.0.1:#{srv.script_port}: DATA rejected with 554", got.text
  assert_equal "DATA", got.refused_step
  assert_equal "554 5.7.1 no thanks", got.refused_reply
  assert_equal "", got.refused_recipient
  srv2 = SmtpScript.new(head + ["> 354 go ahead", "<data", "> 552 5.3.4 too big"]).start
  big = outcome { plain_mailer(srv2.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv2.finish
  assert_equal "rejected 552", big.kind
  assert_equal "127.0.0.1:#{srv2.script_port}: the message rejected with 552", big.text
  assert_equal "the message", big.refused_step
  assert_equal "552 5.3.4 too big", big.refused_reply
  assert_equal "", big.refused_recipient
end

test "a 2xx other than the one a command needs is a RejectedError" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250 mail.test", "<", "> 250 Ok", "<", "> 252 2.1.5 cannot verify"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "rejected 252", got.kind
  assert_equal "127.0.0.1:#{srv.script_port}: RCPT TO rejected with 252", got.text
  assert_equal "252 2.1.5 cannot verify", got.refused_reply
  assert_equal "bob@example.org", got.refused_recipient
end

test "a reply of too many lines, or a line too long, is a ProtocolError" do
  lines = String.new
  i = 0
  while i < 120
    lines << "220-line #{i}\r\n"
    i += 1
  end
  lines << "220 ready"
  srv = SmtpScript.new(["> #{lines}"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "protocol", got.kind
  assert_includes got.text, "more than 100 lines"
  srv2 = SmtpScript.new(["> 220 #{"x" * 5000}", "<", "close"]).start
  long = outcome { plain_mailer(srv2.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv2.finish
  assert_equal "protocol", long.kind
end

test "a 4xx greeting is a RejectedError" do
  srv = SmtpScript.new(["> 421-mail.test busy\r\n421 try again later"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "rejected 421", got.kind
  assert_equal "127.0.0.1:#{srv.script_port}: the greeting rejected with 421", got.text
  assert_equal "the greeting", got.refused_step
  assert_equal "421 mail.test busy / try again later", got.refused_reply
end

test "a failed AUTH names the code, never the password" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250-mail.test\r\n250 AUTH PLAIN", "<", "> 535 5.7.8 Authentication credentials invalid"]).start
  got = outcome { plain_mailer(srv.script_port, "alice", "s3cr3t").deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "rejected 535", got.kind
  assert_equal "127.0.0.1:#{srv.script_port}: AUTH rejected with 535", got.text
  assert_equal "AUTH", got.refused_step
  assert_equal "535 5.7.8 Authentication credentials invalid", got.refused_reply
  assert_nil got.text.index("s3cr3t")
  assert_nil got.text.index("AGFsaWNl")
end

test "a server that does not offer AUTH PLAIN is a ProtocolError" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250-mail.test\r\n250 AUTH CRAM-MD5"]).start
  got = outcome { plain_mailer(srv.script_port, "alice", "s3cr3t").deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "protocol", got.kind
  assert_includes got.text, "does not offer AUTH PLAIN"
end

test "replies that are not SMTP, or stop half way, are ProtocolErrors" do
  srv = SmtpScript.new(["> HTTP/1.1 400 Bad Request"]).start
  got = outcome { plain_mailer(srv.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "protocol", got.kind
  assert_includes got.text, "not SMTP"
  srv2 = SmtpScript.new(["> 220 ready", "<", "close"]).start
  cut = outcome { plain_mailer(srv2.script_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv2.finish
  assert_equal "protocol", cut.kind
end

# ---- credentials and TLS ----------------------------------------------------

test "AUTH over tls none to a host that is not loopback is refused before connecting" do
  started = now
  got = outcome { plain_mailer(25, "alice", "s3cr3t", "192.0.2.1").deliver(to: "bob@example.org", subject: "s", body: "b") }
  assert_equal "insecure", got.kind
  assert_includes got.text, "refusing to send credentials in plain text to 192.0.2.1"
  assert_nil got.text.index("s3cr3t")
  assert now - started < 1.0
end

test "starttls to a server that does not offer it is a TLSError" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250-mail.test\r\n250 8BITMIME"]).start
  mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: srv.script_port, from: "app@example.com", timeout: 2, deadline: 5)
  got = outcome { mailer.deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "tls", got.kind
  assert_includes got.text, "does not offer STARTTLS"
  assert_equal ["EHLO localhost"], srv.commands
end

test "bytes sent after the 220 to STARTTLS are never read as replies" do
  # "<any" keeps the socket open until the ClientHello arrives: closing right
  # after the write raced the handshake, which then failed with a reset
  # ("connect") instead of reading the plain bytes ("tls"), seen under CRuby.
  srv = SmtpScript.new(["> 220 ready", "<", "> 250-mail.test\r\n250 STARTTLS", "<", "> 220 go ahead\r\n250 injected", "<any"]).start
  mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: srv.script_port, from: "app@example.com", timeout: 2, deadline: 5)
  got = outcome { mailer.deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  # Net::SMTP reads only through TLS after STARTTLS: the plain-text bytes
  # go to the handshake, which fails, and no command follows.
  assert_equal "tls", got.kind
  assert_equal ["EHLO localhost", "STARTTLS"], srv.commands
end

test "STARTTLS then a server that answers the handshake in plain text" do
  srv = SmtpScript.new(["> 220 ready", "<", "> 250-mail.test\r\n250 STARTTLS", "<", "> 220 go ahead", "<any", "> 500 what"]).start
  mailer = Cybertrain::Mailer.new(host: "localhost", port: srv.script_port, user: "alice", password: "s3cr3t",
                                  from: "app@example.com", timeout: 2, deadline: 5)
  got = outcome { mailer.deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "tls", got.kind
  assert_includes got.text, "TLS handshake failed"
  assert_equal ["EHLO localhost", "STARTTLS"], srv.commands
end

test "implicit tls to a plain server fails the handshake" do
  srv = SmtpScript.new(["> 220 plain text"]).start
  mailer = Cybertrain::Mailer.new(host: "localhost", port: srv.script_port, tls: "tls", from: "app@example.com", timeout: 2, deadline: 5)
  got = outcome { mailer.deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "tls", got.kind
  assert_includes got.text, "TLS handshake failed"
end

# ---- over TLS, against a server with a test certificate ---------------------

TLS_CONTEXT = OpenSSL::SSL::SSLContext.new
TLS_CONTEXT.add_certificate(OpenSSL::X509::Certificate.new(TlsTestCa::LOCALHOST_CERT_PEM),
                            OpenSSL::PKey.read(TlsTestCa::LOCALHOST_KEY_PEM))

# One SMTP connection over TLS: STARTTLS (offered in plain text, AUTH PLAIN
# offered only over TLS) or implicit TLS. Each command is recorded with the
# layer it came over. The plain socket and the TLS one are separate
# variables, written through say/hear, so no call is on a union of the two.
class TlsSmtpServer
  attr_reader :tls_port, :tls_commands, :tls_ended

  def initialize(implicit)
    @listener = TCPServer.new("127.0.0.1", 0)
    @tls_port = @listener.addr[1]
    @implicit = implicit
    @tls_commands = Array.new(0) { "" }
    @tls_ended = "closed"
  end

  def start
    listener = @listener
    @thread = Thread.new { serve_tls(listener) }
    self
  end

  def say(c, ssl, text)
    if ssl
      ssl.write(text)
    else
      c.write(text)
    end
  end

  def hear(c, ssl)
    ssl ? ssl.gets : c.gets
  end

  def serve_tls(listener)
    c = listener.accept
    ssl = nil
    begin
      if @implicit
        ssl = OpenSSL::SSL::SSLSocket.new(c, TLS_CONTEXT)
        ssl.accept
      end
      say(c, ssl, "220 mail.test ready\r\n")
      while (line = hear(c, ssl))
        @tls_commands << "#{ssl ? "tls" : "plain"} #{line.chomp}"
        if line.start_with?("EHLO")
          say(c, ssl, ssl ? "250-mail.test\r\n250-8BITMIME\r\n250 AUTH PLAIN\r\n" : "250-mail.test\r\n250 STARTTLS\r\n")
        elsif line.start_with?("STARTTLS")
          say(c, ssl, "220 2.0.0 go ahead\r\n")
          ssl = OpenSSL::SSL::SSLSocket.new(c, TLS_CONTEXT)
          ssl.accept
        elsif line.start_with?("AUTH PLAIN")
          say(c, ssl, "235 2.7.0 ok\r\n")
        elsif line.start_with?("MAIL") || line.start_with?("RCPT")
          say(c, ssl, "250 2.1.0 ok\r\n")
        elsif line.start_with?("DATA")
          say(c, ssl, "354 go on\r\n")
          while (body = hear(c, ssl))
            break if body == ".\r\n"
          end
          say(c, ssl, "250 2.0.0 queued over tls\r\n")
        elsif line.start_with?("QUIT")
          say(c, ssl, "221 2.0.0 bye\r\n")
          @tls_ended = "quit"
          break
        end
      end
    rescue OpenSSL::SSL::SSLError, EOFError, IOError, SystemCallError
      @tls_ended = "handshake failed"
    ensure
      ssl.close if ssl
      c.close unless ssl
      listener.close
    end
    nil
  end

  def finish
    @thread.join(10)
    nil
  end
end


def tls_mailer(port, tls, user = "")
  Cybertrain::Mailer.new(host: "localhost", port: port, tls: tls, user: user, password: user.empty? ? "" : "s3cr3t",
                         from: "app@example.com", timeout: 5, deadline: 15)
end

test "starttls to a trusted server: EHLO again, AUTH PLAIN and the message over TLS" do
  srv = TlsSmtpServer.new(false).start
  got = outcome { tls_mailer(srv.tls_port, "starttls", "alice").deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "ok", got.kind
  assert_equal "250 2.0.0 queued over tls", got.text
  assert_equal ["plain EHLO localhost", "plain STARTTLS", "tls EHLO localhost", "tls AUTH PLAIN AGFsaWNlAHMzY3IzdA==",
                "tls MAIL FROM:<app@example.com>", "tls RCPT TO:<bob@example.org>", "tls DATA", "tls QUIT"], srv.tls_commands
  assert_equal "quit", srv.tls_ended
end

test "implicit tls to a trusted server" do
  srv = TlsSmtpServer.new(true).start
  got = outcome { tls_mailer(srv.tls_port, "tls").deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "ok", got.kind
  assert_equal ["tls EHLO localhost", "tls MAIL FROM:<app@example.com>", "tls RCPT TO:<bob@example.org>", "tls DATA", "tls QUIT"],
               srv.tls_commands
end

test "a certificate for another name is a TLSError, and nothing is sent over it" do
  srv = TlsSmtpServer.new(false).start
  mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: srv.tls_port, user: "alice", password: "s3cr3t",
                                  from: "app@example.com", timeout: 5, deadline: 15)
  got = outcome { mailer.deliver(to: "bob@example.org", subject: "s", body: "b") }
  srv.finish
  assert_equal "tls", got.kind
  assert_includes got.text, "TLS handshake failed"
  assert_nil got.text.index("s3cr3t")
  assert_equal ["plain EHLO localhost", "plain STARTTLS"], srv.tls_commands
end

# ---- bounded waits ----------------------------------------------------------

test "a server that never greets is a timeout" do
  silent = TCPServer.new("127.0.0.1", 0) # never accept()ed: the kernel completes the handshake
  port = silent.addr[1]
  started = now
  mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com", timeout: 0.3, deadline: 5)
  got = outcome { mailer.deliver(to: "bob@example.org", subject: "s", body: "b") }
  assert_equal "timeout", got.kind
  assert_includes got.text, "127.0.0.1:#{port}: reading timed out after 0.3s"
  assert now - started < 3.0
  silent.close
end

test "a reply trickled line by line stops at the deadline" do
  steps = ["> 220 ready", "<"]
  i = 0
  while i < 10
    steps << "> 250-mail.test line #{i}"
    steps << "pause"
    i += 1
  end
  steps << "> 250 HELP"
  srv = SmtpScript.new(steps).start
  started = now
  mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: srv.script_port, tls: "none", from: "app@example.com",
                                  timeout: 0.5, deadline: 1)
  got = outcome { mailer.deliver(to: "bob@example.org", subject: "s", body: "b") }
  took = now - started
  srv.finish
  assert_equal "timeout", got.kind
  assert_includes got.text, "deadline passed"
  assert took < 1.8
end

test "a closed port is a ConnectError" do
  got = outcome { plain_mailer(closed_port).deliver(to: "bob@example.org", subject: "s", body: "b") }
  assert_equal "connect", got.kind
  assert_includes got.text, "connection refused"
end

# ---- what the mailer refuses to send ----------------------------------------

test "header injection and malformed addresses are refused before connecting" do
  m = plain_mailer(closed_port)
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "Hi\r\nBcc: evil@example.net", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "Hi\nBcc: evil@example.net", body: "b") }.kind
  injected = outcome { m.deliver(to: "bob@example.org\r\nRCPT TO:<evil@example.net>", subject: "s", body: "b") }
  assert_equal "argument", injected.kind
  assert_nil injected.text.index("evil")
  # A display name is taken (D156); an unclosed one, or one with a line break, is not.
  assert_equal "connect", outcome { m.deliver(to: "Bob <bob@example.org>", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "Bob <bob@example.org", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "Bob\r\nBcc: x <bob@example.org>", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "s", body: "b", from: "a@example.com>") }.kind
  assert_equal "argument", outcome { m.deliver(to: "", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: " , ", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "bob", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "@example.org", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "a@b@example.org", subject: "s", body: "b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "s", body: "a\u0000b") }.kind
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "s", body: "caf\xC3") }.kind
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "s" * 999, body: "b") }.kind
  long = "#{"x" * 250}@example.org"
  assert_equal "argument", outcome { m.deliver(to: long, subject: "s", body: "b") }.kind
  no_from = Cybertrain::Mailer.new(host: "127.0.0.1", port: closed_port, tls: "none", from: "", timeout: 2, deadline: 5)
  assert_includes outcome { no_from.deliver(to: "bob@example.org", subject: "s", body: "b") }.text, "from address is empty"
end

test "settings Mailer.new refuses, and the ports the modes default to" do
  # :smtp given: in development a missing host alone means :log (test/mail_log.rb).
  assert_equal "argument", outcome { Cybertrain::Mailer.new(host: "", tls: "none", delivery_method: :smtp).mail_host }.kind
  assert_equal "argument", outcome { Cybertrain::Mailer.new(host: "mail.example.com", tls: "ssl").mail_host }.kind
  assert_equal "argument", outcome { Cybertrain::Mailer.new(host: "mail example.com").mail_host }.kind
  assert_equal "argument", outcome { Cybertrain::Mailer.new(host: "mail.example.com", port: 70_000).mail_host }.kind
  assert_equal "argument", outcome { Cybertrain::Mailer.new(host: "mail.example.com", timeout: 0).mail_host }.kind
  assert_equal 587, Cybertrain::Mailer.new(host: "mail.example.com").mail_port
  assert_equal 465, Cybertrain::Mailer.new(host: "mail.example.com", tls: "TLS").mail_port
  assert_equal 25, Cybertrain::Mailer.new(host: "mail.example.com", tls: "none").mail_port
  assert_equal 2525, Cybertrain::Mailer.new(host: "Mail.Example.com", port: 2525).mail_port
  assert_equal "mail.example.com", Cybertrain::Mailer.new(host: "Mail.Example.com").mail_host
end

# ---- the message ------------------------------------------------------------

test "subjects: plain ASCII as it is, anything else as RFC 2047 encoded words" do
  assert_equal "Subject: Hello there\r\n", Cybertrain::Mailer.subject_header("Hello there")
  assert_equal "Subject: =?UTF-8?B?44GT44KT44Gr44Gh44Gv44CB5LiW55WM?=\r\n", Cybertrain::Mailer.subject_header("こんにちは、世界")
  # 46 bytes: the first word stops before the character the 45th byte is in.
  assert_equal "Subject: =?UTF-8?B?YeOBguOBguOBguOBguOBguOBguOBguOBguOBguOBguOBguOBguOBguOBgg==?=\r\n =?UTF-8?B?44GC?=\r\n",
               Cybertrain::Mailer.subject_header("a" + ("あ" * 15))
  assert_equal "Subject: =?UTF-8?B?UHJpY2UgPT94?=\r\n", Cybertrain::Mailer.subject_header("Price =?x")
end

test "encoded words end for text that is not UTF-8" do
  # More continuation bytes than a word holds: there is no character to keep whole.
  assert_equal 2, Cybertrain::Mailer.subject_header("\x80" * 50).scan("=?UTF-8?B?").size
  assert_equal 2, Cybertrain::Mailer.header_name("\x80" * 50).scan("=?UTF-8?B?").size
end

test "the message: headers, line endings, encodings, folding" do
  text = Cybertrain::Mailer.normalize_body("café\n")
  assert_equal "café\r\n".bytes, text.bytes
  assert_equal "\r\n", Cybertrain::Mailer.normalize_body("")
  assert_equal "a\r\nb\r\nc\r\n\r\n", Cybertrain::Mailer.normalize_body("a\rb\nc\r\n\r\n")
  message = Cybertrain::Mailer.build_message("app@example.com", ["a@example.com"], "Hi", text,
                                             "Thu, 01 Jan 1970 00:00:00 +0000", "base64")
  assert_equal "Date: Thu, 01 Jan 1970 00:00:00 +0000\r\nFrom: app@example.com\r\nTo: a@example.com\r\nSubject: Hi\r\n" \
               "MIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" \
               "Y2Fmw6kNCg==\r\n", message
  assert_equal "7bit", Cybertrain::Mailer.body_encoding("plain\r\n", false)
  assert_equal "8bit", Cybertrain::Mailer.body_encoding(text, true)
  assert_equal "base64", Cybertrain::Mailer.body_encoding(text, false)
  assert_equal "7bit", Cybertrain::Mailer.body_encoding("#{"x" * 998}\r\n", true)
  assert_equal "base64", Cybertrain::Mailer.body_encoding("#{"x" * 999}\r\n", true)
  assert_equal "To: aaaaaaaaaaaaaaaaaaaa@example.com, bbbbbbbbbbbbbbbbbbbbbbbbbbb@example.com,\r\n c@example.com\r\n",
               Cybertrain::Mailer.to_header(["aaaaaaaaaaaaaaaaaaaa@example.com", "bbbbbbbbbbbbbbbbbbbbbbbbbbb@example.com", "c@example.com"])
  assert_equal "Thu, 01 Jan 1970 00:00:00 +0000", Cybertrain::Mailer.date_header(Time.at(0))
end

test "Config reads the CYBERTRAIN_SMTP_* variables" do
  ENV["CYBERTRAIN_SMTP_HOST"] = "smtp.example.com"
  ENV["CYBERTRAIN_SMTP_PORT"] = "2525"
  ENV["CYBERTRAIN_SMTP_USER"] = "app"
  ENV["CYBERTRAIN_SMTP_PASSWORD"] = "pw"
  ENV["CYBERTRAIN_SMTP_FROM"] = "noreply@example.com"
  ENV["CYBERTRAIN_SMTP_TLS"] = "TLS"
  c = Cybertrain::Config.new
  ENV["CYBERTRAIN_SMTP_PORT"] = "99999"
  bad_port = Cybertrain::Config.new
  ENV["CYBERTRAIN_SMTP_HOST"] = ""
  ENV["CYBERTRAIN_SMTP_PORT"] = ""
  ENV["CYBERTRAIN_SMTP_USER"] = ""
  ENV["CYBERTRAIN_SMTP_PASSWORD"] = ""
  ENV["CYBERTRAIN_SMTP_FROM"] = ""
  ENV["CYBERTRAIN_SMTP_TLS"] = ""
  defaults = Cybertrain::Config.new
  assert_equal "smtp.example.com", c.smtp_host
  assert_equal 2525, c.smtp_port
  assert_equal "app", c.smtp_user
  assert_equal "pw", c.smtp_password
  assert_equal "noreply@example.com", c.smtp_from
  assert_equal "tls", c.smtp_tls
  assert_equal 0, bad_port.smtp_port
  assert_equal "", defaults.smtp_host
  assert_equal 0, defaults.smtp_port
  assert_equal "", defaults.smtp_user
  assert_equal "", defaults.smtp_password
  assert_equal "starttls", defaults.smtp_tls
  assert_equal "", defaults.settings_summary
end

# ---- HTML mail: multipart/alternative ----------------------------------------

test "deliver with html: sends multipart/alternative whose parts decode to the text and the html" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  port = smtp.start
  got = outcome do
    plain_mailer(port).deliver(to: "bob@example.org, carol@example.org", subject: "Café au lait",
                               body: "Hello Bob,\nsee you.\n", html: "<p>Hello <b>Bob</b>,</p>\n<p>see you.</p>\n")
  end
  mail = smtp.received_message
  smtp.stop
  assert_equal "ok", got.kind
  # base64 parts are 7-bit: no BODY=8BITMIME though the receiver offers it.
  assert_equal "MAIL FROM:<app@example.com>", mail.transcript[1]
  assert mail.message_data.start_with?("Date: ")
  assert_equal "app@example.com", mail.message_header("From")
  assert_equal "bob@example.org, carol@example.org", mail.message_header("To")
  assert_equal "=?UTF-8?B?Q2Fmw6kgYXUgbGFpdA==?=", mail.message_header("Subject")
  assert_equal "1.0", mail.message_header("MIME-Version")
  ctype = mail.message_header("Content-Type")
  assert ctype.start_with?("multipart/alternative; boundary=\"=_cybertrain_")
  # 16 random bytes as 32 hex digits, quoted.
  assert_equal "multipart/alternative; boundary=\"=_cybertrain_".bytesize + 33, ctype.bytesize
  parts = mail.message_parts
  assert_equal "Café au lait", parts["subject"]
  assert_equal "Hello Bob,\r\nsee you.\r\n", parts["text"]
  assert_equal "<p>Hello <b>Bob</b>,</p>\r\n<p>see you.</p>\r\n", parts["html"]
  # No header line is longer than 78 characters (the Content-Type is folded).
  head = mail.message_data.byteslice(0, mail.message_data.byteindex("\r\n\r\n"))
  head_lines = head.split("\r\n")
  k = 0
  while k < head_lines.size
    assert head_lines[k].bytesize <= 78
    k += 1
  end
  body = mail.message_body
  assert body.index("Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n") <
         body.index("Content-Type: text/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n")
end

test "Message.build: text part first, then html, base64 in lines of 76, the closing boundary" do
  text = "#{"a" * 100}\n"
  message = Cybertrain::Mailer::Message.build("app@example.com", "bob@example.org", "Hi", text, "<p>x</p>", "=_b")
  b64 = Base64.strict_encode64("#{"a" * 100}\r\n")
  expected = "From: app@example.com\r\nTo: bob@example.org\r\nSubject: Hi\r\nMIME-Version: 1.0\r\n" \
             "Content-Type: multipart/alternative;\r\n boundary=\"=_b\"\r\n\r\n" \
             "--=_b\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" \
             "#{b64.byteslice(0, 76)}\r\n#{b64.byteslice(76, b64.bytesize - 76)}\r\n" \
             "--=_b\r\nContent-Type: text/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" \
             "#{Base64.strict_encode64("<p>x</p>\r\n")}\r\n" \
             "--=_b--\r\n"
  assert_equal expected, message
  parsed = Cybertrain::Mailer::Message.parse(message)
  assert_equal "Hi", parsed["subject"]
  assert_equal "#{"a" * 100}\r\n", parsed["text"]
  assert_equal "<p>x</p>\r\n", parsed["html"]
end

test "the boundary text inside both bodies: still two parts, each read back whole" do
  text = "--=_b\nbefore\n--=_b--\nafter --=_b\n"
  html = "<pre>\n--=_b\r\nContent-Type: text/html\r\n\r\n--=_b--\n</pre>"
  message = Cybertrain::Mailer::Message.build("app@example.com", "bob@example.org", "s", text, html, "=_b")
  # The delimiter lines: two part openers and the closer, nothing else.
  lines = message.split("\r\n")
  delimiters = 0
  i = 0
  while i < lines.size
    delimiters += 1 if lines[i].start_with?("--=_b")
    i += 1
  end
  assert_equal 3, delimiters
  parsed = Cybertrain::Mailer::Message.parse(message)
  assert_equal Cybertrain::Mailer.normalize_body(text), parsed["text"]
  assert_equal Cybertrain::Mailer.normalize_body(html), parsed["html"]
end

# "ok", or "argument: <message>" when Message.build refuses its input.
def build_kind(from, to, subject, html, boundary)
  Cybertrain::Mailer::Message.build(from, to, subject, "t", html, boundary)
  "ok"
rescue ArgumentError => e
  "argument: #{e.message}"
end

test "Message.build refuses header injection, a bad boundary and invalid bodies" do
  assert_equal "ok", build_kind("a@example.com", "b@example.org", "s", "<p>h</p>", "=_x")
  assert build_kind("a@example.com", "b@example.org", "s\r\nBcc: evil@example.net", "h", "=_x").start_with?("argument")
  assert build_kind("a@example.com\r\nBcc: evil@example.net", "b@example.org", "s", "h", "=_x").start_with?("argument")
  assert build_kind("a@example.com", "b@example.org\nBcc: evil@example.net", "s", "h", "=_x").start_with?("argument")
  assert build_kind("a@example.com", "b@example.org", "s", "h", "x\"\r\nBcc: evil@example.net").start_with?("argument")
  assert build_kind("a@example.com", "b@example.org", "s", "h", "").start_with?("argument")
  assert build_kind("a@example.com", "b@example.org", "s", "h", "x" * 71).start_with?("argument")
  assert build_kind("a@example.com", "b@example.org", "s", "caf\xC3", "=_x").start_with?("argument")
  assert build_kind("a@example.com", "b@example.org", "s", "a\u0000b", "=_x").start_with?("argument")
  m = plain_mailer(closed_port)
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "Hi\r\nBcc: e@example.net", body: "b", html: "<p>h</p>") }.kind
  assert_equal "argument", outcome { m.deliver(to: "bob@example.org", subject: "s", body: "b", html: "caf\xC3") }.kind
end

test "deliver without html: is the plain message of today" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  port = smtp.start
  got = outcome { plain_mailer(port).deliver(to: "bob@example.org", subject: "Hello", body: "Hi Bob,\nend", html: "") }
  mail = smtp.received_message
  smtp.stop
  assert_equal "ok", got.kind
  assert_equal "From: app@example.com\r\nTo: bob@example.org\r\nSubject: Hello\r\nMIME-Version: 1.0\r\n" \
               "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: 7bit\r\n\r\n" \
               "Hi Bob,\r\nend\r\n", after_date(mail.message_data)
  parts = mail.message_parts
  assert_equal "Hello", parts["subject"]
  assert_equal "Hi Bob,\r\nend\r\n", parts["text"]
  assert_equal "", parts["html"]
end

test "a UTF-8 body with a lone dot line survives base64" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  port = smtp.start
  text = "Café — 3 €\n.\n..\nこんにちは\n"
  html = "<p>Café</p>\n.\n<p>こんにちは</p>"
  got = outcome { plain_mailer(port).deliver(to: "bob@example.org", subject: "こんにちは", body: text, html: html) }
  mail = smtp.received_message
  smtp.stop
  assert_equal "ok", got.kind
  parts = mail.message_parts
  assert_equal "こんにちは", parts["subject"]
  assert_equal Cybertrain::Mailer.normalize_body(text).bytes, parts["text"].bytes
  assert_equal Cybertrain::Mailer.normalize_body(html).bytes, parts["html"].bytes
  assert Cybertrain::Mailer.utf8?(parts["text"])
  # Every body line is base64 or MIME structure, at most 76 characters.
  lines = mail.message_body.split("\r\n")
  i = 0
  while i < lines.size
    assert lines[i].bytesize <= 76
    i += 1
  end
end

Cybertrain::Test.run!
