require "cybertrain/test"
require "cybertrain/preview/embedded"
require "etc"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require "zlib"

# Cybertrain::Preview::Embedded: an application loaded and booted in a process
# that has Rails' constants and core class methods. What it does to a process
# is looked at in processes of their own (support/embedded_world.rb), on a
# copy of examples/blog with a few files added.

EmbeddedLoader = Cybertrain::Preview::Embedded
FRAMEWORK = File.expand_path("../..", __dir__)
# The packages the blog is built from: the framework's, cybertrain-hotwire and
# cybertrain-agent. It also depends on cybertrain-authentication, which holds a
# generator alone: there is nothing to load.
PACKAGES = [FRAMEWORK] + $LOAD_PATH.map(&:to_s).select do |dir|
  Dir.glob("spinel-*.rb", base: dir).any? ||
    %w[cybertrain/streams.rb cybertrain/agent.rb].any? { |file| File.file?(File.join(dir, file)) }
end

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
        render plain: "\#{1.day} \#{2.weeks} \#{zone} \#{day.beginning_of_day.hour} \#{Date.current.class} \#{6.doubled} " \
                      "\#{day.to_fs(:long)} \#{day.to_date.to_fs(:long)} \#{Time::DATE_FORMATS[:day_only]}"
      end
    end
  RUBY
  "app/views/application/where.html.erb" => "<p>the application's own template</p>\n",
  "lib/probe.rb" => <<~RUBY
    # frozen_string_literal: true

    class Integer
      def doubled = self * 2
    end

    Time::DATE_FORMATS[:day_only] = "%d"

    module Probe
      def self.fail_here
        "frozen" << "!" if false
        raise "on line thirteen"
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
  File.write(routes, text.sub("namespace :admin do\n") { |line| "#{line}    resources :reports, only: [:index]\n" })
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
    definitions = EmbeddedLoader.application_definitions(root)
    assert_equal ["Admin", "Admin::ReportsController"], definitions["app/controllers/admin/reports_controller.rb"]
    # Integer, which the file reopens, is not the application's.
    assert_equal ["Probe"], definitions["lib/probe.rb"]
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
    assert_equal [%w[short long], %w[long]], seen["formats"]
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
    assert_equal [200, "86400 1209600 Cybertrain::TimeZone 0 Date 12 January 02, 2026 03:00 January 02, 2026 %d"], seen["extensions"]
    assert_match(%r{\A#{Regexp.escape(root)}/lib/probe\.rb:12:}, seen["backtrace"])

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

# Runs `statements` on a SQLite file, as Rails or a person would.
def change_database(path, *statements)
  script = <<~RUBY
    require "cybertrain/preview"
    require "cybertrain"
    db = Cybertrain::DB::Connection.new(ARGV.shift)
    ARGV.each { |sql| db.execute(sql) }
    db.close
  RUBY
  out, status = Open3.capture2e(RbConfig.ruby, "-E", "UTF-8", *PACKAGES.map { |dir| "-I#{dir}" }, "-e", script, path,
                                *statements, chdir: File.dirname(path))
  raise out unless status.success?
end

NOW = "'2026-01-01 00:00:00'".freeze
NO_PROOF = "make Rails' test database with `bin/rails db:test:prepare`, which notes environment = test in its " \
           "ar_internal_metadata table".freeze
SHARED = "storage/rails_test.sqlite3".freeze

test "before load, gen runs with the packages on the load path: the framework's and those that hold a part of it" do
  Dir.mktmpdir("preview-packages") do |dir|
    dir = File.realpath(dir)
    files = { "http" => "spinel-any.rb", "hotwire" => "cybertrain/streams.rb", "agent" => "cybertrain/agent.rb",
              "mailbox" => "cybertrain/mailbox.rb", "rails" => "rails.rb", "command" => "cybertrain/cli.rb" }
    files.each do |name, file|
      path = File.join(dir, name, file)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "")
    end
    dirs = files.keys.map { |name| File.join(dir, name) }
    saved = $LOAD_PATH.dup
    begin
      $LOAD_PATH.replace(dirs)
      assert_equal [FRAMEWORK] + dirs.first(4), EmbeddedLoader.send(:found_packages)
    ensure
      $LOAD_PATH.replace(saved)
    end
    # What gen loads by a line of bin/gen.rb is found there.
    root = File.join(dir, "app")
    extension = File.join(dir, "agent/cybertrain/generator/agent.rb")
    [File.join(root, "bin"), File.join(root, "config"), File.dirname(extension)].each { |path| FileUtils.mkdir_p(path) }
    File.write(extension, "class PackagedAgent < Cybertrain::Gen::Extension\n  def extension_name = \"agent\"\nend\n" \
                          "Cybertrain::Gen::Extensions.register_extension(PackagedAgent.new)\n")
    File.write(File.join(root, "config/routes.rb"), "Cybertrain::Routes.draw { resources :notes, agent: true }\n")
    File.write(File.join(root, "bin/gen.rb"), "require \"cybertrain/generator\"\nrequire \"cybertrain/generator/agent\"\n" \
                                             "require_relative \"../config/routes\"\nexit(Cybertrain::Gen::Runner.run(\".\", ARGV))\n")
    begin
      # The load path of the tests may hold the package itself.
      $LOAD_PATH.reject! { |path| File.file?(File.join(path.to_s, "cybertrain/generator/agent.rb")) }
      error = assert_raises(EmbeddedLoader::Error) { EmbeddedLoader.generate!(root) }
    ensure
      $LOAD_PATH.replace(saved)
    end
    assert_includes error, "bin/gen.rb: require \"cybertrain/generator/agent\" needs the package cybertrain-agent (cybertrain spin add "
    begin
      $LOAD_PATH.unshift(File.join(dir, "agent"))
      EmbeddedLoader.generate!(root)
      assert EmbeddedLoader.gen_current?(root)
    ensure
      $LOAD_PATH.shift
    end
  end
end

test "bin/gen.rb runs outside the bundle of a process that bundle exec started" do
  with_blog do |root, _rails|
    # What the bundle does there: cybertrain-rails' gemspec defines this.
    setup = File.join(root, "setup.rb")
    File.write(setup, "module Cybertrain\n  module Rails\n  end\nend\nabort \"the bundle was loaded\"\n")
    before = ENV.fetch("BUNDLER_SETUP", nil)
    ENV["BUNDLER_SETUP"] = setup
    EmbeddedLoader.generate!(root)
  ensure
    ENV["BUNDLER_SETUP"] = before
  end
end

test "a shared database is used as it is, once it says that it is a test database" do
  with_blog do |root, rails|
    add_files(root)
    EmbeddedLoader.generate!(root)
    world("own", root, rails)
    shared = File.join(root, SHARED)
    refusal = -> { world("shared_refused", root, rails)["refusals"].last.delete_prefix("Cybertrain::Test::Bundle::Refused: ") }

    assert_equal "Cybertrain::Test::Bundle::Refused: the shared test database needs CYBERTRAIN_ENV=test, not development",
                 world("shared_development", root, rails)["refusals"].last
    assert_equal "the shared test database #{SHARED} does not exist: #{NO_PROOF}", refusal.call
    assert !File.exist?(shared), "a refused boot creates nothing"

    # `cybertrain test`'s database has its mark, which goes along with a copy:
    # the name must be a test database's too.
    FileUtils.mv(File.join(root, "storage/test.sqlite3"), shared)
    assert_equal "nothing raised", refusal.call
    FileUtils.cp(shared, File.join(root, "storage/shop.sqlite3"))
    assert_equal "Cybertrain::Test::Bundle::Refused: storage/shop.sqlite3 has the mark of a database cybertrain test " \
                 "created, but not the name of a test database (test or ..._test); #{NO_PROOF}",
                 world("shared_shop", root, rails)["refusals"].last

    # Without the mark it could be anyone's.
    change_database(shared, "PRAGMA application_id = 0", "PRAGMA journal_mode = DELETE")
    before = File.binread(shared)
    assert_equal "#{SHARED} does not say that it is a test database; #{NO_PROOF}", refusal.call
    assert before == File.binread(shared), "a refused boot changes nothing"

    # Rails says whose it is, whatever mark is there and whatever prefix or
    # letter case its table has.
    change_database(shared, "CREATE TABLE ar_internal_metadata (key VARCHAR PRIMARY KEY, value VARCHAR)",
                    "INSERT INTO ar_internal_metadata VALUES ('environment', 'test')")
    assert_equal "nothing raised", refusal.call
    change_database(shared, "UPDATE ar_internal_metadata SET value = 'staging'", "PRAGMA application_id = #{0x43795472}")
    assert_equal "#{SHARED} is Rails' staging database; #{NO_PROOF}", refusal.call
    change_database(shared, "ALTER TABLE ar_internal_metadata RENAME TO other",
                    "ALTER TABLE other RENAME TO AR_INTERNAL_METADATA")
    assert_equal "#{SHARED} is Rails' staging database; #{NO_PROOF}", refusal.call
    change_database(shared, "ALTER TABLE AR_INTERNAL_METADATA RENAME TO shop_ar_internal_metadata")
    assert_equal "#{SHARED} is Rails' staging database; #{NO_PROOF}", refusal.call

    # Rails' test database: its rows, and a migration it has not run is no
    # reason to run it.
    change_database(shared, "PRAGMA application_id = 0", "UPDATE shop_ar_internal_metadata SET value = 'test'",
                    "INSERT INTO articles (title, body, created_at, updated_at) VALUES ('Rails wrote this', 'a long body', #{NOW}, #{NOW})",
                    "INSERT INTO users (email_address, password_digest, created_at, updated_at) VALUES ('a@example.com', 'x', #{NOW}, #{NOW})",
                    "DELETE FROM schema_migrations WHERE version = '20261112174320'")
    seen = world("shared", root, rails)
    assert_equal ["Rails wrote this", "Beside Rails", "With a cover"], seen["titles"]
    # The articles are gone; the table it was told to keep has its row.
    assert_equal [0, 1], seen["cleaned"]
    # It is looked at again before every cleanup.
    assert_equal "Cybertrain::Preview::Embedded::Error: clean_database! deletes nothing: the connected database is " \
                 "Rails' production database; #{NO_PROOF}", seen["refusals"].last
    assert_equal 1, seen["after_refusal"]
  end
end

test "a load that fails half-way says why every time, and leaves the process as it was" do
  { "raise \"no key\"" => ["RuntimeError: no key", "no key (RuntimeError)", "RuntimeError"],
    "exit 3" => ["Cybertrain::Preview::Embedded::Error: the application called exit while it was loaded; what it " \
                 "printed is above",
                 "the application called exit while it was loaded; what it printed is above " \
                 "(Cybertrain::Preview::Embedded::Error)", "Cybertrain::Preview::Embedded::Error"] }.each do |line, expected|
    with_blog do |root, rails|
      config = File.join(root, "config/app.rb")
      File.write(config, "#{File.read(config)}\n#{line}\n")
      seen = world("failed_load", root, rails)
      again = "Cybertrain::Preview::Embedded::Error: #{root} did not load in this process: #{expected[1]}"
      assert_equal [expected[0], again], seen["refusals"]
      assert_equal [expected[2], false, [true, true, true]], seen.values_at("cause", "loaded", "unchanged")
    end
  end
end

test "a load_iseq that answers before the loader's is an error that says so" do
  with_blog do |root, rails|
    refused = world("hidden_hook", root, rails)["refusals"].last
    assert refused.start_with?("Cybertrain::Preview::Embedded::Error: RubyVM::InstructionSequence.load_iseq of "), refused
    assert refused.end_with?("load CyberTrain after it"), refused
  end
end

test "every module the framework shares with Rails is renamed" do
  names = Dir.glob(File.join(FRAMEWORK, "cybertrain/**/*.rb")).flat_map do |file|
    File.read(file, encoding: "UTF-8").scan(/^module ([A-Z]\w*)/).flatten
  end
  # Ruby's own (Enumerable) keep their names; their methods are refinements.
  own = EmbeddedLoader::CoreExtensions::NAMES + %i[Cybertrain SpinelHttp]
  assert_equal [], names.uniq.map(&:to_sym) - EmbeddedLoader::ALWAYS_RENAMED - own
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

# What the loader's hook does with a file, on this process's classes.
def run_file(source)
  text = EmbeddedLoader::Source.new({}, []).rewrite(source, "lib/x.rb")
  RubyVM::InstructionSequence.compile(text, "lib/x.rb", "lib/x.rb").eval
end

# Without Ruby's own warning that a constant has a value already.
def error_of
  verbose = $VERBOSE
  $VERBOSE = nil
  yield
  "nothing raised"
rescue EmbeddedLoader::Error => e
  e.message
ensure
  $VERBOSE = verbose
end

class Range
  STEP = 1
  def rails_label(size: 1, **more) = "rails #{size} #{more}"
  def rails_public = "rails public"
  def rails_gone = "rails gone"
  WORDS = %w[a b].freeze
  SIZE = 1
  def self.rails_made = "rails made"
  def self.rails_opened = "rails opened"
  def self.rails_defined = "rails defined"
  private :then
end

module Kernel
  def rails_kernel = "rails kernel"
end

test "what a file does to a core class's methods is its own" do
  seen = run_file(<<~'RUBY')
    class Range
      def rails_label(options = {}, size: 2, **more, &block) = "own #{options} #{size} #{more} #{block&.call}"
      def self.rails_made = "own made"
      def own_label = own_secret
      private def own_secret = "own secret"
      private :rails_public, :dup
      undef_method :rails_gone
      def then = "own then"
    end
    class Object
      def blank_here? = nil?
    end
    module Kernel
      def rails_kernel = "own kernel"
    end
    hidden = begin
      (1..2).rails_public
    rescue NoMethodError
      "private"
    end
    [(1..2).rails_label({ a: 1 }, size: 3, b: 4) { 5 }, Range.rails_made, (1..2).own_label, hidden, nil.blank_here?,
     1.rails_kernel, (1..2).then]
  RUBY
  assert_equal ["own #{{ a: 1 }} 3 #{{ b: 4 }} 5", "own made", "own secret", "private", true, "own kernel", "own then"],
               seen
  range = (1..2)
  assert_equal ["rails 7 #{{ b: 4 }}", "rails made", "rails public", "rails gone", "rails kernel"],
               [range.rails_label(size: 7, b: 4), Range.rails_made, range.rails_public, range.rails_gone, 1.rails_kernel]
  assert_equal [false, false, true, false],
               [range.respond_to?(:own_label, true), nil.respond_to?(:blank_here?), range.respond_to?(:dup),
                range.respond_to?(:then)]
end

test "a core class's own methods written outside its body are captured too" do
  seen = run_file(<<~RUBY)
    class << Range
      def rails_opened = "own opened"
    end
    name = def Range.rails_defined = "own defined"
    module Own
      class Time
        def self.now = "own time"
      end
      class << Time
        def zone = "own zone"
      end
      def Time.later = "own later"
      SEEN = [Time.now, Time.zone, Time.later]
    end
    [Range.rails_opened, Range.rails_defined, name, Own::SEEN]
  RUBY
  assert_equal ["own opened", "own defined", :rails_defined, ["own time", "own zone", "own later"]], seen
  assert_equal ["rails opened", "rails defined", "own zone"], [Range.rails_opened, Range.rails_defined, Own::Time.zone]
  ["class << IO\n  def leaked = 1\nend", "def IO.leaked = 1", "def (::IO).leaked = 1"].each do |source|
    message = error_of { run_file("1\n#{source}\n") }
    assert message.start_with?("lib/x.rb:2: IO is a class or module of Ruby's own"), message
  end
  assert !IO.respond_to?(:leaked), "nothing ran"
end

test "an application's own class under a core class's name is its own to open" do
  seen = run_file(<<~RUBY)
    module OwnNested
      class Set
        class Item; end
      end
      class << Set::Item
        def opened = "own item"
      end
      def (Set::Item).defined = "own def"
      SEEN = [Set::Item.opened, Set::Item.defined]
    end
    OwnNested::SEEN
  RUBY
  assert_equal ["own item", "own def"], seen
  seen = run_file(<<~RUBY)
    class String::OwnInquirer; end
    class << String::OwnInquirer
      def opened = "own inquirer"
    end
    String::OwnInquirer.opened
  RUBY
  assert_equal "own inquirer", seen
end

test "a constant set to an equal value is no clash" do
  words = Range::WORDS
  assert_equal "nothing raised", error_of { run_file("class Range\n  WORDS = %w[a b]\nend\n") }
  assert Range::WORDS.equal?(words), "Rails' object is still the one there"
  assert_equal "lib/x.rb:1: replaces Range::SIZE, which Rails' code would see too",
               error_of { run_file("class Range\n  SIZE = 1.0\nend\n") }
end

test "what cannot be kept apart in a core class is an error" do
  assert_equal "lib/x.rb:2: replaces Range::STEP, which Rails' code would see too",
               error_of { run_file("1\nclass Range\n  STEP = 2\n  OWN_STEP = 3\nend\n") }
  assert_equal [1, 3], [Range::STEP, Range::OWN_STEP]
  assert_equal "lib/x.rb:1: adds Observing to Range, which Rails' code would see too",
               error_of { run_file("module Observing; end; class Range; include Observing; end") }
  # StringIO, Zlib::Deflate and Etc are from a C extension's .so or .bundle.
  %w[Module IO Process File::Stat StandardError StringIO Zlib::Deflate Etc].each do |name|
    keyword = Object.const_get(name).is_a?(Class) ? "class" : "module"
    message = error_of { run_file("1\n#{keyword} #{name}\n  def leaked = 1\nend\n") }
    assert message.start_with?("lib/x.rb:2: #{name} is a class or module of Ruby's own"), message
  end
  assert !IO.method_defined?(:leaked), "nothing ran"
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
