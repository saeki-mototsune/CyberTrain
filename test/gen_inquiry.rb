require "tmpdir"
require "cybertrain/test"
require "cybertrain/core_ext"
require "cybertrain/generator/inquiry_emitter"
require "cybertrain/generator/runner"
require_relative "support/file_tree"
require_relative "fixtures/inquiry_app/gen/inquiry"
require_relative "fixtures/inquiry_app/app/models/account"

# gen/inquiry.rb (docs/design.md D286): the questions gen reads, the methods
# it writes for them and what they answer.
INQUIRY_APP = "test/fixtures/inquiry_app"
TMP = Dir.mktmpdir("cybertrain-gen-inquiry")

at_exit { FileTree.remove(TMP) }

def called_in?(text)
  File.write("#{TMP}/app/a.rb", text)
  Cybertrain::Gen::InquiryEmitter.called?(TMP)
end

test "the questions of an application and its templates, and the file it has" do
  names = Cybertrain::Gen::InquiryEmitter.scan(INQUIRY_APP)
  assert_equal %w[admin editor guest moderator], names
  assert_equal File.read("#{INQUIRY_APP}/gen/inquiry.rb"), Cybertrain::Gen::InquiryEmitter.emit(names)
end

test "an inquirer answers them, and is a String otherwise" do
  assert Account.new("admin").admin?
  refute Account.new("editor").admin?
  assert_equal "is an editor", Account.new("editor").text
  assert Account.new("").none?
  refute Account.new("admin").none?
  role = "admin".inquiry
  assert_equal "admin!", "#{role}!"
  assert role.respond_to?(:admin?)
  refute "admin".respond_to?(:admin?)
end

test "what counts as a call of inquiry" do
  Dir.mkdir("#{TMP}/app")
  assert called_in?("a.inquiry.b?\n")
  assert called_in?("a&.inquiry\n")
  assert called_in?("a.map(&:inquiry)\n")
  refute called_in?("def inquiry = 1\nInquiry.new\na.inquiry_text\n")
end

test "gen writes the file while inquiry is called, and gen/app.rb loads it" do
  root = "#{TMP}/app"
  Cybertrain::Gen::SourceText.make_dirs("#{root}/lib")
  File.write("#{root}/lib/a.rb", "def a(x) = x.inquiry\n")
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  assert File.read("#{root}/gen/inquiry.rb").include?("class StringInquirer\n  end\n")
  assert File.read("#{root}/gen/app.rb").include?("require_relative \"inquiry\"\n")
  File.write("#{root}/lib/a.rb", "def a(x) = x.admin?\n")
  assert_equal 1, Cybertrain::Gen::Runner.run(root, ["--check"])
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  refute File.exist?("#{root}/gen/inquiry.rb")
  refute File.read("#{root}/gen/app.rb").include?("require_relative \"inquiry\"\n")
end

Cybertrain::Test.run!
