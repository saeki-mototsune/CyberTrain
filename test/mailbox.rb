require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/mailbox"
require "cybertrain/generator/mailbox_scan"
require_relative "support/schema_tables"

# Action Mailbox (docs/design.md D170) on test/fixtures/gen_mailbox: an
# ApplicationMailbox routing support@ (a Regexp) and billing@ (a String),
# a SupportMailbox with callbacks that may bounce, a BillingMailbox; the
# checked-in gen/mailboxes.rb, the relay ingress, the routing job.
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_mailbox/db/schema"
require_relative "fixtures/gen_mailbox/app/mailboxes/application_mailbox"
require_relative "fixtures/gen_mailbox/app/mailboxes/billing_mailbox"
require_relative "fixtures/gen_mailbox/app/mailboxes/support_mailbox"
require_relative "fixtures/gen_mailbox/gen/mailboxes"

MAILBOX_FIXTURE = "test/fixtures/gen_mailbox"

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.config.storage_root = "tmp/test_storage_mailbox"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def relay(body, auth: "actionmailbox:secret", type: "message/rfc822", verb: "POST")
  headers = { "host" => "example.test", "content-type" => type }
  headers["authorization"] = "Basic #{Base64.strict_encode64(auth)}" unless auth.empty?
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(verb, "/rails/action_mailbox/relay/inbound_emails", headers, body))
  Cybertrain::Mailbox::Ingress.new(nil).call(ctx)
  ctx.response
end

def status_of(inbound) = Cybertrain::InboundEmail.find(inbound.id).status

test "the checked-in gen/mailboxes.rb matches the emitter" do
  infos = Cybertrain::Gen::MailboxScan.scan_dir(MAILBOX_FIXTURE + "/app/mailboxes")
  assert_equal File.read(MAILBOX_FIXTURE + "/gen/mailboxes.rb"), Cybertrain::Gen::MailboxesEmitter.emit(infos)
end

test "a message to support@ is routed, processed between its callbacks, delivered" do
  MAILBOX_LOG.clear
  inbound = receive_inbound_email_from_mail(to: "Support@Example.com", from: "ann@example.com", subject: "Help",
                                            body: "it broke")
  assert_equal ["support ann@example.com: Help", "support done"], MAILBOX_LOG
  assert_equal "delivered", status_of(inbound)
  assert_includes inbound.source, "Subject: Help"
  assert_equal "Help", inbound.mail.subject
end

test "a String route matches without case; Cc counts as a recipient" do
  MAILBOX_LOG.clear
  inbound = receive_inbound_email_from_mail(to: "someone@else.test", cc: "Billing@Example.com",
                                            from: "bob@example.com", subject: "Invoice", body: "paid\n")
  assert_equal ["billing paid"], MAILBOX_LOG
  assert_equal "delivered", status_of(inbound)
end

test "a before_processing callback that bounces stops the processing" do
  MAILBOX_LOG.clear
  inbound = receive_inbound_email_from_mail(to: "support@example.com", from: "x@spam.test", subject: "Buy",
                                            body: "now")
  assert_equal 0, MAILBOX_LOG.size
  assert_equal "bounced", status_of(inbound)
end

test "no route, or an error in process, fails the message and raises" do
  message = assert_raises("Cybertrain::Mailbox::RoutingError") do
    receive_inbound_email_from_mail(to: "nobody@example.com", from: "a@b.c", subject: "?", body: "")
  end
  assert_includes message, "no routing"
  failed = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM action_mailbox_inbound_emails WHERE status = 3") }
  assert_equal 1, failed[0]["n"].to_i
  assert_raises("ArgumentError") do
    receive_inbound_email_from_mail(to: "support@example.com", from: "a@b.c", subject: "explode", body: "")
  end
  failed = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM action_mailbox_inbound_emails WHERE status = 3") }
  assert_equal 2, failed[0]["n"].to_i
end

test "the same message twice is stored once" do
  source = "From: a@b.c\r\nTo: support@example.com\r\nSubject: twice\r\nMessage-ID: <same@x>\r\n\r\nhi"
  first = Cybertrain::InboundEmail.create_and_extract_message_id!(source)
  second = Cybertrain::InboundEmail.create_and_extract_message_id!(source)
  refute first.duplicate?
  assert second.duplicate?
  assert_equal first.id, second.id
  assert_equal "same@x", first.message_id
end

test "the relay ingress: 404 without a password, 401, 415, then 204 and a queued job" do
  source = "From: c@d.e\r\nTo: support@example.com\r\nSubject: relayed\r\nMessage-ID: <relay@x>\r\n\r\nbody"
  Cybertrain.config.inbound_email_password = ""
  assert_equal 404, relay(source).status
  Cybertrain.config.inbound_email_password = "secret"
  assert_equal 401, relay(source, auth: "actionmailbox:wrong").status
  assert_equal 401, relay(source, auth: "").status
  assert_equal 405, relay("", verb: "GET").status
  assert_equal 415, relay(source, type: "text/plain").status
  assert_equal 204, relay(source).status
  rows = Cybertrain::DB.with { |c| c.execute("SELECT id, status FROM action_mailbox_inbound_emails WHERE message_id = 'relay@x'") }
  assert_equal 1, rows.size
  assert_equal 0, rows[0]["status"].to_i
  MAILBOX_LOG.clear
  queued = Cybertrain::DB.with { |c| c.execute("SELECT payload FROM cybertrain_jobs WHERE kind = 'cybertrain mailbox'") }
  assert_equal 1, queued.size
  assert_equal rows[0]["id"].to_i, Cybertrain::Cast.json_hash(queued[0]["payload"].to_s)["id"].to_i
  Cybertrain::Mailbox.route_id(rows[0]["id"].to_i)
  assert_equal ["support c@d.e: relayed", "support done"], MAILBOX_LOG
  assert_equal 204, relay(source).status
  assert_equal 1, Cybertrain::DB.with { |c| c.execute("SELECT id FROM action_mailbox_inbound_emails WHERE message_id = 'relay@x'") }.size
end

test "the scan refuses routing outside ApplicationMailbox and an unknown pattern" do
  out = Array.new(0) { Cybertrain::Gen::MailboxInfo.new("", "", "") }
  message = assert_raises("Cybertrain::Gen::MailboxScan::Error") do
    Cybertrain::Gen::MailboxScan.scan_file("x.rb", "class XMailbox < ApplicationMailbox\n  routing all: :x\nend\n", out)
  end
  assert_includes message, "routing belongs in ApplicationMailbox"
  message = assert_raises("Cybertrain::Gen::MailboxScan::Error") do
    Cybertrain::Gen::MailboxScan.scan_file("a.rb", "class ApplicationMailbox\n  routing ->(m) { true } => :x\nend\n", out)
  end
  assert_includes message, "a lambda or a method name is not supported yet"
  infos = Array.new(0) { Cybertrain::Gen::MailboxInfo.new("", "", "") }
  Cybertrain::Gen::MailboxScan.scan_file("a.rb", "class ApplicationMailbox\n  routing all: :ghost\nend\n", infos)
  message = assert_raises("Cybertrain::Gen::MailboxScan::Error") { Cybertrain::Gen::MailboxesEmitter.emit(infos) }
  assert_includes message, "no GhostMailbox"
end

Cybertrain::Test.run!
