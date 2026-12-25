require "cybertrain/test"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require "rubygems/package"
require "cybertrain/cli/generator_gems"

# Generators from gems (docs/design.md D226): small gems built and installed
# into a temporary GEM_HOME, and the `cybertrain` command run as a process
# on an application, from this checkout and as an installed gem, without
# Bundler and under it. In script/test-cruby because Spinel can neither
# load a gem nor run a subprocess.

REPO = File.expand_path("../..", __dir__)
CLEAN = { "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil, "BUNDLE_PATH" => nil,
          "GIT_DIR" => nil, "GIT_WORK_TREE" => nil, "GIT_INDEX_FILE" => nil }.freeze

PAYMENTS = <<~'RUBY'
  puts "payments generator loaded"
  require "acme_payments/templates"

  class Cybertrain::Generators::PaymentsGenerator < Cybertrain::Generators::Base
    usage "usage: cybertrain generate payments NAME [--force]"

    def generate
      refuse self.class.usage unless args.size == 1

      name = file_name(args[0])
      create_files(
        "app/models/concerns/#{name}_payable.rb" => AcmePayments::Templates.concern(class_name(args[0])),
        migration_path("create_payments") => "# payments\n",
        migration_path("create_refunds") => "# refunds\n"
      )
      add_route "resources :payments, only: [:index]"
      add_route "namespace :admin do\n  resources :payments\nend"
      add_subsystem "cybertrain/jobs"
      add_package "spinel-acme-payments", git: "https://example.com/spinel-acme-payments", ref: "v1.0.0"
    end
  end
RUBY
TEMPLATES = <<~'RUBY'
  module AcmePayments
    module Templates
      def self.concern(name) = "module #{name}Payable\nend\n"
    end
  end
RUBY

def generator(name, body)
  "class Cybertrain::Generators::#{name}Generator < Cybertrain::Generators::Base\n  def generate\n    #{body}\n  end\nend\n"
end

# A scratch directory with a GEM_HOME and an application in it.
class Bench
  attr_reader :dir, :home, :app

  def initialize(dir)
    @dir = dir
    @home = File.join(dir, "gems")
    @app = File.join(dir, "shop")
    # GEM_PATH holds the scratch home alone, and Ruby's default gems.
    @env = CLEAN.merge("GEM_HOME" => @home, "GEM_PATH" => @home, "CYBERTRAIN_TIMESTAMP" => "20261222000000")
    out, code = command("new", "shop", "--path", REPO, "--skip-spin", chdir: dir)
    raise out unless code == 0
  end

  def run(*args, chdir: @app, env: {})
    out, status = Open3.capture2e(@env.merge(env), *args, chdir: chdir)
    [out.gsub(@dir, "DIR").gsub(REPO, "REPO"), status.exitstatus]
  end

  # The checkout's command.
  def command(*args, chdir: @app, env: {})
    run(RbConfig.ruby, "-I", REPO, File.join(REPO, "exe/cybertrain"), *args, chdir: chdir, env: env)
  end

  # Builds a gem holding files (path => content) and installs it.
  def gem!(name, version, files, cybertrain: nil)
    src = File.join(@dir, "src", "#{name}-#{version}")
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(src, path)))
      File.write(File.join(src, path), content)
    end
    spec = Gem::Specification.new(name, version) do |s|
      s.summary = "The #{name} generators"
      s.authors = ["t"]
      s.files = files.keys
      s.add_dependency("cybertrain", cybertrain) if cybertrain
    end
    File.write(File.join(src, "#{name}.gemspec"), spec.to_ruby)
    install!(src, "#{name}.gemspec")
  end

  def install!(src, gemspec)
    file = File.join(@dir, "#{File.basename(gemspec, ".gemspec")}.gem")
    [["build", gemspec, "-o", file], ["install", "--local", "--force", "--no-document", file]].each do |args|
      out, code = run(RbConfig.ruby, "-S", "gem", *args, chdir: src)
      raise "gem #{args.join(" ")}:\n#{out}" unless code == 0
    end
  end

  def read(path)
    File.read(File.join(@app, path))
  end
end

def bench
  Dir.mktmpdir("generator-gems") { |tmp| yield Bench.new(File.realpath(tmp)) }
end

def payments!(bench, version: "1.0.0", cybertrain: "~> #{Cybertrain::VERSION}")
  bench.gem!("acme-cybertrain", version, { "lib/cybertrain/generators/payments_generator.rb" => PAYMENTS,
                                           "lib/acme_payments/templates.rb" => TEMPLATES }, cybertrain: cybertrain)
end

CREATED = <<~TEXT
  payments generator loaded
  create app/models/concerns/line_item_payable.rb
  create db/migrate/20261222000000_create_payments.rb
  create db/migrate/20261222000001_create_refunds.rb
  route resources :payments, only: [:index]
  route namespace :admin do
  insert bin/shop.rb (require "cybertrain/jobs")
  insert bin/db.rb (require "cybertrain/jobs")
  insert spin.toml (spinel-acme-payments = { git = "https://example.com/spinel-acme-payments", ref = "v1.0.0" })
TEXT

test "a gem's generator writes files, routes, a subsystem and a package; again, it changes nothing" do
  bench do |b|
    payments!(b)
    out, code = b.command("generate", "payments", "LineItem")
    assert_equal CREATED, out
    assert_equal 0, code
    assert_equal "module LineItemPayable\nend\n", b.read("app/models/concerns/line_item_payable.rb")
    assert_includes b.read("config/routes.rb"), "draw do\n  namespace :admin do\n    resources :payments\n  end\n  resources :payments, only: [:index]\n"
    dependencies = b.read("spin.toml").split("[dependencies]\n")[1]
    assert_includes dependencies, "\nspinel-acme-payments = { git = "

    before = Dir.glob("#{b.app}/**/*").select { |f| File.file?(f) }.to_h { |f| [f, File.read(f)] }
    out, code = b.command("g", "payments", "line_item")
    assert_equal 0, code
    assert_equal 0, out.lines.count { |line| line.match?(/\A(create|route|insert|force) /) }
    assert_includes out, "exist spin.toml (spinel-acme-payments = "
    assert_equal before, Dir.glob("#{b.app}/**/*").select { |f| File.file?(f) }.to_h { |f| [f, File.read(f)] }

    # An edited file stops it before anything is written, unless --force.
    File.write("#{b.app}/app/models/concerns/line_item_payable.rb", "# mine\n")
    File.delete("#{b.app}/db/migrate/20261222000000_create_payments.rb")
    out, code = b.command("generate", "payments", "line_item")
    assert_equal 1, code
    assert_includes out, "error: app/models/concerns/line_item_payable.rb already exists (pass --force to overwrite it)\n"
    assert_equal [], Dir.glob("#{b.app}/db/migrate/*_create_payments.rb")
    out, code = b.command("generate", "payments", "line_item", "--force")
    assert_equal 0, code
    assert_includes out, "force app/models/concerns/line_item_payable.rb\n"
  end
end

test "generate --help lists the gems' generators without loading them, and NAME --help prints one's usage" do
  bench do |b|
    out, code = b.command("generate", "--help", chdir: b.dir)
    assert_equal [Cybertrain::CLI::GENERATE_HELP + "No installed gem has a generator.\n", 0], [out, code]

    payments!(b)
    b.gem!("bomb", "1.0.0", { "lib/cybertrain/generators/bomb_generator.rb" => "abort 'loaded'\n" })
    b.gem!("greedy", "1.0.0", { "lib/cybertrain/generators/scaffold_generator.rb" => "abort 'loaded'\n" })
    b.gem!("old", "1.0.0", { "lib/cybertrain/generators/old_generator.rb" => "abort 'loaded'\n" }, cybertrain: "< 0.1")
    out, code = b.command("generate", "--help", chdir: b.dir)
    assert_equal 0, code
    assert_equal <<~TEXT, out.delete_prefix(Cybertrain::CLI::GENERATE_HELP)
      From installed gems (cybertrain generate NAME --help shows one's usage):
        bomb            bomb 1.0.0: The bomb generators
        old             old 1.0.0: not used: it is for cybertrain < 0.1
        payments        acme-cybertrain 1.0.0: The acme-cybertrain generators
        scaffold        greedy 1.0.0: not used: cybertrain's own generator has this name
    TEXT
    # Neither does running another gem's generator, or the command's own.
    out, code = b.command("generate", "payments", "--help", chdir: b.dir)
    assert_equal ["payments generator loaded\nusage: cybertrain generate payments NAME [--force]\n", 0], [out, code]
    out, code = b.command("generate", "scaffold", "article", "title:string")
    assert_equal 0, code
    assert_includes out, "create app/models/article.rb"
  end
end

test "two gems with one name, no gem, and a gem for another cybertrain are refused" do
  bench do |b|
    b.gem!("one", "1.0.0", { "lib/cybertrain/generators/report_generator.rb" => generator("Report", "puts 'one'") })
    b.gem!("two", "2.0.0", { "lib/cybertrain/generators/report_generator.rb" => generator("Report", "puts 'two'") })
    out, code = b.command("generate", "report")
    assert_equal ["error: more than one gem has a generator report: one 1.0.0, two 2.0.0. Uninstall all but one, or run " \
                  "the command under a Gemfile that has one (bundle exec cybertrain)\n", 1], [out, code]
    out, code = b.command("generate", "--help")
    assert_equal 2, out.scan("refused: more than one gem has this name").size

    out, code = b.command("generate", "nothing")
    assert_equal ["error: no generator nothing: neither cybertrain nor an installed gem has one " \
                  "(cybertrain generate --help lists them)\n", 1], [out, code]
    out, code = b.command("generate", "--unpinned")
    assert_equal ["error: generate needs a generator's name (cybertrain generate --help lists them)\n", 1], [out, code]

    payments!(b, version: "2.0.0", cybertrain: ">= 99")
    out, code = b.command("generate", "payments", "x")
    assert_equal ["error: the generator payments of the gem acme-cybertrain 2.0.0 is for cybertrain >= 99, " \
                  "and this command is #{Cybertrain::VERSION}\n", 1], [out, code]
    # An older version of the gem that works with this command is used.
    payments!(b)
    out, code = b.command("generate", "payments", "LineItem")
    assert_equal [CREATED, 0], [out, code]
  end
end

test "a generator that fails names its gem, and the application is checked first" do
  bench do |b|
    b.gem!("broken", "1.0.0", {
             "lib/cybertrain/generators/raises_generator.rb" => generator("Raises", "raise 'boom'"),
             "lib/cybertrain/generators/syntax_generator.rb" => "class\n",
             "lib/cybertrain/generators/missing_generator.rb" => "require 'no_such_library'\n",
             "lib/cybertrain/generators/other_generator.rb" => "class OtherGenerator; end\n",
             "lib/cybertrain/generators/empty_generator.rb" =>
               "class Cybertrain::Generators::EmptyGenerator < Cybertrain::Generators::Base; end\n"
           })
    { "raises" => "boom (RuntimeError)", "syntax" => "SyntaxError", "missing" => "no_such_library",
      "empty" => "does not define generate" }.each do |name, reason|
      out, code = b.command("generate", name)
      assert_equal 1, code
      assert_includes out, "error: the generator #{name} of the gem broken 1.0.0 failed; files it had written are left as they are\n"
      assert_includes out, reason
      assert_includes out, "#{name}_generator.rb" unless name == "empty"
    end
    out, code = b.command("generate", "other")
    assert_equal ["error: DIR/gems/gems/broken-1.0.0/lib/cybertrain/generators/other_generator.rb (broken 1.0.0) does not define " \
                  "class Cybertrain::Generators::OtherGenerator < Cybertrain::Generators::Base\n", 1], [out, code]

    out, code = b.command("generate", "raises", chdir: b.dir)
    assert_equal ["error: ./config/routes.rb not found: run this inside a cybertrain app\n", 1], [out, code]
    toml = b.read("spin.toml").sub(/^cybertrain = .*$/, "cybertrain = \"0.1.0\"")
    File.write("#{b.app}/spin.toml", toml)
    out, code = b.command("generate", "raises")
    assert_equal 1, code
    assert_includes out, "error: this application's framework is cybertrain 0.1.0"
  end
end

test "the installed cybertrain gem finds them, and under Bundler only the bundle's" do
  bench do |b|
    b.install!(REPO, "cybertrain.gemspec")
    payments!(b)
    b.gem!("rival", "1.0.0", { "lib/cybertrain/generators/payments_generator.rb" => "abort 'loaded'\n" })
    installed = File.join(b.home, "bin/cybertrain")
    out, code = b.run(RbConfig.ruby, installed, "generate", "payments", "LineItem")
    assert_equal 1, code
    assert_includes out, "error: more than one gem has a generator payments: acme-cybertrain 1.0.0, rival 1.0.0."

    # The Gemfile names one of the two, installed.
    gemfile = File.join(b.dir, "Gemfile")
    File.write(gemfile, "gem \"cybertrain\"\ngem \"acme-cybertrain\"\n")
    env = { "BUNDLE_GEMFILE" => gemfile, "BUNDLE_APP_CONFIG" => File.join(b.dir, ".bundle") }
    out, code = b.run(RbConfig.ruby, "-S", "bundle", "install", "--local", env: env)
    assert code == 0, out
    out, code = b.run(RbConfig.ruby, "-S", "bundle", "exec", "cybertrain", "generate", "payments", "LineItem", env: env)
    assert_equal [CREATED, 0], [out, code]

    # And a gem under development, by its directory.
    File.write(gemfile, "gem \"cybertrain\"\ngem \"rival\", path: #{File.join(b.dir, "src/rival-1.0.0").inspect}\n")
    File.write(File.join(b.dir, "src/rival-1.0.0/lib/cybertrain/generators/payments_generator.rb"), generator("Payments", "puts 'rival'"))
    File.delete("#{gemfile}.lock")
    out, code = b.run(RbConfig.ruby, "-S", "bundle", "exec", "cybertrain", "generate", "payments", env: env)
    assert_equal ["rival\n", 0], [out, code]
  end
end

test "a gem's own test runs its generator on a directory" do
  Dir.mktmpdir("generator-base") do |dir|
    klass = Class.new(Cybertrain::Generators::Base) do
      def generate
        create_files("lib/#{file_name(args[0])}.rb" => "#{class_name(args[0])}\n")
      end
    end
    klass.new(dir, ["Admin::LineItem"]).generate
    assert_equal "Admin::LineItem\n", File.read("#{dir}/lib/admin/line_item.rb")
    begin
      klass.new(dir, ["../x"]).generate
      assert false, "a name with .. was taken"
    rescue Cybertrain::CLI::InvalidArgument => e
      assert_equal "bad generator argument name '../x'", e.message
    end
  end
end

test "the command's own generators are the ones its help names" do
  names = Cybertrain::CLI::GENERATE_HELP.scan(/^  (\w+)/).flatten
  assert_equal Cybertrain::CLI::GENERATOR_NAMES, names - Cybertrain::CLI::RUBY_GENERATORS
  assert_equal Cybertrain::CLI::RUBY_GENERATORS, names - Cybertrain::CLI::GENERATOR_NAMES
  source = File.read(File.join(REPO, "cybertrain/cli.rb"))
  cases = source[source.index("def self.run_generate")..].scan(/^      when "(\w+)"/).flatten
  assert_equal Cybertrain::CLI::GENERATOR_NAMES, cases
end

Cybertrain::Test.run!
