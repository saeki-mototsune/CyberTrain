require "stringio"
require "cybertrain"
require "cybertrain/mail_message"
require "cybertrain/test"
require "cybertrain/test/jobs"
require "cybertrain/test/smtp_receiver"

# Cybertrain::MailMessage: what a generated mailer method returns,
# so `PasswordsMailer.reset(user, url).deliver_later` reads as in Rails.
# deliver_later enqueues the built-in "cybertrain mail" job
# (Mailer.deliver_later); deliver_now sends at once (Mailer.deliver). It
# links SQLite through FFI, so its snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
# The mail goes to an SmtpReceiver: the SMTP path, whatever CYBERTRAIN_ENV
# says (the test environment stores mail in Mailer.deliveries instead).
Cybertrain.config.mail_delivery_method = :smtp

def fresh_db
  Cybertrain::DB.connect(":memory:")
  nil
end

def smtp_to(port)
  c = Cybertrain.config
  c.smtp_host = "127.0.0.1"
  c.smtp_port = port
  c.smtp_tls = "none"
  c.smtp_from = "config@example.com"
  nil
end

def smtp_reset
  c = Cybertrain.config
  c.smtp_host = ""
  c.smtp_port = 0
  c.smtp_tls = "starttls"
  c.smtp_from = ""
  nil
end

def reset_mail
  Cybertrain::MailMessage.new(to: "bob@example.org", subject: "Reset your password",
                              body: "Open the link.\n", html: "<p>Open the link.</p>")
end

test "a mail message keeps its fields, html and from empty by default" do
  m = reset_mail
  assert_equal "bob@example.org", m.mail_to
  assert_equal "Reset your password", m.mail_subject
  assert_equal "Open the link.\n", m.mail_body
  assert_equal "<p>Open the link.</p>", m.mail_html
  assert_equal "", m.mail_from
  plain = Cybertrain::MailMessage.new(to: "ann@example.com", subject: "Hi", body: "text", from: "app@example.com")
  assert_equal "", plain.mail_html
  assert_equal "app@example.com", plain.mail_from
end

test "deliver_later queues the mail and the job sends it" do
  fresh_db
  smtp = Cybertrain::Test::SmtpReceiver.new
  smtp_to(smtp.start)
  id = reset_mail.deliver_later
  assert id > 0
  assert_enqueued_jobs 1, only: "cybertrain mail"
  assert_enqueued_with(job: "cybertrain mail", args: {
    "to" => "bob@example.org", "subject" => "Reset your password",
    "body" => "Open the link.\n", "html" => "<p>Open the link.</p>", "from" => ""
  })
  assert_equal 1, perform_enqueued_jobs
  mail = smtp.received_message
  smtp.stop
  smtp_reset
  assert_no_enqueued_jobs only: "cybertrain mail"
  assert_equal "Reset your password", mail.message_header("Subject")
  assert_equal "config@example.com", mail.envelope_from
  assert_equal ["bob@example.org"], mail.envelope_recipients
  parts = mail.message_parts
  assert_equal "Open the link.\r\n", parts["text"]
  assert_equal "<p>Open the link.</p>\r\n", parts["html"]
end

test "deliver_later refuses what the mailer would refuse, before anything is queued" do
  fresh_db
  bad = Cybertrain::MailMessage.new(to: "bob@example.org", subject: "a\r\nBcc: e@example.net", body: "b")
  assert_raises("ArgumentError") { bad.deliver_later }
  assert_no_enqueued_jobs
end

test "deliver_now sends at once and queues nothing" do
  fresh_db
  smtp = Cybertrain::Test::SmtpReceiver.new
  smtp_to(smtp.start)
  m = Cybertrain::MailMessage.new(to: "ann@example.com", subject: "Welcome", body: "Hello Ann\n", from: "boss@example.com")
  assert_equal "Welcome", m.deliver_now.subject
  mail = smtp.received_message
  smtp.stop
  smtp_reset
  assert_no_enqueued_jobs
  assert_equal "Welcome", mail.message_header("Subject")
  assert_equal "boss@example.com", mail.envelope_from
  assert_equal ["ann@example.com"], mail.envelope_recipients
  assert_equal "text/plain; charset=UTF-8", mail.message_header("Content-Type")
  assert_equal "Hello Ann\r\n", mail.message_parts["text"]
end

test "headers of its own: names, ids, Arrays, nil removes one, a second replaces the first" do
  m = Cybertrain::MailMessage.new(to: ["ann@example.com", "", "bob@example.com"], subject: "Hi", body: "b",
                                  headers: { "List-Unsubscribe" => "<https://example.com/off>" })
  assert_equal "ann@example.com, bob@example.com", m.mail_to
  m.set_header(:in_reply_to, "a@x.example")
  m.set_header("References", ["a@x.example", "<b@x.example>"])
  m.set_header("x-shop", "one")
  m.set_header("X-Shop", "two")
  m.set_header("Cc", "cat@example.com")
  assert_equal "cat@example.com", m.mail_cc
  assert_equal "<a@x.example>", m.header_text("In-Reply-To")
  assert_equal({ "List-Unsubscribe" => "<https://example.com/off>", "In-Reply-To" => "<a@x.example>",
                 "References" => "<a@x.example> <b@x.example>", "X-Shop" => "two" }, m.mail_headers)
  m.set_header("X-SHOP", nil)
  assert_nil m.header_text("X-Shop")
end

test "a header with a line break, a name no header has, or one the mailer writes is refused" do
  m = reset_mail
  assert_includes assert_raises("ArgumentError") { m.set_header("X-A", "1\r\nBcc: eve@example.net") }, "CR, LF or NUL"
  assert_includes assert_raises("ArgumentError") { m.set_header("X-A: 1\r\nBcc", "x") }, "the header name"
  assert_includes assert_raises("ArgumentError") { m.set_header("", "x") }, "a header needs a name"
  assert_includes assert_raises("ArgumentError") { m.set_header("Content-Type", "text/html") }, "written by the mailer"
  assert_includes assert_raises("ArgumentError") { m.set_header("X-A", "a" * 901) }, "longer than 900 bytes"
  assert_equal 0, m.mail_headers.size
end

test "a header is folded at a space, and encoded when it is not ASCII" do
  long = Cybertrain::Mailer.header_line("References", (1..4).map { |n| "<message-#{n}@mail.example.com>" }.join(" "))
  assert_equal "References: <message-1@mail.example.com> <message-2@mail.example.com>\r\n " \
               "<message-3@mail.example.com> <message-4@mail.example.com>\r\n", long
  assert_equal "X-Name: =?UTF-8?B?5L2Q5Lyv?=\r\n", Cybertrain::Mailer.header_line("X-Name", "佐伯")
  assert_equal "X-Empty:\r\n", Cybertrain::Mailer.header_line("X-Empty", "")
end

test "the job sends the headers, its own Date, and the Return-Path as the envelope's sender" do
  fresh_db
  smtp = Cybertrain::Test::SmtpReceiver.new
  smtp_to(smtp.start)
  m = reset_mail
  m.set_header("Message-ID", "c3@shop.example")
  m.set_header("Date", Time.utc(2027, 1, 1, 9))
  m.set_header("Return-Path", "bounce@example.com")
  m.set_header("Sender", "Desk <desk@example.com>")
  m.deliver_later
  assert_equal 1, perform_enqueued_jobs
  mail = smtp.received_message
  smtp.stop
  smtp_reset
  assert_equal "<c3@shop.example>", mail.message_header("Message-ID")
  assert_equal "Fri, 01 Jan 2027 09:00:00 +0000", mail.message_header("Date")
  assert_equal "Desk <desk@example.com>", mail.message_header("Sender")
  assert_equal "bounce@example.com", mail.envelope_from
  assert_equal "config@example.com", mail.message_header("From")
end

Cybertrain::Test.run!
