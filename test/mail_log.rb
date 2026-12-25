require "cybertrain/mailer"
require "cybertrain/test"
require_relative "support/log_capture"

# The :log delivery method (docs/design.md D254): a mail written to the log
# instead of sent, development's default while no SMTP host is configured,
# and refused outside development and test. test/mailer_job.rb has
# deliver_later under it, test/config_settings.rb the boot check.

# Cybertrain.config as `env` starts it, no mail setting given but the sender.
def mail_log_config(env)
  ENV.delete("CYBERTRAIN_MAIL_DELIVERY_METHOD")
  ENV.delete("CYBERTRAIN_SMTP_HOST")
  ENV["CYBERTRAIN_ENV"] = env
  Cybertrain.config = Cybertrain::Config.new
  Cybertrain.config.smtp_from = "app@example.com"
  Cybertrain.config
end

def log_mailer
  Cybertrain::Mailer.new(from: "app@example.com", delivery_method: :log)
end

# What logging `message` wrote, a line each, without the times and the tag.
def logged_lines(message)
  LogCapture.entries(capture_log { log_mailer.deliver_message(message) })
end

class MailLogInterceptor
  def self.delivering_email(message)
    message.mail_subject = "[dev] #{message.mail_subject}"
    message.mail_perform_deliveries = false if message.mail_to.include?("blocked@")
    nil
  end
end

class MailLogObserver
  @seen = Array.new(0) { "" }
  def self.seen = @seen

  def self.delivered_email(message)
    @seen << message.mail_subject
    nil
  end
end

test ":log writes the sender, the recipients, the subject, the attachments and the text body, a line each" do
  mail_log_config("development")
  report = Cybertrain::Mailer::Attachment.new("report.pdf", "%PDF\x00\xff".b)
  message = Cybertrain::MailMessage.new(to: "Ada <ada@example.com>, b@example.com", subject: "Réinitialiser",
                                        body: "Hello,\r\n\r\nhttp://localhost:3000/passwords/tok-en_1/edit?a=1&b=2\nBye\n",
                                        html: "<p>not logged</p>", cc: "c@example.com", bcc: "d@example.com",
                                        attachments: [report])
  assert_equal ["INFO Mail logged, not sent (mail_delivery_method :log)",
                "INFO From: app@example.com",
                "INFO To: Ada <ada@example.com>, b@example.com",
                "INFO Cc: c@example.com",
                "INFO Bcc: d@example.com",
                "INFO Subject: Réinitialiser",
                "INFO Attachment: report.pdf (application/pdf, 6 bytes)",
                "INFO Body:",
                "INFO Hello,",
                "INFO ",
                "INFO http://localhost:3000/passwords/tok-en_1/edit?a=1&b=2",
                "INFO Bye"], logged_lines(message)
end

test "every line carries the tag mail, in text and in JSON" do
  mail_log_config("development")
  link = "https://example.com/confirm?token=abc"
  text = capture_log { log_mailer.deliver(to: "a@example.com", subject: "Hi", body: "#{link}\n") }
  assert_includes text, " INFO [mail] #{link}\n"
  json = ""
  begin
    Cybertrain::Logger.json_lines = true
    json = capture_log { log_mailer.deliver(to: "a@example.com", subject: "Hi", body: "#{link}\n") }
  ensure
    Cybertrain::Logger.json_lines = false
  end
  assert_includes json, "\"level\":\"INFO\",\"tags\":[\"mail\"],\"message\":\"#{link}\"}\n"
  # From the first line to the link: From, To, Subject and Body between.
  assert_equal 6, json.split("\n").size
end

test "a mail without a text body logs its HTML" do
  mail_log_config("development")
  html = "<p>\n<a href=\"http://localhost:3000/x\">Go</a></p>"
  lines = logged_lines(Cybertrain::MailMessage.new(to: "a@example.com", subject: "Hi", body: "\n", html: html))
  assert_equal ["INFO Body (HTML):", "INFO <p>", "INFO <a href=\"http://localhost:3000/x\">Go</a></p>"], lines.last(3)
end

test "the reply is LOGGED_REPLY; nothing is stored, and what SMTP refuses is refused and not logged" do
  mail_log_config("development")
  reply = ""
  capture_log { reply = log_mailer.deliver(to: "a@example.com", subject: "Hi", body: "x") }
  assert_equal "250 2.0.0 written to the log", reply
  assert_equal Cybertrain::Mailer::LOGGED_REPLY, reply
  assert_equal 0, Cybertrain::Mailer.deliveries.size
  refused = ""
  log = capture_log do
    refused = assert_raises(ArgumentError) { log_mailer.deliver(to: "not an address", subject: "Hi", body: "x") }
    assert_raises(ArgumentError) { log_mailer.deliver(to: "a@example.com", subject: "a\nb", body: "x") }
    assert_raises(ArgumentError) { log_mailer.deliver(to: "a@example.com", subject: "s", body: "a\u0000b") }
    assert_raises(ArgumentError) { log_mailer.deliver(to: "a@example.com", subject: "s", body: "b", html: "a\u0000b") }
  end
  assert_includes refused, "the to address"
  assert_equal "", log
end

test "development without a method or a host logs; a host given later sends" do
  c = mail_log_config("development")
  # Decided when a Mailer is made: the attribute stays what was configured.
  assert_equal :smtp, c.mail_delivery_method
  assert_equal :log, Cybertrain::Mailer.new.mail_delivery_method
  log = capture_log { Cybertrain::Mailer.deliver(to: "a@example.com", subject: "Hi", body: "x") }
  assert_logged log, "INFO", "Subject: Hi\n"
  assert_equal :smtp, Cybertrain::Mailer.new(host: "smtp.example.com").mail_delivery_method
  c.smtp_host = "smtp.example.com"
  assert_equal :smtp, Cybertrain::Mailer.new.mail_delivery_method
end

test ":smtp given in development still needs a host" do
  missing = "no SMTP host: set CYBERTRAIN_SMTP_HOST (Config#smtp_host) or pass host:"
  c = mail_log_config("development")
  assert_equal missing, assert_raises(ArgumentError) { Cybertrain::Mailer.new(delivery_method: :smtp) }
  c.mail_delivery_method = :smtp
  assert_equal missing, assert_raises(ArgumentError) { Cybertrain::Mailer.new }
  ENV["CYBERTRAIN_MAIL_DELIVERY_METHOD"] = "smtp"
  Cybertrain.config = Cybertrain::Config.new
  ENV.delete("CYBERTRAIN_MAIL_DELIVERY_METHOD")
  assert_equal missing, assert_raises(ArgumentError) { Cybertrain::Mailer.new }
end

test "every other environment needs a host and refuses :log" do
  ["production", "staging"].each do |env|
    mail_log_config(env)
    assert_equal "no SMTP host: set CYBERTRAIN_SMTP_HOST (Config#smtp_host) or pass host:",
                 assert_raises(ArgumentError) { Cybertrain::Mailer.new }
    # Also where nothing booted: a task, or a Mailer given the method.
    assert_equal "the delivery method :log is for development and test only (env #{env}): " \
                 "it would write the sign-in and reset links mail carries to the log",
                 assert_raises(ArgumentError) { Cybertrain::Mailer.new(delivery_method: :log) }
  end
  mail_log_config("test")
  assert_equal :test, Cybertrain::Mailer.new.mail_delivery_method
  assert_equal :log, Cybertrain::Mailer.new(delivery_method: :log).mail_delivery_method
end

test "interceptors may change or stop a logged mail, and observers see it" do
  mail_log_config("development")
  Cybertrain::Mailer.register_interceptor(MailLogInterceptor)
  Cybertrain::Mailer.register_observer(MailLogObserver)
  log = capture_log { Cybertrain::Mailer.deliver(to: "a@example.com", subject: "One", body: "x") }
  assert_logged log, "INFO", "Subject: [dev] One\n"
  stopped = capture_log { Cybertrain::Mailer.deliver(to: "blocked@example.com", subject: "Two", body: "x") }
  assert_equal "", stopped
  assert_equal ["[dev] One"], MailLogObserver.seen
end

Cybertrain::Test.run!
