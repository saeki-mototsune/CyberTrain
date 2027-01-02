ENV["CYBERTRAIN_ENV"] = "test"
ENV.delete("CYBERTRAIN_MAIL_DELIVERY_METHOD")
require "stringio"
require "cybertrain"
require "cybertrain/action_mailer"
require "cybertrain/test"
require "cybertrain/test_help/all"
require "cybertrain/generator/lifted_files"
require "cybertrain/generator/mailers_emitter"

# What a mailer's action answers (docs/design.md D293), compiled and run: the
# mail is built when it is read or delivered, deliver_later stores the
# arguments and the job builds it, before_deliver and its like, rescue_from
# around the delivery, and the mail gem's names of a mail's parts. What is
# expected is what Rails 8.1 answers for the same classes. SQLite is FFI, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture defines ApplicationMailer
module ParcelTrail
  LINES = Array.new(0) { "" }

  def self.note(line)
    LINES << line
    nil
  end

  def self.take
    text = LINES.join(" | ")
    LINES.clear
    text
  end
end

module Gen
  module UrlHelpers
  end
end

require_relative "fixtures/gen_mail_delivery/gen/lifted/mailers/application_mailer"
require_relative "fixtures/gen_mail_delivery/gen/lifted/mailers/parcel_mailer"
require_relative "fixtures/gen_mail_delivery/gen/mailers"

FIXTURE = "test/fixtures/gen_mail_delivery"
I18n.available_locales = [:en, :ja]

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain.config.mail_delivery_method = :test
Cybertrain::Views.configure("#{FIXTURE}/app/views", cache: false)

def fresh_db
  Cybertrain::DB.connect(":memory:")
  nil
end

def queued_mail
  Cybertrain::Test.queued_mail(0).last.job_row_payload
end

test "the checked-in files are what gen writes" do
  infos = Cybertrain::Gen::MailerScan.scan_dir("#{FIXTURE}/app/mailers")
  assert_equal File.read("#{FIXTURE}/gen/mailers.rb"), Cybertrain::Gen::MailersEmitter.emit(infos)
end

test "an action runs when its mail is read, once" do
  mail = ParcelMailer.sent(:p1)
  assert_equal "", ParcelTrail.take
  assert !mail.processed?
  assert_equal "Parcel :p1", mail.subject
  assert_equal ["ada@example.com", "bob@example.com"], mail.to
  assert_equal "runs", ParcelTrail.take
  assert_equal "JPY [] 2027-1-2 nil\n", mail.body.to_s
end

test "a mail by the mail gem's names" do
  mail = ParcelMailer.sent("x")
  assert_equal ["carl@example.com"], mail.cc
  assert_nil mail.bcc
  assert_equal ["shop@example.com"], mail.from
  assert_equal ["desk@example.com"], mail.reply_to
  assert_equal "Shop <shop@example.com>", mail["From"].to_s
  assert_equal "p1", mail["X-Parcel"].value
  assert_equal "p1", mail.header["x-parcel"].to_s
  assert_nil mail["X-None"]
  assert_equal "JPY [] 2027-1-2 nil\r\n", mail.body.encoded
  assert_equal "text/plain", mail.mime_type
  assert !mail.multipart?
  assert_nil mail.text_part
  assert_equal 0, mail.attachments.size
  ParcelTrail.take
end

test "the parts of a mail, and its files" do
  mail = ParcelMailer.both
  assert mail.multipart?
  assert_equal "multipart/alternative", mail.mime_type
  assert_equal "<p>Parcel</p>\n", mail.html_part.body.to_s
  assert_equal "Parcel\n", mail.text_part.decoded
  assert_equal "", mail.body.to_s
  assert_includes mail.body.encoded, "<p>Parcel</p>\r\n"
  assert_includes mail.body.encoded, "Parcel\r\n"
  with_file = ParcelMailer.with(terms: true).both
  assert_equal "multipart/mixed", with_file.mime_type
  assert_equal "Terms", with_file.attachments["terms.txt"].decoded
  assert_equal "terms.txt", with_file.attachments.first.filename
  assert_equal "text/plain", with_file.attachments[0].mime_type
  html = ParcelMailer.html_only
  assert_nil html.html_part
  assert_equal "<b>h</b>", html.body.to_s
end

test "the ids of a thread" do
  mail = ParcelMailer.thread
  assert_equal "c@example.com", mail.message_id
  assert_equal "b@example.com", mail.in_reply_to
  assert_equal ["a@example.com", "b@example.com"], mail.references
end

test "a mail is changed by the same names" do
  mail = ParcelMailer.html_only
  mail.to = ["Zoe <zoe@example.com>", "yan@example.com"]
  mail.subject = "[test] #{mail.subject}"
  mail["X-Seen"] = "yes"
  mail.cc = "c@example.com"
  mail.cc = nil
  assert_equal ["zoe@example.com", "yan@example.com"], mail.to
  sent = mail.deliver_now
  assert_equal "[test] Html", sent.subject
  last = ActionMailer::Base.deliveries.last
  assert_equal "Zoe <zoe@example.com>, yan@example.com", last.mail_to
  assert_equal "yes", last["X-Seen"].to_s
  assert_nil last.cc
  mail.body = "text"
  assert_equal "text/plain", mail.mime_type
  assert_equal "before [test] Html | in | out | after html_only", ParcelTrail.take
end

test "callbacks around the delivery" do
  ParcelMailer.with(quiet: true).sent("x").deliver_now
  assert_equal "runs | before Parcel \"x\" | after sent", ParcelTrail.take
  ParcelMailer.with(closed: true).sent("x").deliver_now
  assert_equal "runs | closed", ParcelTrail.take
  ParcelMailer.nobody.deliver_now
  assert_equal "nobody | before  | in | out | after nobody", ParcelTrail.take
  assert_equal 1, ActionMailer::Base.deliveries.size
end

test "rescue_from takes an error of the action, a callback and the delivery" do
  ParcelMailer.broken.deliver_now
  assert_equal "rescued broken | before  | in | out | after broken", ParcelTrail.take
  ParcelMailer.with(late: true).html_only.deliver_now
  assert_equal "before Html | in | rescued late", ParcelTrail.take
  assert_equal 1, ActionMailer::Base.deliveries.size
  e = assert_raises("IOError") { ParcelMailer.raw.deliver_now }
  assert_equal "raw", e
  assert_equal "", ParcelTrail.take
end

test "perform_deliveries = false sends nothing" do
  mail = ParcelMailer.held
  assert !mail.perform_deliveries
  mail.deliver_now
  assert_equal 0, ActionMailer::Base.deliveries.size
  ParcelTrail.take
end

test "deliver_later stores the arguments, and the job builds the mail" do
  fresh_db
  ParcelMailer.with(quiet: :yes).sent("x", "USD", 1, :two, at: Time.utc(2027, 3, 4), kind: [:b]).deliver_later
  assert_equal "", ParcelTrail.take
  args = Cybertrain::Cast.json_hash(queued_mail)
  assert_equal "ParcelMailer", args["mailer"]
  assert_equal "sent", args["action"]
  assert_equal 0, ActionMailer::Base.deliveries.size
  assert_equal 1, perform_enqueued_jobs
  mail = ActionMailer::Base.deliveries.last
  assert_equal "USD [1, :two] 2027-3-4 [:b]\n", mail.body.to_s
  assert_equal "runs | before Parcel \"x\" | after sent", ParcelTrail.take
end

test "deliver_later's queue, priority and time" do
  fresh_db
  ParcelMailer.both.deliver_later(wait_until: Time.utc(2030, 1, 1), queue: :low, priority: 7)
  row = Cybertrain::DB.with { |c| c.execute("SELECT queue, priority, run_at FROM cybertrain_jobs WHERE state = 'queued'") }[0]
  assert_equal "low", row["queue"]
  assert_equal 7, row["priority"]
  assert_equal Time.utc(2030, 1, 1).to_i, row["run_at"]
end

test "the job renders in the locale of deliver_later" do
  fresh_db
  ParcelMailer.spoken.deliver_later
  assert_not Cybertrain::Cast.json_hash(queued_mail).key?("locale")
  I18n.with_locale(:ja) { ParcelMailer.spoken.deliver_later }
  assert_equal "ja", Cybertrain::Cast.json_hash(queued_mail)["locale"]
  ParcelMailer.spoken.deliver_later
  Cybertrain::Mailer.deliveries.clear
  assert_equal 3, perform_enqueued_jobs
  assert_equal %w[en ja en], Cybertrain::Mailer.deliveries.map { |mail| mail.subject }
  assert_equal :en, I18n.locale
end

test "perform_deliveries of the mailers is that of the mails they build" do
  Cybertrain::Mailer.deliveries.clear
  ApplicationMailer.perform_deliveries = false
  held = ParcelMailer.both.deliver_now
  assert_not ActionMailer::Base.perform_deliveries
  ActionMailer::Base.perform_deliveries = true
  assert_not held.perform_deliveries
  ParcelMailer.both.deliver_now
  assert_equal 1, ApplicationMailer.deliveries.size
end

# What an initializer registers, reading the message by the mail gem's names.
class SeenMail
  def self.delivering_email(message)
    return nil unless message.subject == "Thread"

    message.subject = "Seen by #{message.to.size}"
    message.to = ["eve@example.com", "fay@example.com"]
    nil
  end

  def self.delivered_email(message)
    ParcelTrail.note("#{message.subject} #{message.to.inspect}") if message.subject.start_with?("Seen")
    nil
  end
end

test "ActionMailer::Base.register_interceptor and register_observer" do
  ActionMailer::Base.register_interceptor(SeenMail)
  ActionMailer::Base.register_observer(SeenMail)
  ParcelTrail.take
  ParcelMailer.thread.deliver_now
  assert_includes ParcelTrail.take, "Seen by 1 [\"eve@example.com\", \"fay@example.com\"]"
end

test "a mail that was read is not delivered later" do
  fresh_db
  mail = ParcelMailer.both
  mail.subject
  e = assert_raises("RuntimeError") { mail.deliver_later }
  assert_includes e, "You've accessed the message before"
  assert_no_enqueued_emails
end

test "a mail that fails in the job fails it at once" do
  fresh_db
  ParcelMailer.raw.deliver_later
  Cybertrain::Job.work_one(Time.current.to_i)
  assert_equal 1, Cybertrain::Job.state_count("failed")
  ParcelMailer.broken.deliver_later
  Cybertrain::Job.work_one(Time.current.to_i)
  assert_equal 1, Cybertrain::Job.state_count("done")
  ParcelTrail.take
end

test "a queued mail of a class that is gone" do
  fresh_db
  Cybertrain::Job.enqueue("cybertrain mail", "{\"mailer\":\"OldMailer\",\"action\":\"x\",\"params\":{},\"arguments\":[]}")
  Cybertrain::Job.work_one(Time.current.to_i)
  row = Cybertrain::DB.with { |c| c.execute("SELECT last_error FROM cybertrain_jobs WHERE state = 'failed'") }[0]
  assert_equal "ArgumentError: OldMailer is not a mailer of this application", row["last_error"]
end

Cybertrain::Test.run!
