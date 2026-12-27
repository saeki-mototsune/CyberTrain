require "tmpdir"
require "cybertrain/test"
require "cybertrain/generator"
require_relative "support/file_tree"

# What gen/tests.rb requires of the framework (Gen::TestRequires,
# docs/design.md D219): the lines of bin/NAME.rb, then cybertrain/test_help
# and the helpers of the subsystems the application loads; and the refusal
# of a test that uses a helper of one it does not. Text only:
# CRuby-portable. test/features_test_help.rb and features_test_mailer.rb
# compile such programs.

ROOTS = Array.new(0) { "" }
at_exit { ROOTS.each { |root| FileTree.remove(root) if File.directory?(root) } }

def app_with(files)
  root = Dir.mktmpdir("cybertrain-gen-test-requires")
  ROOTS << root
  File.write("#{root}/spin.toml", "[package]\nname = \"shop\"\nversion = \"0.1.0\"\n")
  files.each do |rel, text|
    FileTree.make_dirs(File.dirname("#{root}/#{rel}"))
    File.write("#{root}/#{rel}", text)
  end
  root
end

# The `require "..."` lines the program holds, in order, on one line.
def required_by(root, adapter = "sqlite")
  files = Cybertrain::Gen::TestScan.scan(root)
  src = Cybertrain::Gen::TestsEmitter.emit(root, files, false, Cybertrain::Gen::Dialect.for(adapter))
  out = Array.new(0) { "" }
  src.each_line { |line| out << line.strip.delete_prefix("require \"").delete_suffix("\"") if line.start_with?("require \"") }
  out.join(" ")
end

def refusal_of(root)
  Cybertrain::Gen::TestsEmitter.refusal(root, Cybertrain::Gen::TestScan.scan(root))
end

CORE = "require \"cybertrain/core\"\n"

test "an application on the core alone: no subsystem and no helper of one" do
  root = app_with("bin/shop.rb" => "# The framework.\n#{CORE}# require \"cybertrain/jobs\"\nrequire_relative \"../gen/app\"\n")
  assert_equal "cybertrain/core cybertrain/test_help cybertrain/test/bundle", required_by(root)
  root = app_with("bin/shop.rb" => "require \"cybertrain/core/mysql\"\n")
  assert_equal "cybertrain/core/mysql cybertrain/test_help cybertrain/test/bundle_mysql", required_by(root, "mysql")
end

test "the subsystem lines are bin/NAME.rb's, in its order, with their helpers" do
  bin = "#{CORE}require 'cybertrain/streams'\nrequire(\"cybertrain/cache\")\nrequire \"json\"\nrequire \"cybertrain/net/tls\" # https\n"
  assert_equal "cybertrain/core cybertrain/streams cybertrain/cache cybertrain/net/tls " \
               "cybertrain/test_help cybertrain/test_help/streams cybertrain/test/bundle", required_by(app_with("bin/shop.rb" => bin))
  assert_equal "cybertrain/core cybertrain/mailer cybertrain/test_help cybertrain/test_help/mailer cybertrain/test/bundle",
               required_by(app_with("bin/shop.rb" => "#{CORE}require \"cybertrain/mailer\"\n"))
  # mailer/later loads the mailer and jobs besides.
  assert_equal "cybertrain/core cybertrain/mailer/later cybertrain/test_help cybertrain/test_help/jobs " \
               "cybertrain/test_help/mailer cybertrain/test_help/mailer/later cybertrain/test/bundle",
               required_by(app_with("bin/shop.rb" => "#{CORE}require \"cybertrain/mailer/later\"\n"))
  assert_equal "cybertrain/core cybertrain/rate_limit cybertrain/telemetry cybertrain/test_help cybertrain/test_help/rate_limit " \
               "cybertrain/test_help/telemetry cybertrain/test/bundle",
               required_by(app_with("bin/shop.rb" => "#{CORE}require \"cybertrain/rate_limit\"\nrequire \"cybertrain/telemetry\"\n"))
end

test "the whole framework, or no entry gen can read, loads every helper" do
  whole = "cybertrain cybertrain/test_help cybertrain/test_help/all cybertrain/test/bundle"
  assert_equal whole, required_by(app_with("bin/shop.rb" => "require \"cybertrain\"\n"))
  assert_equal "cybertrain/mysql cybertrain/test_help cybertrain/test_help/all cybertrain/test/bundle_mysql",
               required_by(app_with("bin/shop.rb" => "require \"cybertrain/mysql\"\n"), "mysql")
  assert_equal whole, required_by(app_with("config/app.rb" => ""))
  assert_equal whole, required_by(app_with("bin/shop.rb" => "require_relative \"../config/requires\"\n"))
  # A package's subsystem beside it brings its own helpers.
  assert_equal "cybertrain cybertrain/streams cybertrain/test_help cybertrain/test_help/all cybertrain/test_help/streams " \
               "cybertrain/test/bundle",
               required_by(app_with("bin/shop.rb" => "require \"cybertrain\"\nrequire \"cybertrain/streams\"\n"))
  assert_equal "cybertrain/mysql cybertrain/streams cybertrain/test_help cybertrain/test_help/all cybertrain/test_help/streams " \
               "cybertrain/test/bundle_mysql",
               required_by(app_with("bin/shop.rb" => "require \"cybertrain/mysql\"\nrequire \"cybertrain/streams\"\n"), "mysql")
  # A require in a heredoc is text.
  assert_equal whole, required_by(app_with("bin/shop.rb" => "HELP = <<~TEXT\n  require \"cybertrain/core\"\nTEXT\n"))
end

test "what gen/app.rb requires itself counts: a mailer class, and what a line loads besides" do
  mailer = "class NewsMailer < Cybertrain::Mailer::Base\n  def news\n    mail(to: \"a@example.com\", subject: \"x\")\n  end\nend\n"
  root = app_with("bin/shop.rb" => CORE, "app/mailers/news_mailer.rb" => mailer,
                  "test/news_test.rb" => "class NewsTest < ActionMailer::TestCase\n  test \"a\" do\n    assert_no_emails\n  end\nend\n")
  assert_equal ["mailer"], Cybertrain::Gen::TestRequires.loaded_names(root, ["cybertrain/core"])
  assert_equal "", refusal_of(root)
  assert_equal ["mailbox", "jobs", "mailer", "mailer/later"], Cybertrain::FeatureCatalog.loaded_by("cybertrain/mailbox")
end

# Stands for the package cybertrain-mailbox's, for the application at
# mail_root: what gen/app.rb requires for its mailboxes.
class GenTestRequiresMailbox < Cybertrain::Gen::Extension
  attr_accessor :mail_root

  def initialize
    @mail_root = ""
  end

  def extension_name = "mailbox"

  def extension_requires(root)
    out = Array.new(0) { "" }
    out << "cybertrain/mailbox" if root == @mail_root
    out
  end
end

test "a mailbox brings the helpers of jobs, mail and deliver_later, by gen/app.rb's require or bin/NAME.rb's" do
  helpers = "cybertrain/test_help cybertrain/test_help/jobs cybertrain/test_help/mailer cybertrain/test_help/mailer/later " \
            "cybertrain/test/bundle"
  uses = "class XTest < ActiveSupport::TestCase\n  test \"x\" do\n    perform_enqueued_jobs { assert_enqueued_emails(1) { y } }\n" \
         "    assert_emails 1\n  end\nend\n"
  root = app_with("bin/shop.rb" => CORE, "test/x_test.rb" => uses)
  assert_includes refusal_of(root), "perform_enqueued_jobs needs require \"cybertrain/jobs\""
  extension = GenTestRequiresMailbox.new
  extension.mail_root = root
  assert Cybertrain::Gen::Extensions.register_extension(extension)
  assert_equal "", refusal_of(root)
  assert_equal "cybertrain/core #{helpers}", required_by(root)
  lined = app_with("bin/shop.rb" => "#{CORE}require \"cybertrain/mailbox\"\n", "test/x_test.rb" => uses)
  assert_equal "", refusal_of(lined)
  assert_equal "cybertrain/core cybertrain/mailbox #{helpers}", required_by(lined)
end

def core_test(body, bin = CORE)
  app_with("bin/shop.rb" => bin, "test/x_test.rb" => "class XTest < ActiveSupport::TestCase\n  test \"x\" do\n    #{body}\n  end\nend\n")
end

test "a helper without its subsystem is refused with the file, the line and the require" do
  assert_equal "test/x_test.rb:3: perform_enqueued_jobs needs require \"cybertrain/jobs\" in bin/shop.rb",
               refusal_of(core_test("perform_enqueued_jobs { x }"))
  assert_equal "test/x_test.rb:3: assert_emails needs require \"cybertrain/mailer\" in bin/shop.rb", refusal_of(core_test("assert_emails(1) { x }"))
  assert_equal "test/x_test.rb:3: assert_enqueued_emails needs require \"cybertrain/mailer/later\" in bin/shop.rb",
               refusal_of(core_test("assert_enqueued_emails 1"))
  # The streams are a package's, which the whole framework does not load.
  [CORE, "require \"cybertrain\"\n"].each do |bin|
    assert_equal "test/x_test.rb:3: assert_turbo_stream needs require \"cybertrain/streams\" in bin/shop.rb, from the package " \
                 "cybertrain-hotwire (#{Cybertrain::FeatureCatalog.add_command("cybertrain-hotwire")})",
                 refusal_of(core_test("assert_turbo_stream action: \"append\", target: \"x\"", bin))
  end
  helped = core_test("assert_broadcasts(\"x\", 1) { y }", "require \"cybertrain\"\n")
  File.write("#{helped}/test/test_helper.rb", "require \"cybertrain/test_help/all\"\n")
  assert_includes refusal_of(helped), "assert_broadcasts needs require \"cybertrain/streams\""
  File.write("#{helped}/test/test_helper.rb", "require \"cybertrain/test_help/streams\"\n")
  assert_equal "", refusal_of(helped)
  assert_equal "test/x_test.rb:3: TelemetryReceiver needs require \"cybertrain/telemetry\" in bin/shop.rb",
               refusal_of(core_test("Cybertrain::Test::TelemetryReceiver.new"))
  root = app_with("bin/shop.rb" => CORE, "test/m_test.rb" => "class MTest < ActionMailer::TestCase\nend\n")
  assert_equal "test/m_test.rb:1: ActionMailer::TestCase needs require \"cybertrain/mailer\" in bin/shop.rb", refusal_of(root)
  # The refused program, as the bundle's other refusals.
  assert_includes Cybertrain::Gen::TestsEmitter.emit(root, Cybertrain::Gen::TestScan.scan(root), false),
                  "abort(\"test/m_test.rb:1: ActionMailer::TestCase needs require \\\"cybertrain/mailer\\\" in bin/shop.rb\")\n"
end

test "with no entry in bin/NAME.rb, a package's line counts in it and in the files it loads" do
  program = "cybertrain cybertrain/streams cybertrain/test_help cybertrain/test_help/all cybertrain/test_help/streams cybertrain/test/bundle"
  elsewhere = "require_relative \"../config/requires\"\n"
  lines = "require \"cybertrain\"\nrequire \"cybertrain/streams\"\nrequire \"cybertrain/net/tls\"\n"
  uses = "class XTest < ActiveSupport::TestCase\n  test \"x\" do\n    assert_broadcasts(\"x\", 1) { y }\n  end\nend\n"
  # As `cybertrain update` leaves the file; through a second one; and in bin/NAME.rb.
  [{ "bin/shop.rb" => elsewhere, "config/requires.rb" => lines },
   { "bin/shop.rb" => elsewhere, "config/requires.rb" => "require_relative \"framework\"\n", "config/framework.rb" => lines },
   { "bin/shop.rb" => "#{elsewhere}require \"cybertrain/streams\"\n" }].each do |files|
    root = app_with(files.merge("test/x_test.rb" => uses))
    assert_equal "", refusal_of(root)
    assert_equal program, required_by(root)
  end
  # A line below gen/ is not read: what is there differs before and after gen.
  # Nor is a file that only gen/ loads.
  [{ "gen/app.rb" => lines }, { "gen/app.rb" => "require_relative \"../app/models/post\"\n", "app/models/post.rb" => lines }].each do |files|
    root = app_with(files.merge("bin/shop.rb" => "require_relative \"../gen/app\"\n"))
    assert_equal "cybertrain cybertrain/test_help cybertrain/test_help/all cybertrain/test/bundle", required_by(root)
  end
end

test "with no entry in bin/NAME.rb and no line of the package's, its helper is refused" do
  needs = "needs require \"cybertrain/streams\" in bin/shop.rb, from the package cybertrain-hotwire " \
          "(#{Cybertrain::FeatureCatalog.add_command("cybertrain-hotwire")})"
  elsewhere = "require_relative \"../config/requires\"\n"
  root = core_test("assert_broadcasts(\"x\", 1) { y }", elsewhere)
  assert_equal "test/x_test.rb:3: assert_broadcasts #{needs}", refusal_of(root)
  File.write("#{root}/test/test_helper.rb", "require \"cybertrain/test_help/streams\"\n")
  assert_equal "", refusal_of(root)
  root = core_test("assert_no_broadcasts \"x\"", elsewhere)
  File.delete("#{root}/bin/shop.rb")
  assert_equal "test/x_test.rb:3: assert_no_broadcasts #{needs}", refusal_of(root)
  # The framework's own come with the whole of it.
  assert_equal "", refusal_of(core_test("assert_emails(1) { x }", elsewhere))
end

test "a string, a comment, another receiver, a longer name, the tests' own definition or require is no refusal" do
  assert_equal "", refusal_of(core_test("assert_includes text, \"assert_emails\" # assert_emails"))
  assert_equal "", refusal_of(core_test("mail.assert_emails; assert_emails_sent; send_to(assert_emails: 1)"))
  root = core_test("assert_emails 1")
  FileTree.make_dirs("#{root}/test/support")
  File.write("#{root}/test/support/mail.rb", "def assert_emails(n) = nil\n")
  assert_equal "", refusal_of(root)
  File.write("#{root}/test/support/mail.rb", "require \"cybertrain/test/mail\"\n")
  assert_equal "", refusal_of(root)
  # With the line, or with nothing to read it from.
  root = core_test("assert_emails 1")
  File.write("#{root}/bin/shop.rb", "#{CORE}require \"cybertrain/mailer\"\n")
  assert_equal "", refusal_of(root)
  File.delete("#{root}/bin/shop.rb")
  assert_equal "", refusal_of(root)
end

Cybertrain::Test.run!
