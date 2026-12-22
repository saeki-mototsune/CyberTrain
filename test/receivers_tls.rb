# The receivers over TLS (cybertrain/test/tls.rb): HttpClient, the Mailer, a
# WebSocket subscription's client and raw sockets against `start(tls: ...)`,
# with the certificates verified as any other. Nothing here may hang: every
# wait is bounded. Ports, paths and timings are never printed.
#
# cybertrain-test: standalone -- the test that a receiver refuses TLS runs
# before cybertrain/test/tls installs it, and no other test should link it.
require "socket"
require "cybertrain/http_client"
require "cybertrain/net/tls"
require "cybertrain/mailer"
require "cybertrain/websocket/client"
require "cybertrain/test"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"
require "cybertrain/test/websocket_receiver"

# Before the require below: what a test without it gets.
def refusal_without_tls
  Cybertrain::Test::HttpReceiver.new.start(tls: "tls")
  "started"
rescue ArgumentError => e
  e.message
end
REFUSED_WITHOUT_TLS = refusal_without_tls

require "cybertrain/test/tls"

def tls_client(timeout = 5)
  Cybertrain::HttpClient.new(timeout: timeout, deadline: 10, allow_private: true)
end

def kept_tls_client
  Cybertrain::HttpClient.new(timeout: 7, deadline: 10, allow_private: true, keep_alive: true)
end

def tls_mailer(port, tls, host = "127.0.0.1", user = "")
  Cybertrain::Mailer.new(host: host, port: port, tls: tls, user: user, password: user.empty? ? "" : "s3cr3t",
                         from: "app@example.com", timeout: 5, deadline: 10)
end

def mono
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# "ok <status>" or the error's class. A method that takes the block as a Proc
# (spikes/NOTES.md rule 32).
def tls_http_kind(&action)
  begin
    res = action.call
    return "ok #{res.status}"
  rescue Cybertrain::HttpClient::TLSError
    return "tls"
  rescue Cybertrain::HttpClient::TimeoutError
    return "timeout"
  rescue Cybertrain::HttpClient::Error => e
    return "error #{e.class.name}"
  end
  "none"
end

def tls_mail_kind(&action)
  begin
    action.call
    return "ok"
  rescue Cybertrain::Mailer::TLSError
    return "tls"
  rescue Cybertrain::Mailer::RejectedError => e
    return "rejected #{e.smtp_code}"
  rescue Cybertrain::Mailer::Error => e
    return "error #{e.class.name}"
  end
  "none"
end

def tls_argument_error(&action)
  begin
    action.call
    return "none"
  rescue ArgumentError => e
    return e.message
  end
  "none"
end

# Whether the port refuses connections within 2 seconds.
def port_closed?(port)
  ends_at = mono + 2.0
  while mono < ends_at
    begin
      TCPSocket.new("127.0.0.1", port).close
    rescue SystemCallError
      return true
    end
    sleep(0.02)
  end
  false
end

# The program's open descriptors, -1 where /proc does not list them.
def open_descriptors
  return -1 unless File.directory?("/proc/self/fd")

  Dir.children("/proc/self/fd").size
end

# What the receiver answers to `lines`, sent on a plain socket together after
# the greeting, up to `wanted` or its close.
def plain_smtp(port, lines, wanted)
  sock = TCPSocket.new("127.0.0.1", port)
  answer = String.new
  sent = false
  until answer.include?(wanted)
    break if sock.wait_readable(5).nil?

    answer << sock.readpartial(4096)
    sock.write(lines) unless sent
    sent = true
  end
  sock.close
  answer
rescue EOFError, SystemCallError
  sock.close
  answer
end

# Sends one command (or a message) over a socket or a TLS one and answers its
# reply's code; the EHLO reply is read to its last line.
def say_plain(sock, text)
  sock.write(text + "\r\n") unless text.empty?
  line = sock.gets.to_s
  line = sock.gets.to_s while line.byteslice(3, 1) == "-"
  line.byteslice(0, 3).to_s
end

def say_secure(ssl, text)
  ssl.write(text + "\r\n")
  line = ssl.gets.to_s
  line = ssl.gets.to_s while line.byteslice(3, 1) == "-"
  line.byteslice(0, 3).to_s
end

# ---- what start takes ---------------------------------------------------------

test "without cybertrain/test/tls, start(tls:) says what to require" do
  assert_equal "a receiver over TLS needs require \"cybertrain/test/tls\"", REFUSED_WITHOUT_TLS
end

test "another tls:, certificate:, or starttls on an HTTP receiver is an ArgumentError" do
  hook = Cybertrain::Test::HttpReceiver.new
  assert_equal "tls must be \"none\", \"tls\" or \"starttls\"", tls_argument_error { hook.start(tls: "ssl") }
  assert_equal "certificate must be :trusted, :wrong_name or :untrusted",
               tls_argument_error { hook.start(tls: "tls", certificate: :expired) }
  assert_equal "tls \"starttls\" is for SmtpReceiver", tls_argument_error { hook.start(tls: "starttls") }
  assert_equal false, hook.serving?
end

# ---- https ----------------------------------------------------------------------

test "an https POST: verified by address and by name, recorded, answered" do
  hook = Cybertrain::Test::HttpReceiver.new(status: 202, body: "queued", max: 2)
  port = hook.start(tls: "tls")
  assert_equal "https://127.0.0.1:#{port}/hooks", hook.url("/hooks")
  res = tls_client.post(hook.url("/hooks"), "{\"a\":1}", content_type: "application/json")
  assert_equal 202, res.status
  assert_equal "queued", res.body
  assert_equal "ok 202", tls_http_kind { tls_client.get("https://localhost:#{port}/named") }
  got = hook.received_requests
  assert_equal ["/hooks", "/named"], got.map { |r| r.http_target }
  assert_equal "{\"a\":1}", got[0].http_body
end

test "large bodies cross whole both ways" do
  sent = "0123456789abcdef" * 40_000
  back = "fedcba9876543210" * 60_000
  hook = Cybertrain::Test::HttpReceiver.new(body: back)
  hook.start(tls: "tls")
  res = tls_client.post(hook.url, sent, content_type: "text/plain")
  assert_equal back.bytesize, res.body.bytesize
  assert res.body == back
  req = hook.received_request
  assert_equal sent.bytesize, req.http_body.bytesize
  assert req.http_body == sent
end

test "the misbehaving modes behave the same over TLS" do
  hook = Cybertrain::Test::HttpReceiver.new(max: 5)
  hook.start(tls: "tls")
  hook.respond_with(mode: :silent)
  assert_equal "timeout", tls_http_kind { tls_client(0.3).get(hook.url("/silent")) }
  # The silent hold ends when the client goes, so the next is served.
  hook.respond_with(mode: :close_after_request)
  assert_equal "error Cybertrain::HttpClient::BadResponseError", tls_http_kind { tls_client.get(hook.url("/none")) }
  hook.respond_with(mode: :close_mid_body, body: "x" * 100, after_bytes: 10)
  assert_equal "error Cybertrain::HttpClient::BadResponseError", tls_http_kind { tls_client.get(hook.url("/cut")) }
  hook.respond_with(mode: :delay, delay: 0.2)
  assert_equal "ok 200", tls_http_kind { tls_client.get(hook.url("/late")) }
  hook.respond_with(chunks: ["one", "two"])
  assert_equal "onetwo", tls_client.get(hook.url("/chunks")).body
  assert_equal ["/silent", "/none", "/cut", "/late", "/chunks"], hook.received_requests.map { |r| r.http_target }
end

test "a certificate for another name, or signed by nobody, is refused before the request" do
  wrong = Cybertrain::Test::HttpReceiver.new
  wrong.start(tls: "tls", certificate: :wrong_name)
  assert_equal "tls", tls_http_kind { tls_client.get(wrong.url) }
  unsigned = Cybertrain::Test::HttpReceiver.new
  unsigned.start(tls: "tls", certificate: :untrusted)
  assert_equal "tls", tls_http_kind { tls_client.get(unsigned.url) }
  wrong.stop
  unsigned.stop
  assert_equal 0, wrong.received_count
  assert_equal 0, unsigned.received_count
end

test "a client that does not speak TLS uses up its connection, and the next is served" do
  hook = Cybertrain::Test::HttpReceiver.new(max: 2)
  port = hook.start(tls: "tls")
  plain = tls_http_kind { tls_client.get("http://127.0.0.1:#{port}/plain") }
  assert plain.start_with?("error"), plain
  assert_equal "ok 200", tls_http_kind { tls_client.get(hook.url("/tls")) }
  assert_equal ["/tls"], hook.received_requests(1).map { |r| r.http_target }
end

test "keep_alive over TLS: two requests on one connection, and an idle one gives way" do
  hook = Cybertrain::Test::HttpReceiver.new(keep_alive: true, max: 2, read_timeout: 8.0)
  hook.start(tls: "tls")
  one = kept_tls_client
  two = kept_tls_client
  assert_equal "ok 200", tls_http_kind { one.get(hook.url("/1")) }
  assert_equal "ok 200", tls_http_kind { one.get(hook.url("/2")) }
  assert_equal [1, 1], hook.received_requests(2).map { |r| r.http_connection }
  # `one` is idle and open: the next client is served well before the
  # read_timeout that would end it.
  started = mono
  assert_equal "ok 200", tls_http_kind { two.get(hook.url("/3")) }
  assert mono - started < 5.0, "the idle connection kept the other client waiting"
  assert_equal [1, 1, 2], hook.received_requests(3).map { |r| r.http_connection }
  one.close
  two.close
end

# ---- wss ------------------------------------------------------------------------

test "a WebSocketReceiver's url is wss, and its frames cross TLS" do
  rx = Cybertrain::Test::WebSocketReceiver.new
  port = rx.start(tls: "tls")
  assert_equal "wss://127.0.0.1:#{port}/feed", rx.url("/feed")
  rx.ws_script([Cybertrain::Test::WsStep.new("accept"), Cybertrain::Test::WsStep.new("send_text", "hello"),
                Cybertrain::Test::WsStep.new("expect")])
  ws = Cybertrain::WebSocket::Client.connect(rx.url("/feed"), timeout: 5, allow_private: true)
  assert_equal "hello", ws.receive(5).ws_data
  ws.send_text("thanks")
  assert_equal ["thanks"], rx.ws_received.map { |f| f.rec_data }
  ws.close
end

# ---- SMTP -----------------------------------------------------------------------

test "starttls: AUTH only after TLS, and the transcript holds both halves" do
  smtp = Cybertrain::Test::SmtpReceiver.new(auth: true)
  port = smtp.start(tls: "starttls")
  assert_equal "ok", tls_mail_kind { tls_mailer(port, "starttls", "localhost", "alice").deliver(to: "bob@example.org", subject: "Hi", body: "Hello\n") }
  mail = smtp.received_message
  assert_equal ["EHLO localhost", "STARTTLS", "EHLO localhost", "AUTH PLAIN AGFsaWNlAHMzY3IzdA=="], mail.transcript.first(4)
  assert_equal "QUIT", mail.transcript.last
  assert_equal ["bob@example.org"], mail.envelope_recipients
  assert_equal "Hello\r\n", mail.message_body
end

test "one STARTTLS connection: a MAIL before TLS is refused, then two messages, each recorded once" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  sock = TCPSocket.new("127.0.0.1", smtp.start(tls: "starttls"))
  codes = ["", "EHLO a", "MAIL FROM:<early@example.com>", "STARTTLS"].map { |c| say_plain(sock, c) }
  assert_equal ["220", "250", "530", "220"], codes
  context = OpenSSL::SSL::SSLContext.new
  context.set_params
  ssl = OpenSSL::SSL::SSLSocket.new(sock, context)
  ssl.hostname = "localhost"
  ssl.connect
  assert_equal "250", say_secure(ssl, "EHLO b")
  ["First", "Second"].each do |subject|
    assert_equal "250", say_secure(ssl, "MAIL FROM:<#{subject}@example.com>")
    assert_equal "250", say_secure(ssl, "RCPT TO:<bob@example.org>")
    assert_equal "354", say_secure(ssl, "DATA")
    assert_equal "250", say_secure(ssl, "Subject: #{subject}\r\n\r\nHello\r\n.")
  end
  assert_equal 0, smtp.received_count # recorded when the connection ends
  assert_equal "221", say_secure(ssl, "QUIT")
  ssl.close
  sock.close unless sock.closed?
  mails = smtp.received_messages
  smtp.stop
  assert_equal 3, smtp.received_count
  assert_equal [false, true, true], mails.map { |m| m.delivered? }
  assert_equal ["", "First", "Second"], mails.map { |m| m.message_header("Subject") }
  assert_equal ["EHLO a", "MAIL FROM:<early@example.com>", "STARTTLS", "EHLO b"], mails[0].transcript
  assert_equal ["MAIL FROM:<First@example.com>", "RCPT TO:<bob@example.org>", "DATA"], mails[1].transcript
  assert_equal "QUIT", mails[2].transcript.last
end

test "a client that vanishes after STARTTLS leaves one set of messages" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  sock = TCPSocket.new("127.0.0.1", smtp.start(tls: "starttls"))
  assert_equal "220", say_plain(sock, "")
  assert_equal "220", say_plain(sock, "STARTTLS")
  context = OpenSSL::SSL::SSLContext.new
  context.set_params
  ssl = OpenSSL::SSL::SSLSocket.new(sock, context)
  ssl.hostname = "localhost"
  ssl.connect
  assert_equal "250", say_secure(ssl, "MAIL FROM:<a@example.com>")
  sock.close # no QUIT, no close_notify
  assert_equal 1, smtp.received_messages.size
  smtp.stop
  assert_equal ["STARTTLS", "MAIL FROM:<a@example.com>"], smtp.received_message.transcript
  assert_equal 1, smtp.received_count
end

test "implicit tls, and a refused recipient over it" do
  smtp = Cybertrain::Test::SmtpReceiver.new(reject: { rcpt: "550 5.1.1 no such user" })
  port = smtp.start(tls: "tls")
  assert_equal "rejected 550", tls_mail_kind { tls_mailer(port, "tls").deliver(to: "bob@example.org", subject: "Hi", body: "x") }
  assert_equal ["EHLO localhost", "MAIL FROM:<app@example.com>", "RCPT TO:<bob@example.org>"],
               smtp.received_message.transcript.first(3)
end

test "a mailer that does not use TLS is told to, and nothing is accepted" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  port = smtp.start(tls: "starttls")
  assert_equal "rejected 530", tls_mail_kind { tls_mailer(port, "none").deliver(to: "bob@example.org", subject: "Hi", body: "x") }
  assert_equal false, smtp.received_message.delivered?
end

test "a wrong certificate after STARTTLS stops the delivery before AUTH" do
  smtp = Cybertrain::Test::SmtpReceiver.new(auth: true)
  port = smtp.start(tls: "starttls", certificate: :wrong_name)
  assert_equal "tls", tls_mail_kind { tls_mailer(port, "starttls", "localhost", "alice").deliver(to: "bob@example.org", subject: "Hi", body: "x") }
  assert_equal ["EHLO localhost", "STARTTLS"], smtp.received_message.transcript
end

test "commands sent in plain text after STARTTLS are never read" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  port = smtp.start(tls: "starttls")
  answer = plain_smtp(port, "EHLO a\r\nSTARTTLS\r\nRSET\r\nMAIL FROM:<x@example.com>\r\n", "220 2.0.0")
  assert_includes answer, "250-STARTTLS\r\n"
  assert_equal ["EHLO a", "STARTTLS"], smtp.received_message.transcript
end

# ---- trust and cleanup ----------------------------------------------------------

test "the CA is trusted from the first start to the last stop, beside the bundle set before" do
  outer = ENV["SSL_CERT_FILE"]
  bundle = "/tmp/cybertrain-receivers-tls-#{Process.pid}.pem"
  File.write(bundle, "# the application's own bundle\n")
  ENV["SSL_CERT_FILE"] = bundle
  one = Cybertrain::Test::HttpReceiver.new
  two = Cybertrain::Test::HttpReceiver.new
  one.start(tls: "tls")
  during = ENV["SSL_CERT_FILE"].to_s
  assert_not_equal bundle, during
  assert_includes File.read(during), "the application's own bundle"
  two.start(tls: "tls")
  one.stop
  one.stop
  assert_equal during, ENV["SSL_CERT_FILE"]
  assert_equal "ok 200", tls_http_kind { tls_client.get(two.url) }
  two.stop
  assert_equal bundle, ENV["SSL_CERT_FILE"]
  assert_equal false, File.exist?(during)
  File.delete(bundle)
  if outer.nil?
    ENV.delete("SSL_CERT_FILE")
  else
    ENV["SSL_CERT_FILE"] = outer
  end
end

test "once stopped, the certificate is not trusted: a plain server with it is refused" do
  hook = Cybertrain::Test::HttpReceiver.new
  hook.start(tls: "tls")
  before = ENV["SSL_CERT_FILE"]
  Cybertrain::Test.receiver_tls.tls_distrust # what stop does
  assert_not_equal before, ENV["SSL_CERT_FILE"]
  assert_equal "tls", tls_http_kind { tls_client.get(hook.url) }
  Cybertrain::Test.receiver_tls.tls_trust
end

test "stop ends a silent connection and one that never shakes hands; port and descriptors are free" do
  warm = Cybertrain::Test::HttpReceiver.new
  warm.start(tls: "tls")
  tls_client.get(warm.url)
  warm.stop
  before = open_descriptors
  # Enough connections for one left open by each to show, whatever a runtime
  # with more workers opens for itself.
  many = Cybertrain::Test::HttpReceiver.new(max: 20)
  many.start(tls: "tls")
  20.times { tls_client.get(many.url) }
  many.stop
  assert_equal 20, many.received_count

  held = Cybertrain::Test::HttpReceiver.new
  port = held.start(tls: "tls")
  held.respond_with(mode: :silent)
  caller_thread = Thread.new { tls_http_kind { tls_client(5).get(held.url) } }
  assert_not_nil held.received_request
  started = mono
  held.stop
  assert mono - started < 4.0, "stop waited for the client"
  assert caller_thread.value.start_with?("error")
  assert port_closed?(port)

  mute = Cybertrain::Test::HttpReceiver.new
  assert_equal port, mute.start(port: port, tls: "tls")
  sock = TCPSocket.new("127.0.0.1", port)
  sleep(0.1)
  started = mono
  mute.stop
  assert mono - started < 4.0, "stop waited for the handshake"
  sock.close
  assert_equal false, mute.serving?
  assert open_descriptors - before < 10, "connections left descriptors open"
end

Cybertrain::Test.run!
