require "stringio"
require "cybertrain"
require "cybertrain/action_mailer"
require "cybertrain/test"
require "cybertrain/generator/lifted_files"
require "cybertrain/generator/mailers_emitter"

# What a mailer class declares (docs/design.md D292), compiled and run:
# defaults with lambdas and headers of any name, callbacks with conditions, a
# callback that builds the mail, `rescue_from`, `helper_method`, a layout by
# lambda, a concern, an appended view path, and `mail` with a block, Arrays
# and a content type. Every line that runs writes into MailTrail. What is
# expected is what Rails 8.1 answers for the same classes. SQLite is FFI, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture defines ApplicationMailer
module MailTrail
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

class Notice
end

module Mailers
end

module Gen
  module UrlHelpers
  end
end

require_relative "fixtures/gen_mailers_declared/gen/lifted/mailers/concerns/mailers/unsubscribable"
require_relative "fixtures/gen_mailers_declared/gen/lifted/mailers/application_mailer"
require_relative "fixtures/gen_mailers_declared/gen/lifted/mailers/notice/bundle_mailer"
require_relative "fixtures/gen_mailers_declared/gen/lifted/mailers/order_mailer"
require_relative "fixtures/gen_mailers_declared/gen/mailers"

FIXTURE = "test/fixtures/gen_mailers_declared"

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain::Views.configure("#{FIXTURE}/app/views", cache: false)

test "the checked-in files are what gen writes" do
  infos = Cybertrain::Gen::MailerScan.scan_dir("#{FIXTURE}/app/mailers")
  assert_equal File.read("#{FIXTURE}/gen/mailers.rb"), Cybertrain::Gen::MailersEmitter.emit(infos)
  loaded = Cybertrain::Gen::LiftedFiles.sources(FIXTURE, Cybertrain::Gen::ControllerScan.scan_dir("#{FIXTURE}/app/controllers"),
                                                Cybertrain::Gen::ModelScan.scan_dir("#{FIXTURE}/app/models"),
                                                Cybertrain::Gen::ConcernScan.no_concern_infos)
  copies = Cybertrain::Gen::LiftedFiles.copies_by_path(loaded, [])
  assert_equal 4, copies.size
  copies.each { |path, source| assert_equal File.read("#{FIXTURE}/#{path}"), source }
end

test "gen/app.rb opens the modules that only a file's name and directory make" do
  names = Cybertrain::Gen::MailerScan.class_names(FIXTURE)
  assert_equal ["Notice", "Mailers"], Cybertrain::Gen::JobScan.missing_namespaces(FIXTURE, names)
end

test "default gives a mail what its call does not, Arrays as a list" do
  m = OrderMailer.created
  assert_equal "ada@example.com, bob@example.com", m.mail_to
  assert_equal "", m.mail_cc
  assert_equal "orders@example.com", m.mail_from
  assert_equal "help@example.com, desk@example.com", m.mail_reply_to
  assert_equal "[shop] Created", m.mail_subject
  assert_equal({ "X-Shop" => "orders" }, m.mail_headers)
  assert_equal "start created", MailTrail.take
end

test "the views call the mailer's helper methods, in the layout a lambda names" do
  m = OrderMailer.created
  assert_equal "<html><p>Order 1: 100 JPY / 100 USD</p>\n</html>\n", m.mail_html
  assert_equal "Order 1: 100 JPY\n--\nshop\n", m.mail_body
  MailTrail.take
end

test "an around callback with a condition, and a block that names the parts" do
  m = OrderMailer.with(order: 2).parts
  assert_equal "<main><p>Order 2: 200 JPY / 200 USD</p>\n</main>\n", m.mail_html
  assert_equal "Order 2", m.mail_body
  assert_equal "start parts | in | out", MailTrail.take
  one = OrderMailer.one_part
  assert_equal "", one.mail_body
  assert one.mail_html.start_with?("<html><p>Order 1")
  MailTrail.take
end

test "content_type makes the body the HTML part" do
  m = OrderMailer.html_body
  assert_equal "<b>1</b>", m.mail_html
  assert_equal "", m.mail_body
  MailTrail.take
end

test "a before callback that renders the mail ends the action, the after callbacks too" do
  m = OrderMailer.closed
  assert_equal "Closed", m.mail_subject
  assert_includes m.mail_body, "Order 1"
  assert_equal "start closed", MailTrail.take
end

test "a before callback whose mail has a body: lets the action run" do
  m = OrderMailer.held
  assert_equal "[shop] Held", m.mail_subject
  assert_equal "held", m.mail_body
  assert_equal "start held | runs", MailTrail.take
end

test "rescue_from takes an error of the action; the mail is skipped" do
  assert OrderMailer.broken.mail_skipped?
  assert_equal "start broken | failed: no order", MailTrail.take
  assert OrderMailer.missing.mail_skipped?
  assert_equal "start missing | no order", MailTrail.take
end

test "a line break in a header's value is refused when it is sent" do
  Cybertrain.config.mail_delivery_method = :test
  # rescue_from goes round the sending too, as in Rails.
  OrderMailer.with(order: 3).broken.deliver_now
  assert_includes MailTrail.take, "failed: the subject contains CR, LF or NUL"
end

test "headers of a thread, a skipped callback" do
  m = OrderMailer.thread(["a1@shop.example", "<b2@shop.example>"])
  assert_equal "<c3@shop.example>", m.header_text("Message-ID")
  assert_equal "<a1@shop.example> <b2@shop.example>", m.header_text("References")
  assert_equal "<b2@shop.example>", m.header_text("In-Reply-To")
  assert_equal "Fri, 01 Jan 2027 09:00:00 +0000", m.header_text("Date")
  assert_equal "", MailTrail.take
end

test "a mailer named in a class: a concern, an appended view path, splats" do
  m = Notice::BundleMailer.news("ada@example.com", 1, 2, a: 3)
  assert_equal "ada@example.com", m.mail_to
  assert_equal "News", m.mail_subject
  assert_equal "News for ada@example.com\nhttps://shop.example/off/t21.txt\n--\nshop\n", m.mail_body
  assert_equal "<https://shop.example/off/t21.html>", m.header_text("List-Unsubscribe")
  assert_equal "List-Unsubscribe=One-Click", m.header_text("list-unsubscribe-post")
  assert Notice::BundleMailer.unsubscribable?
  assert_equal "start news", MailTrail.take
end

Cybertrain::Test.run!
