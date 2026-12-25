require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require "cybertrain/generator/runner"
require_relative "support/file_tree"

# `cybertrain generate action_mailbox` and `generate mailbox NAME`
# (docs/design.md D170), then gen: gen/mailboxes.rb and the manifest.
ENV["CYBERTRAIN_TIMESTAMP"] = "20260925120000"
# cybertrain-test: standalone -- it runs the generator with no schema loaded, and a bundled fixture's db/schema.rb adds models to what gen writes (D143)
TMP = Dir.mktmpdir("cybertrain-cli-generate-action-mailbox")
Dir.chdir(TMP)

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

Cybertrain::CLI::NewApp.create("shop", "{ path = \"../cybertrain\" }")

def generate(args)
  Dir.chdir("shop") { Cybertrain::CLI.run(["generate"] + args) }
end

test "generate action_mailbox writes Rails' table and ApplicationMailbox" do
  assert_equal 0, generate(["action_mailbox"])
  migrations = Dir.glob("shop/db/migrate/*_create_action_mailbox_tables.rb")
  assert_equal 1, migrations.size
  source = File.read(migrations[0])
  assert_includes source, "create_table :action_mailbox_inbound_emails do |t|"
  assert_includes source, "name: \"index_action_mailbox_inbound_emails_uniqueness\""
  assert File.read("shop/app/mailboxes/application_mailbox.rb").start_with?(
    "class ApplicationMailbox < Cybertrain::Mailbox::Base\n"
  )
  assert_equal 0, generate(["action_mailbox"])
  assert_equal 1, Dir.glob("shop/db/migrate/*_create_action_mailbox_tables.rb").size
end

test "generate mailbox writes a class; a bad name is refused" do
  assert_equal 0, generate(["mailbox", "bug_report"])
  assert File.read("shop/app/mailboxes/bug_report_mailbox.rb").start_with?(
    "class BugReportMailbox < ApplicationMailbox\n  def process\n"
  )
  assert_equal 1, generate(["mailbox", "Bad-Name"])
  assert_equal 1, generate(["mailbox"])
end

test "gen writes gen/mailboxes.rb and loads the mailboxes after ApplicationMailbox" do
  File.write("shop/app/mailboxes/application_mailbox.rb",
             "class ApplicationMailbox < Cybertrain::Mailbox::Base\n  routing all: :bug_report\nend\n")
  assert_equal 0, Dir.chdir("shop") { Cybertrain::Gen::Runner.run(".", []) }
  mailboxes = File.read("shop/gen/mailboxes.rb")
  assert_includes mailboxes, "when \"bug_report\" then BugReportMailbox.new(inbound).perform_processing"
  app = File.read("shop/gen/app.rb")
  assert_includes app, "require \"cybertrain/mailbox\"\n"
  first = app.index("require_relative \"../app/mailboxes/application_mailbox\"").to_i
  assert first > 0
  assert app.index("require_relative \"../app/mailboxes/bug_report_mailbox\"").to_i > first
  assert app.index("require_relative \"mailboxes\"").to_i > first
end
Cybertrain::Test.run!
