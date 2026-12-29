require "cybertrain/test"
require "tmpdir"
require "fileutils"
require "stringio"
require "cybertrain/cli"
require "cybertrain/cli/generator_base"
require "cybertrain/generator"

# The names of the framework that the packages' generators call: those of
# cybertrain-authentication, cybertrain-agent, cybertrain-mailbox,
# cybertrain-hotwire and cybertrain-oauth, and what cybertrain-agent and
# cybertrain-mailbox add to `spin run gen` (docs/design.md D269). A name
# changed everywhere in this repository breaks a package that is released
# already, and no other test here would notice. So each is called by its name
# written out, with the arguments the packages give, and its result compared:
# a failure here means a new release of the packages, not a new expectation.
#
# Not here, because another test calls them so: record_file, record_migration,
# included? and GenerateResult.new (test/cli_source_edit.rb), insert_after_line
# and insert_before_line (the same), AgentTokenEdits.edit
# (test/cli_agent_token_edits.rb), Templates.add_requires
# (test/cli_generate_job.rb), enable_worker_role and Dialect.in_source
# (test/cli_new_mysql.rb), scaffold_setup_line?, next_version and timestamp
# (test/cli_scaffold.rb), Build.app_name (test/cli_build.rb),
# Dialect.entry_conflict (test/gen_dialect.rb), the methods of
# Generators::Base (cli_generator_gems.rb), Gen::Extension
# (test/gen_extension.rb), Inflector (test/inflector.rb), CallbackScan.running
# (test/gen_callback_scan.rb), and own_concerns and app_path
# (test/gen_concerns.rb). What a scan answers with (a controller's,
# a model's, a route's readers) is read by the gen of examples/blog, which has
# cybertrain-agent (script/gate).
CLI = Cybertrain::CLI
GEN = Cybertrain::Gen

# What a block prints.
def printed
  saved = $stdout
  $stdout = StringIO.new
  yield
  $stdout.string
ensure
  $stdout = saved
end

def app(files)
  Dir.mktmpdir("package-api") do |root|
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
    yield root
  end
end

test "CLI::Authentication: a change to make by hand, the include and the sign-in lines" do
  assert_equal "include Authentication", CLI::Authentication::INCLUDE_LINE
  assert_equal "sign_in_as users(:one)", CLI::Authentication::TEST_SIGN_IN_POST
  assert_equal "apply this diff by hand, or re-run with --force to overwrite the file", CLI::Authentication::MANUAL_NOTE
  diff = "--- a/config/routes.rb\n+++ b/config/routes.rb\n@@ -1 +1 @@\n-old\n+new\n"
  assert_equal "manual  config/routes.rb: do it\n#{diff}", CLI::Authentication.manual_change("config/routes.rb", "old\n", "new\n", "do it")
  assert_equal "manual  config/routes.rb: do it\nIMPORTANT: now\n#{diff}",
               CLI::Authentication.manual_change("config/routes.rb", "old\n", "new\n", "do it", "now")
  assert_equal "    # A user signed in through the form: the controller's actions need one.\n    sign_in_as users(:one)\n",
               CLI::Authentication.test_sign_in_lines
  # The files a generator removed, which it adds itself.
  result = CLI::Authentication::GenerateResult.new([], [], [], [])
  result.removed << "test/user_test.rb"
  assert_equal [[], [], [], ["test/user_test.rb"]], [result.created, result.forced, result.manual, result.removed]
end

test "CLI::AgentTokenEdits: the files, and the link" do
  user = "app/models/user.rb"
  concern = "app/controllers/concerns/authentication.rb"
  view = "app/views/accounts/edit.html.erb"
  assert_equal ["app/models/agent_token.rb", user, concern, view],
               [CLI::AgentTokenEdits::TOKEN_MODEL, CLI::AgentTokenEdits::USER_MODEL, CLI::AgentTokenEdits::CONCERN,
                CLI::AgentTokenEdits::ACCOUNT_VIEW]
  assert_equal [user, concern], CLI::AgentTokenEdits::REQUIRED_FILES
  assert_equal [user, concern, view, "app/controllers/accounts_controller.rb", "app/controllers/passwords_controller.rb",
                "lib/tasks/user.rake"], CLI::AgentTokenEdits::EDITED_FILES
  assert_equal "<p><%= link_to t(\".agent_tokens\"), account_agent_tokens_path %></p>", CLI::AgentTokenEdits::ACCOUNT_VIEW_LINK
end

test "CLI::SourceEdit and LineDiff: a text's lines" do
  assert_equal "  a\n\n    b\n", CLI::SourceEdit.indent("a\n\n  b\n")
  assert_equal "    a\n\n    b\n", CLI::SourceEdit.margin("a\n\nb\n", 4)
  assert_equal "a\n  x\n  y\nb\n", CLI::SourceEdit.splice("a\n  @MARK@\nb\n", "@MARK@", "  x\n  y\n")
  assert_equal "a\nb\n", CLI::SourceEdit.splice("a\n@MARK@\nb\n", "@MARK@", "")
  message = assert_raises("InvalidArgument") { CLI::SourceEdit.splice("a\n", "@MARK@", "") }
  assert_includes message, "no `@MARK@` in the template"
  assert_equal [2, 0, -1], ["a\nexit(1)\n", "exit(1)\n", "a\n  exit(1)\n"].map { |text| CLI::SourceEdit.line_start(text, "exit(") }
  assert_equal [2, 0], [CLI::SourceEdit.line_start_before("a\n  b\n", 4), CLI::SourceEdit.line_start_before("a\n", 0)]
  text = CLI::LineDiff.as_utf8((+"é\n").force_encoding("US-ASCII"))
  assert_equal ["é\n", Encoding::UTF_8], [text, text.encoding]
end

test "CLI::Scaffold: the routes' file and a migration's" do
  assert_equal "Cybertrain::Routes.draw do", CLI::Scaffold::DRAW_LINE
  # An application of either draw line: Rails' is answered where the file has it.
  assert_equal ["Cybertrain::Routes.draw do", "Rails.application.routes.draw do", ""],
               ["Cybertrain::Routes.draw do\nend\n", "Rails.application.routes.draw do\nend\n", ""].map { |text| CLI::Scaffold.draw_line(text) }
  assert_equal "20260101000000", CLI::Scaffold.leading_digits("20260101000000_create_users.rb")
  assert CLI::InvalidArgument < StandardError
  saved = ENV.fetch("CYBERTRAIN_TIMESTAMP", nil)
  ENV["CYBERTRAIN_TIMESTAMP"] = "20270101000000"
  app("config/routes.rb" => "Cybertrain::Routes.draw do\nend\n", "db/migrate/20260101000000_create_users.rb" => "") do |root|
    assert_equal "#{root}/config/routes.rb", CLI::Scaffold.require_routes!(root)
    assert_equal "db/migrate/20260101000000_create_users.rb", CLI::Scaffold.migration_file(root, "_create_users.rb")
    assert_equal "db/migrate/20270101000000_create_sessions.rb", CLI::Scaffold.migration_file(root, "_create_sessions.rb")
    File.write("#{root}/config/routes.rb", "")
    assert_includes assert_raises("InvalidArgument") { CLI::Scaffold.require_routes!(root) }, "has no `Rails.application.routes.draw do` line"
    File.delete("#{root}/config/routes.rb")
    assert_includes assert_raises("InvalidArgument") { CLI::Scaffold.require_routes!(root) }, "run this inside a cybertrain app"
  end
ensure
  ENV["CYBERTRAIN_TIMESTAMP"] = saved
end

test "CLI::Templates: a file written once, an edit of a template, the test helper" do
  assert_equal "test/support/session_test_helper.rb", CLI::Templates::SESSION_TEST_HELPER
  assert_equal "  # Helper methods used by all tests go here.", CLI::Templates::TEST_HELPER_MARKER
  assert_includes CLI::Templates.test_helper, "\n#{CLI::Templates::TEST_HELPER_MARKER}\nend\n"
  assert_equal "a \\1 c", CLI::Templates.swapped("a b c", "app/models/user.rb", [["b", "\\1"]])
  assert_includes assert_raises("ArgumentError") { CLI::Templates.swapped("a", "app/models/user.rb", [["b", "c"]]) }, "app/models/user.rb"
  app({}) do |root|
    out = printed do
      assert_equal %w[create identical exist], ["one\n", "one\n", "two\n"].map { |text| CLI::Templates.write(root, "test/a/b.rb", text) }
    end
    assert_equal "create test/a/b.rb\nidentical test/a/b.rb\nexist test/a/b.rb\n", out
    assert_equal "one\n", File.read("#{root}/test/a/b.rb")
  end
end

test "CLI::Importmap: a pin" do
  assert_equal "config/importmap.rb", CLI::Importmap::PATH
  assert_equal [true, true, false, false], ["pin \"turbo\"", "pin 'turbo', to: \"x\"", "pin \"turbo-rails\"", "# pin \"turbo\""].map { |line| CLI::Importmap.pins?(line, "turbo") }
  saved = ENV.fetch("CYBERTRAIN_IMPORTMAP_CDN", nil)
  app("config/importmap.rb" => "", "cdn/turbo@latest/package.json" => "{\n  \"name\": \"turbo\",\n  \"version\": \"8.0.0\"\n}\n",
      "cdn/turbo@8.0.0/+esm" => "export default 1;\n") do |root|
    ENV["CYBERTRAIN_IMPORTMAP_CDN"] = "file://#{root}/cdn"
    assert_equal "pin turbo 8.0.0\n", printed { assert_equal 0, CLI::Importmap.run(root, ["pin", "turbo"]) }
    assert_includes File.read("#{root}/config/importmap.rb"), "pin \"turbo\", to: \"file://#{root}/cdn/turbo@8.0.0/+esm\"\n"
  end
ensure
  ENV["CYBERTRAIN_IMPORTMAP_CDN"] = saved
end

test "Generators::Base: the application's directory" do
  generator = Class.new(Cybertrain::Generators::Base) { def generate = [root, args, force?] }
  assert_equal ["shop", ["x"], true], generator.new("shop", ["x"], force: true).generate
end

test "Gen's source readers" do
  text = GEN::SourceText
  app("app/b.rb" => "", "app/a/c.rb" => "", "app/note.txt" => "") do |root|
    assert_equal ["#{root}/app/a/c.rb", "#{root}/app/b.rb"], text.ruby_files("#{root}/app")
    assert_equal [], text.ruby_files("#{root}/none")
  end
  assert_equal 4, text.indent_of("    a\n")
  assert_equal [true, true, false, false], ["a", "_", "?", ""].map { |ch| text.word_char?(ch) }
  assert_equal "f \"   \", b", text.blank_quoted("f \"a:1\", b")
  assert_equal 6, text.matching_close("[a[1]b] c]", "[", "]")
  assert_equal [true, true, false], ["class A", "module B", "def c"].map { |line| text.opens_block?(line) }
  assert_equal [true, false], ["class A < B; end", "class A < B"].map { |line| text.one_line_block?(line) }

  source = "# a note\nclass A < B\n  x \"end\"\nend\nclass C::D; end\n"
  view = GEN::SourceView.of("app/a.rb", source)
  assert_equal source, view.view_source
  assert_equal [5, "class A < B", 2], [view.codes.size, view.codes[1].to_s.strip, view.origin_of(2)]
  assert_equal [["A", 2, 4], ["C::D", 5, 5]], GEN::Unread.class_spans(view).map { |span| [span.span_name, span.span_first, span.span_last] }
  assert_equal ["routing", ""], ["routing all: :inbox", "routing = 1"].map { |code| GEN::Unread.macro_at(code, ["routing"]) }
  assert_equal ["routing", ""], ["x; routing all: :inbox", "x"].map { |code| GEN::Unread.hidden_macro(code, ["routing"], true) }
  assert_equal "gen reads routing only at the start of a line of its own in the class body", GEN::Unread.hidden_text("routing")
end

test "Gen's controller, concern and model scans" do
  assert_equal "def a", "private def a".sub(GEN::ControllerScan::VISIBILITY, "")
  assert_equal "a?", "def a?(b)".match(GEN::ControllerScan::DEF_NAME)[1]
  lines = ["  def a = 1", "  def b", "  end"]
  assert_equal [true, false], [1, 2].map { |number| GEN::ControllerScan.one_line_def?(lines, number) }
  assert "  class_methods do".match?(GEN::ConcernScan::CLASS_METHODS_OPEN)
  assert_equal 3, GEN::ConcernScan.skip_block(["  included do", "    a", "  end", "end"], 1, 2)
  app("app/controllers/posts_controller.rb" => "class PostsController < Cybertrain::Controller\nend\n") do |root|
    infos = GEN::ControllerScan.scan_dir("#{root}/app/controllers")
    assert_equal "PostsController", GEN::ConcernScan.controller_named(infos, "PostsController").class_name
    assert GEN::ConcernScan.controller_named(infos, "UsersController").nil?
  end
  assert_equal [":a", "b: [1, 2]"], GEN::ModelScan.call_parts(":a, b: [1, 2]", "")

  column = ->(type, default) { Cybertrain::Schema::Column.new("c", type, false, default, 0) }
  assert_equal ["3", "nil"], [GEN::ModelsEmitter.initial_value(column.(:integer, "3")), GEN::ModelsEmitter.initial_value(column.(:datetime, nil))]
  assert_equal ["true", ""], [GEN::ModelsEmitter.default_literal(column.(:boolean, "1")), GEN::ModelsEmitter.default_literal(column.(:integer, nil))]
  assert_equal [true, false], ["-1", "1.5"].map { |value| GEN::ModelsEmitter.integer_text?(value) }
  assert_equal [true, false], ["1.5", "1"].map { |value| GEN::ModelsEmitter.float_text?(value) }
  none = GEN::AssociationPlan.new(:none, "", "", "", "", false, false, :none, false, false, "", false, [])
  assert_equal [:none, "", :none, false], [none.kind, none.name, none.dependent, none.through?]
  refute GEN::CollectionEmitter.writable_through?(none)
end

# cybertrain-agent asks which nested attributes are a has_many's before gen has
# read the models.
test "Gen's validated models of an application, read as gen reads them" do
  Cybertrain::Schema.reset!
  assert Cybertrain::Schema.current.nil?
  Cybertrain::Schema.define do |s|
    s.create_table("posts") { |t| t.string "title" }
    s.create_table("comments") { |t| t.integer "post_id" }
  end
  schema = Cybertrain::Schema.current
  app("app/models/post.rb" => "class Post < Cybertrain::Model\n  has_many :comments\n  accepts_nested_attributes_for :comments\nend\n",
      "app/models/comment.rb" => "class Comment < Cybertrain::Model\n  belongs_to :post\nend\n",
      "db/schema.rb" => "create_table \"posts\"\ncreate_table \"comments\"\n") do |root|
    places = GEN::SchemaPlaces.in_app(root)
    assert_equal "db/schema.rb:2: ", places.at("comments", "")
    models = GEN::ModelValidation.validate_all(schema, GEN::ModelScan.scan_dir("#{root}/app/models"), places)
    assert_equal %w[Comment Post], models.map(&:model)
    assert_equal [[:has_many, "comments"]], models[1].plans.map { |plan| [plan.kind, plan.name] }
  end
  assert_equal "", GEN::ValidatedModel.placeholder.model
  assert_equal ["a: \"b, c\"", "d"], GEN::ModelScan.call_parts("a: \"b, c\", d", "", "a: \"    \", d")
ensure
  Cybertrain::Schema.reset!
end

Cybertrain::Test.run!
