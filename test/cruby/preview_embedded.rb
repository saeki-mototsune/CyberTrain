require "cybertrain/test"
require "cybertrain/preview/embedded"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# Cybertrain::Preview::Embedded: an application loaded and booted in a process
# that has Rails' constants and core class methods. What it does to a process
# is looked at in processes of their own (support/embedded_world.rb), on a
# copy of examples/blog with a few files added.

EmbeddedLoader = Cybertrain::Preview::Embedded
FRAMEWORK = File.expand_path("../..", __dir__)
PACKAGES = [FRAMEWORK] + $LOAD_PATH.map(&:to_s).select { |dir| Dir.glob("spinel-*.rb", base: dir).any? }

ADDED = {
  "public/hello.txt" => "hello from public\n",
  "app/controllers/admin/application_controller.rb" => <<~RUBY,
    module Admin
      class ApplicationController < ::ApplicationController
        def self.section = "admin section"
      end
    end
  RUBY
  "app/controllers/admin/reports_controller.rb" => <<~RUBY,
    module Admin
      class ReportsController < ApplicationController
        skip_before_action :require_authentication

        def index
          render plain: "\#{self.class.superclass.section} at \#{controller_path}"
        end
      end
    end
  RUBY
  "app/controllers/extensions_controller.rb" => <<~RUBY,
    class ExtensionsController < ApplicationController
      skip_before_action :require_authentication

      def index
        day = Time.utc(2026, 1, 2, 3)
        zone = Time.zone.class
        render plain: "\#{1.day} \#{2.weeks} \#{zone} \#{day.beginning_of_day.hour} \#{Date.current.class} \#{6.doubled}"
      end
    end
  RUBY
  "app/views/application/where.html.erb" => "<p>the application's own template</p>\n",
  "lib/probe.rb" => <<~RUBY
    # frozen_string_literal: true

    class Integer
      def doubled = self * 2
    end

    module Probe
      def self.fail_here
        "frozen" << "!" if false
        raise "on line eleven"
      end
    end
  RUBY
}.freeze

def with_blog
  Dir.mktmpdir("preview-embedded") do |dir|
    dir = File.realpath(dir)
    rails = File.join(dir, "rails")
    root = File.join(rails, "app/ctrain")
    FileUtils.mkdir_p(root)
    %w[app bin config db gen lib public test vendor spin.toml].each do |name|
      FileUtils.cp_r(File.join(FRAMEWORK, "examples/blog", name), root)
    end
    FileUtils.mkdir_p(File.join(root, "storage"))
    yield root, rails
  end
end

def add_files(root)
  ADDED.each do |path, text|
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.write(File.join(root, path), text)
  end
  routes = File.join(root, "config/routes.rb")
  text = File.read(routes).sub("Cybertrain::Routes.draw do\n", <<~RUBY)
    Cybertrain::Routes.draw do
      get "/where", to: "application#where"
      get "/extensions", to: "extensions#index"
  RUBY
  File.write(routes, text.sub("|admin|\n", "|admin|\n    admin.resources :reports, only: [:index]\n"))
  controller = File.join(root, "app/controllers/application_controller.rb")
  text = File.read(controller).sub("  private\n", "  def where\n  end\n\n  private\n")
  File.write(controller, text.sub("  include Authentication\n", "\\0  allow_unauthenticated_access only: [:where]\n"))
  config = File.join(root, "config/app.rb")
  File.write(config, "#{File.read(config)}\nrequire_relative \"../lib/probe\"\n")
end

def world(scenario, root, rails)
  program = File.join(__dir__, "support/embedded_world.rb")
  env = { "RUBYOPT" => nil, "CYBERTRAIN_ENV" => nil, "CYBERTRAIN_DATABASE" => nil, "CYBERTRAIN_TEST_DATABASE" => nil }
  out, status = Open3.capture2e(env, RbConfig.ruby, "-E", "UTF-8", program, scenario, root, *PACKAGES, chdir: rails)
  raise "the #{scenario} process failed:\n#{out}" unless status.success?

  JSON.parse(out.lines.last)
end

def rewrite(text, nested = [])
  renamed = { I18n: :CybertrainI18n, ApplicationController: :CybertrainApplicationController }
  EmbeddedLoader::Source.new(renamed, nested).rewrite(text)
          .gsub("::Cybertrain::Preview::Embedded::", "E::")
end

USING = "using E::CoreExtensions; ".freeze

test "an application runs beside Rails on a test database of its own" do
  with_blog do |root, rails|
    assert EmbeddedLoader.gen_current?(root), "the blog's gen/ is committed fresh"
    add_files(root)
    assert !EmbeddedLoader.gen_current?(root), "gen/ is stale after the files were added"
    EmbeddedLoader.generate!(root)
    assert EmbeddedLoader.gen_current?(root), "gen/ is fresh after generate!"
    constants = EmbeddedLoader.application_constants(root)
    %w[Admin ApplicationController Article Gen PasswordsMailer Probe].each { |name| assert_includes constants, name }
    %w[Integer ArticleTest ReportsController].each { |name| assert !constants.include?(name), name }

    seen = world("own", root, rails)

    # The process is as it was.
    assert_equal [true, true, true], seen.values_at("env_unchanged", "pwd_unchanged", "verbose_unchanged")
    assert_equal ["app"], seen["left_in_directory"]
    assert_equal ["rails x", "Object", "Object"], seen.values_at("i18n", "test_case", "application_controller")
    assert_equal ["rails day", "rails zone", "rails morning", "rails 0.15e1"],
                 seen.values_at("day", "zone", "morning", "decimal")
    assert seen["time_now"], "Time.now is Ruby's"
    # Ruby's own Time.iso8601 keeps the offset; the framework's answers UTC.
    assert_equal 32_400, seen["iso8601"]
    assert_equal [false] * 5, seen["left_behind"]
    # Another load_iseq gets the files that are not CyberTrain's.
    assert_equal [true, true], seen["other_hook"]

    # The application, its constants renamed.
    assert_equal ["CybertrainApplicationController", "Cybertrain::Controller", "ApplicationController", true], seen["base"]
    assert_equal ["Admin::CybertrainApplicationController", "Admin::ApplicationController", true], seen["nested"]
    assert_equal 200, seen["index"][0]
    assert_includes seen["index"][1], "Beside Rails"
    assert_equal [200, "admin section at admin/reports"], seen["report"]
    assert_equal 200, seen["where"][0]
    assert_includes seen["where"][1], "the application's own template"
    assert_equal [200, "86400 1209600 Cybertrain::TimeZone 0 Date 12"], seen["extensions"]
    assert_match(%r{\A#{Regexp.escape(root)}/lib/probe\.rb:10:}, seen["backtrace"])

    # Its files, from another directory.
    assert_equal [200, "hello from public\n"], seen["public"]
    assert_equal [200, true], seen["cover"]
    assert_equal 1, seen["covers_on_disk"]
    assert_equal "#{root}/storage/test.sqlite3", seen["paths"]["database_path"]
    seen["paths"].each { |name, path| assert path.empty? || path.start_with?("#{root}/"), "#{name}: #{path}" }

    assert_equal [true, false], seen["application_file"]
    assert_equal [true, [0, 0]], seen.values_at("same_app", "cleaned")
    assert_equal ["Cybertrain::Preview::Embedded::Error: load the application before boot",
                  "ArgumentError: #{root} is loaded in this process; it cannot have #{rails} too",
                  "ArgumentError: the application is booted with database: :own"], seen["refusals"]
  end
end

test "a shared database is used as it is, and only in the test environment" do
  with_blog do |root, rails|
    add_files(root)
    EmbeddedLoader.generate!(root)
    # The database Rails has: its rows, and a migration it has not run is no
    # reason to run it.
    world("own", root, rails)
    shared = File.join(root, "storage/rails_test.sqlite3")
    script = <<~RUBY
      require "cybertrain/preview"
      require "cybertrain"
      db = Cybertrain::DB::Connection.new(ARGV[0])
      db.execute("INSERT INTO articles (title, body, created_at, updated_at) VALUES ('Rails wrote this', 'a long body', '2026-01-01 00:00:00', '2026-01-01 00:00:00')")
      db.execute("INSERT INTO users (email_address, password_digest, created_at, updated_at) VALUES ('a@example.com', 'x', '2026-01-01 00:00:00', '2026-01-01 00:00:00')")
      db.execute("DELETE FROM schema_migrations WHERE version = '20261112174320'")
      db.close
    RUBY
    refused = world("shared_missing", root, rails)["refusals"].last
    assert_equal "Cybertrain::Test::Bundle::Refused: the shared test database storage/rails_test.sqlite3 does not " \
                 "exist: create it first", refused
    assert !File.exist?(shared), "a refused boot creates nothing"
    FileUtils.mv(File.join(root, "storage/test.sqlite3"), shared)
    out, status = Open3.capture2e(RbConfig.ruby, "-E", "UTF-8", *PACKAGES.map { |dir| "-I#{dir}" }, "-e", script, shared, chdir: root)
    assert status.success?, out

    refused = world("shared_development", root, rails)["refusals"].last
    assert_equal "Cybertrain::Test::Bundle::Refused: the shared test database needs CYBERTRAIN_ENV=test, not development",
                 refused
    seen = world("shared", root, rails)
    assert_equal ["Rails wrote this", "Beside Rails", "With a cover"], seen["titles"]
    # The articles are gone; the table it was told to keep has its row.
    assert_equal [0, 1], seen["cleaned"]
  end
end

test "a load_iseq that answers before the loader's is an error that says so" do
  with_blog do |root, rails|
    refused = world("hidden_hook", root, rails)["refusals"].last
    assert refused.start_with?("Cybertrain::Preview::Embedded::Error: RubyVM::InstructionSequence.load_iseq of "), refused
    assert refused.end_with?("load CyberTrain after it"), refused
  end
end

test "a renamed constant is renamed wherever it is written, on its own line" do
  assert_equal "# frozen_string_literal: true\n\n#{USING}CybertrainI18n.t(:a)\n::CybertrainI18n.t(:b)\n",
               rewrite("# frozen_string_literal: true\n\nI18n.t(:a)\n::I18n.t(:b)\n")
  assert_equal "#{USING}defined?(CybertrainI18n::Error)", rewrite("defined?(I18n::Error)")
  assert_equal "#{USING}CybertrainI18n = 1; CybertrainI18n ||= 2; CybertrainI18n, @a = 3",
               rewrite("I18n = 1; I18n ||= 2; I18n, @a = 3")
  assert_equal "#{USING}f(I18n: CybertrainI18n)", rewrite("f(I18n:)")
  assert_equal "#{USING}\"é \#{CybertrainI18n.t(:a)} I18n\"; :I18n", rewrite("\"é \#{I18n.t(:a)} I18n\"; :I18n")
end

test "a class with a renamed name keeps answering the original one" do
  assert_equal "#{USING}class CybertrainApplicationController < A; extend E::OriginalName;; end",
               rewrite("class ApplicationController < A; end")
  assert_equal "#{USING}module CybertrainI18n; extend E::OriginalName;\n  class E < A; extend E::OriginalName;\n  end\nend",
               rewrite("module I18n\n  class E < A\n  end\nend")
end

test "a constant of the same name in a module is renamed with it; a library's is not" do
  nested = [[[:Admin], :ApplicationController]]
  source = "module Admin\n  class ApplicationController\n  end\nend\nAdmin::ApplicationController.new\nFoo::ApplicationController.new\n"
  assert_equal "#{USING}module Admin\n  class CybertrainApplicationController; extend E::OriginalName;\n  end\nend\n" \
               "Admin::CybertrainApplicationController.new\nFoo::ApplicationController.new\n", rewrite(source, nested)
end

test "a reopened core class is captured; a class of that name in a module is not one" do
  assert_equal "#{USING}E::CoreExtensions.capture(:Integer) { class Integer\n  def x = 1\nend }\n",
               rewrite("class Integer\n  def x = 1\nend\n")
  assert_equal "#{USING}module A\n  class Time\n  end\nend\n", rewrite("module A\n  class Time\n  end\nend\n")
end

test "a file with a syntax error is left for Ruby to report" do
  assert_equal "def (\n", rewrite("def (\n")
end

test "a load that cannot work is refused before anything is loaded" do
  with_blog do |root, _rails|
    File.write(File.join(root, "lib/clash.rb"), "class CybertrainArticle\nend\n")
    load_path = $LOAD_PATH.dup
    refusals = [["Integer"], ["Cybertrain"], [:Article], []].map do |rename|
      EmbeddedLoader.load(root: root, packages: PACKAGES, rename: rename)
      "nothing raised"
    rescue ArgumentError, EmbeddedLoader::Error => e
      e.message
    end
    assert_equal ["rename: cannot take Integer: give the name of a top-level class of the application",
                  "rename: cannot take Cybertrain: give the name of a top-level class of the application",
                  "the application defines CybertrainArticle, the name its Article would have beside Rails",
                  "the CyberTrain framework is already loaded in this process, under the names Rails uses"], refusals
    assert_equal [load_path, false], [$LOAD_PATH, EmbeddedLoader.loaded?]
  end
end

Cybertrain::Test.run!
