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
      add_gen_extension "cybertrain/generator/payments"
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
    # The first command on a machine fetches the framework's own packages, and
    # says so on stderr: no test here is about that.
    out = out.gsub(/^fetching spinel-\S+ \h{12} from .*\n/, "")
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
  insert bin/gen.rb (require "cybertrain/generator/payments")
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
    assert_includes b.read("bin/gen.rb"), "require \"cybertrain/generator\"\nrequire \"cybertrain/generator/payments\"\nrequire_relative "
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
    assert_equal ["error: no generator nothing: neither cybertrain, a package in this application's spin.toml nor an installed gem has one " \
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

# A spin package in the directory NAME beside the application, whose
# generators are given as name => file text.
def package!(bench, name, generators)
  dir = File.join(bench.dir, name)
  FileUtils.mkdir_p(File.join(dir, "cybertrain/generators"))
  File.write(File.join(dir, "spin.toml"), "[package]\nname = \"#{name}\"\nversion = \"1.2.0\"\n\n[dependencies]\n")
  generators.each { |key, text| File.write(File.join(dir, "cybertrain/generators/#{key}_generator.rb"), text) }
  dir
end

def depend!(dir, line)
  File.write(File.join(dir, "spin.toml"), "#{line}\n", mode: "a")
end

ADD_AGENT = "cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5"
ADD_HOTWIRE = "cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.0"
ADD_AUTHENTICATION = ADD_HOTWIRE.gsub("hotwire", "authentication").sub("v0.2.0", "v0.1.5")

test "a generator that left the framework names its package, and runs from there once it is added" do
  bench do |b|
    before = Dir.glob("#{b.app}/**/*").sort
    refused = "error: generate agent_tokens needs the package cybertrain-agent (#{ADD_AGENT})\n"
    [["agent_tokens"], ["agent_tokens", "--force"], ["agent_tokens", "--help"], ["--unpinned", "agent_tokens"]].each do |args|
      assert_equal [refused, 1], b.command("generate", *args)
    end
    assert_equal ["error: generate hotwire needs the package cybertrain-hotwire (#{ADD_HOTWIRE})\n", 1],
                 b.command("g", "hotwire")
    mailbox = "needs the package cybertrain-mailbox (#{ADD_HOTWIRE.gsub("hotwire", "mailbox").sub("v0.2.0", "v0.1.0")})"
    [["action_mailbox"], ["mailbox", "orders"], ["mailbox"], ["mailbox", "--help"]].each do |args|
      assert_equal ["error: generate #{args[0]} #{mailbox}\n", 1], b.command("generate", *args)
    end
    authentication = "needs the package cybertrain-authentication (#{ADD_AUTHENTICATION})"
    sign_in = [["authentication"], ["authentication", "--invite-only"], ["authentication", "--confirmable"],
               ["authentication", "--force"], ["authentication", "--help"]]
    sign_in.each do |args|
      assert_equal ["error: generate authentication #{authentication}\n", 1], b.command("generate", *args)
    end
    out, = b.command("generate", "--help")
    refute out.include?("authentication"), out
    refute Cybertrain::CLI::GENERATOR_NAMES.include?("authentication")
    assert_equal before, Dir.glob("#{b.app}/**/*").sort

    # The command spin builds cannot load a package's generator.
    compiled = [RbConfig.ruby, "-I", REPO, "-e", "require 'cybertrain/cli'; exit(Cybertrain::CLI.run(ARGV))"]
    out, code = b.run(*compiled, "generate", "agent_tokens")
    assert_equal ["error: generate agent_tokens needs the package cybertrain-agent (#{ADD_AGENT}), and the cybertrain " \
                  "that `gem install cybertrain` installs\n", 1], [out, code]
    [["action_mailbox"], ["mailbox", "orders"]].each do |args|
      assert_equal ["error: generate #{args[0]} #{mailbox}, and the cybertrain that `gem install cybertrain` installs\n", 1],
                   b.run(*compiled, "generate", *args)
    end
    (sign_in - [["authentication", "--help"]]).each do |args|
      assert_equal ["error: generate authentication #{authentication}, and the cybertrain that `gem install cybertrain` installs\n", 1],
                   b.run(*compiled, "generate", *args)
    end
    assert_equal before, Dir.glob("#{b.app}/**/*").sort

    # Depended on, not locked: the package is named, and why it was not read.
    depend!(b.app, "cybertrain-agent = { git = \"https://example.com/cybertrain-agent\", ref = \"v0.1.0\" }")
    out, code = b.command("generate", "agent_tokens")
    assert_equal 1, code
    assert_equal "#{refused.chomp}; not every package could be read: spin.lock does not pin cybertrain-agent: " \
                 "run `cybertrain spin lock`\n", out
    toml = b.read("spin.toml")
    File.write("#{b.app}/spin.toml", toml.lines.reject { |line| line.start_with?("cybertrain-agent") }.join)

    package!(b, "cybertrain-agent", "agent_tokens" => generator("AgentTokens", "puts \"the package's, force \#{force?}\""))
    depend!(b.app, "cybertrain-agent = { path = \"../cybertrain-agent\" }")
    assert_equal ["the package's, force true\n", 0], b.command("generate", "agent_tokens", "--force")

    package!(b, "cybertrain-authentication", "authentication" => generator("Authentication", "puts \"the package's, \#{args}, force \#{force?}\""))
    depend!(b.app, "cybertrain-authentication = { path = \"../cybertrain-authentication\" }")
    assert_equal ["the package's, [\"--invite-only\"], force true\n", 0],
                 b.command("generate", "authentication", "--invite-only", "--force")
    out, = b.command("generate", "--help")
    assert_includes out, "  authentication  cybertrain-authentication 1.2.0\n"
  end
end

test "a package's generator is there when the application depends on the package" do
  bench do |b|
    package!(b, "spinel-pay", "pay" => "require_relative \"pay/text\"\n#{generator("Pay", "puts Pay::TEXT, args.inspect")}",
                              "scaffold" => "abort 'loaded'\n")
    FileUtils.mkdir_p(File.join(b.dir, "spinel-pay/cybertrain/generators/pay"))
    File.write(File.join(b.dir, "spinel-pay/cybertrain/generators/pay/text.rb"), "module Pay\n  TEXT = 'from the package'\nend\n")
    out, code = b.command("generate", "pay", "x")
    assert_equal ["error: no generator pay: neither cybertrain, a package in this application's spin.toml nor an installed " \
                  "gem has one (cybertrain generate --help lists them)\n", 1], [out, code]

    # By way of another package, and before a gem's of the same name.
    package!(b, "spinel-pay-card", {})
    depend!(File.join(b.dir, "spinel-pay-card"), "spinel-pay = { path = \"../spinel-pay\" }")
    depend!(b.app, "spinel-pay-card = { path = \"../spinel-pay-card\" }")
    b.gem!("rival", "1.0.0", { "lib/cybertrain/generators/pay_generator.rb" => "abort 'loaded'\n" })
    out, code = b.command("generate", "pay", "x")
    assert_equal ["from the package\n[\"x\"]\n", 0], [out, code]
    out, code = b.command("generate", "--help")
    assert_equal 0, code
    assert_includes out, <<~TEXT
      From this application's packages (cybertrain generate NAME --help shows one's usage):
        pay             spinel-pay 1.2.0
        scaffold        spinel-pay 1.2.0: not used: cybertrain's own generator has this name

      From installed gems (cybertrain generate NAME --help shows one's usage):
        pay             rival 1.0.0: The rival generators
    TEXT

    # Two packages with one name, and one that fails.
    package!(b, "spinel-pay-too", "pay" => "abort 'loaded'\n", "bad" => generator("Bad", "raise 'boom'"))
    depend!(b.app, "spinel-pay-too = { path = \"../spinel-pay-too\" }")
    out, code = b.command("generate", "pay", "x")
    assert_equal ["error: more than one package of this application has a generator pay: spinel-pay 1.2.0, " \
                  "spinel-pay-too 1.2.0\n", 1], [out, code]
    out, code = b.command("generate", "bad")
    assert_equal 1, code
    assert_includes out, "error: the generator bad of the package spinel-pay-too 1.2.0 failed; files it had written are left as they are\n"
  end
end

test "a package that is not locked is named, and one from git is found at its locked commit" do
  bench do |b|
    dir = package!(b, "spinel-pay", "pay" => generator("Pay", "puts 'locked'"))
    git = lambda do |*args|
      out, code = b.run("git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-C", dir, *args)
      raise out unless code == 0

      out.strip
    end
    git.call("init", "-q")
    git.call("add", "-A")
    git.call("commit", "-q", "-m", "one")
    sha = git.call("rev-parse", "HEAD")
    File.write(File.join(dir, "cybertrain/generators/pay_generator.rb"), "abort 'loaded'\n")
    git.call("commit", "-q", "-a", "-m", "two")

    depend!(b.app, "spinel-pay = { git = \"#{dir}\", ref = \"v1\" }")
    env = { "HOME" => b.dir, "XDG_CACHE_HOME" => nil, "CYBERTRAIN_HOME" => nil }
    out, code = b.command("generate", "pay", env: env)
    assert_equal 1, code
    assert_includes out, "; not every package could be read: spin.lock does not pin spinel-pay: run `cybertrain spin lock`\n"
    out, code = b.command("generate", "--help", env: env)
    assert_equal 0, code
    assert_includes out, "Not every package of this application could be read: spin.lock does not pin spinel-pay: run `cybertrain spin lock`\n"

    File.write(File.join(b.app, "spin.lock"),
               "[lock.spinel-pay]\nversion = \"1.2.0\"\ngit = \"#{dir}\"\nref = \"#{sha}\"\nrequested = \"v1\"\n")
    out, code = b.command("generate", "pay", env: env)
    assert_equal ["locked\n", 0], [out.lines.last, code]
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
  assert_equal Cybertrain::CLI::GENERATOR_NAMES, names
  source = File.read(File.join(REPO, "cybertrain/cli.rb"))
  cases = source[source.index("def self.run_generate")..].scan(/^      when "(\w+)"/).flatten
  assert_equal names, cases
end

Cybertrain::Test.run!
