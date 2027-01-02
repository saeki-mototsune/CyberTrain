require "cybertrain/mailer"
require "cybertrain/router"
require "cybertrain/test"
require "cybertrain/test/smtp_receiver"
require "cybertrain/generator/mailer_preview_scan"

# Cc, Bcc, Reply-To, display names, interceptors, observers and previews
# (docs/design.md D156). The SMTP receiver needs the C build, so this test
# runs compiled.

def extras_mailer(port)
  Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com", timeout: 2, deadline: 5,
                         delivery_method: :smtp)
end

class SandboxInterceptor
  def self.delivering_email(message)
    message.mail_subject = "[sandbox] #{message.mail_subject}"
    message.mail_perform_deliveries = false if message.mail_to.include?("blocked@")
    nil
  end
end

class CountingObserver
  @seen = Array.new(0) { "" }
  def self.seen = @seen

  def self.delivered_email(message)
    @seen << message.mail_subject
    nil
  end
end

class WelcomePreview < Cybertrain::MailerPreview
  def welcome
    Cybertrain::MailMessage.new(to: "Ada <ada@example.com>", subject: "Hi", body: "Hello", html: "<p>Hello</p>")
  end
end

test "email_address_with_name quotes or encodes the name" do
  assert_equal "Ada Lovelace <ada@example.com>", Cybertrain::Mailer.email_address_with_name("ada@example.com", "Ada Lovelace")
  assert_equal "\"Lovelace, Ada\" <ada@example.com>",
               Cybertrain::Mailer.email_address_with_name("ada@example.com", "Lovelace, Ada")
  assert_equal "ada@example.com", Cybertrain::Mailer.email_address_with_name("ada@example.com", "")
  assert_equal "=?UTF-8?B?#{Base64.strict_encode64("佐伯")}?= <s@example.com>",
               Cybertrain::Mailer.header_mailbox("佐伯 <s@example.com>")
  assert_equal ["\"Lovelace, Ada\" <ada@example.com>", "b@example.com"],
               Cybertrain::Mailer.address_items("\"Lovelace, Ada\" <ada@example.com>, b@example.com")
end

test "names with CR or LF, text after > and bad addresses are refused" do
  bad = ["Evil\r\nBcc: x@y <a@example.com>", "Ada <a@example.com> x", "Ada <not an address>", "\"open <a@example.com>"]
  bad.each do |list|
    msg = assert_raises(ArgumentError) { Cybertrain::Mailer.mailboxes(list, "to") }
    assert(msg.include?("the to ") || msg.include?("an address list"), msg)
  end
end

test "cc, bcc and reply_to: the envelope has every recipient, the headers no Bcc" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  port = smtp.start
  extras_mailer(port).deliver(to: "Ada <ada@example.com>", cc: "Bob <bob@example.com>", bcc: "eve@example.com",
                              reply_to: "Help Desk <help@example.com>", from: "App <app@example.com>",
                              subject: "Hi", body: "Hello")
  mail = smtp.received_message
  smtp.stop
  assert_equal ["ada@example.com", "bob@example.com", "eve@example.com"], mail.envelope_recipients
  assert_equal "app@example.com", mail.envelope_from
  assert_equal "App <app@example.com>", mail.message_header("From")
  assert_equal "Ada <ada@example.com>", mail.message_header("To")
  assert_equal "Bob <bob@example.com>", mail.message_header("Cc")
  assert_equal "Help Desk <help@example.com>", mail.message_header("Reply-To")
  assert_equal "", mail.message_header("Bcc")
end

test "a Bcc-only message has no To header; an HTML message carries Cc too" do
  smtp = Cybertrain::Test::SmtpReceiver.new(max: 2)
  port = smtp.start
  extras_mailer(port).deliver(to: "", bcc: "eve@example.com", subject: "Hi", body: "Hello")
  extras_mailer(port).deliver(to: "a@example.com", cc: "c@example.com", subject: "Hi", body: "b", html: "<p>h</p>")
  mails = smtp.received_messages(2)
  smtp.stop
  assert_equal ["eve@example.com"], mails[0].envelope_recipients
  assert_equal "", mails[0].message_header("To")
  assert_equal "c@example.com", mails[1].message_header("Cc")
  msg = assert_raises(ArgumentError) { extras_mailer(port).deliver(to: "", subject: "s", body: "b") }
  assert_includes msg, "no recipient"
end

test "interceptors change or stop a delivery, observers see what was delivered" do
  Cybertrain::Mailer.register_interceptor(SandboxInterceptor)
  Cybertrain::Mailer.register_observer(CountingObserver)
  m = Cybertrain::Mailer.new(host: "127.0.0.1", port: 1, tls: "none", from: "app@example.com", delivery_method: :test)
  m.deliver(to: "a@example.com", subject: "Hi", body: "b")
  m.deliver(to: "blocked@example.com", subject: "No", body: "b")
  assert_equal 1, Cybertrain::Mailer.deliveries.size
  assert_equal "[sandbox] Hi", Cybertrain::Mailer.deliveries[0].mail_subject
  assert_equal ["[sandbox] Hi"], CountingObserver.seen
end

test "previews: the scan, the registrations and the pages" do
  src = "class UserMailerPreview < Cybertrain::MailerPreview\n  def welcome\n    x\n  end\n\n" \
        "  def with_arg(user)\n  end\n\n  private\n\n  def helper\n  end\nend\n"
  info = Cybertrain::Gen::MailerPreviewScan.scan_source("test/mailers/previews/user_mailer_preview.rb", src)
  assert_equal "UserMailerPreview", info.preview_class
  assert_equal "user_mailer", info.preview_mailer
  assert_equal ["welcome"], info.preview_actions
  assert_includes Cybertrain::Gen::MailerPreviewScan.registrations([info]),
                  "Cybertrain::MailerPreviews.register(\"user_mailer\", \"welcome\") { ::UserMailerPreview.new.welcome }"
  Cybertrain::MailerPreviews.register("welcome", "welcome") { WelcomePreview.new.welcome }
  index = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/cybertrain/mailers", {}, "", "127.0.0.1"))
  assert Cybertrain::MailerPreviews.serve(index)
  assert_includes index.response.body, "href=\"/cybertrain/mailers/welcome/welcome\""
  page = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/cybertrain/mailers/welcome/welcome", {}, "", "127.0.0.1"))
  assert Cybertrain::MailerPreviews.serve(page)
  assert_includes page.response.body, "Ada &lt;ada@example.com&gt;"
  assert_includes page.response.body, "?part=html"
  html = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/cybertrain/mailers/welcome/welcome?part=html", {}, "",
                                                         "127.0.0.1"))
  Cybertrain::MailerPreviews.serve(html)
  assert_equal "<p>Hello</p>", html.response.body
  missing = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/cybertrain/mailers/x/y", {}, "", "127.0.0.1"))
  refute Cybertrain::MailerPreviews.serve(missing)
end

Cybertrain::Test.run!
