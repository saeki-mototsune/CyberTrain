require "cybertrain/test"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "cybertrain/cli/port"

# `cybertrain port --report` (docs/design.md D239) as a process: the report on
# bench/rails_app, which test/fixtures/port/rails_app.md holds, and small
# applications with what a report must not trip over. The rules of each area
# are in the other test/cruby/port_*.rb. In script/test-cruby because the
# command reads Ruby with Prism.
#
# After a change of the wording:
#   ruby -I. exe/cybertrain port --report bench/rails_app |
#     sed -E 's/ cybertrain [0-9.]+ / cybertrain VERSION /' > test/fixtures/port/rails_app.md

ROOT = File.expand_path("../..", __dir__)

# The output, errors and exit status of the command.
def port(*args)
  out, err, status = Open3.capture3(RbConfig.ruby, "-I#{ROOT}", "#{ROOT}/exe/cybertrain", "port", *args)
  [out.force_encoding("UTF-8"), err, status.exitstatus]
end

# A Rails application of +files+ (path => text) in a temporary directory.
def app(files)
  Dir.mktmpdir do |dir|
    root = File.join(dir, "shop")
    base = { "config/routes.rb" => "Rails.application.routes.draw do\n  resources :orders\nend\n",
             "app/models/order.rb" => "class Order < ApplicationRecord\n  self.implicit_order_column = \"id\"\nend\n" }
    base.merge(files).each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.binwrite(File.join(root, path), text)
    end
    yield root
  end
end

def tree(root) = Dir.glob("#{root}/**/*", File::FNM_DOTMATCH).select { |f| File.file?(f) }.to_h { |f| [f, File.binread(f)] }

class PortReportTest < Cybertrain::Test::Case
  test "the report on bench/rails_app is the recorded one" do
    out, err, status = port("--report", "#{ROOT}/bench/rails_app")
    assert_equal "", err
    assert_equal 0, status
    expected = File.read("#{ROOT}/test/fixtures/port/rails_app.md")
    assert_equal expected, out.sub(/ cybertrain [0-9.]+ /, " cybertrain VERSION ")
  end

  test "twice the same bytes, and nothing written into the application" do
    app({}) do |root|
      before = tree(root)
      assert_equal port("--report", root), port("--report", root)
      assert_equal before, tree(root)
    end
  end

  test "a path that is no Rails application" do
    Dir.mktmpdir do |dir|
      assert_equal ["", "error: #{dir} is not a Rails application: it has no app/ or no config/routes.rb\n", 1],
                   port("--report", dir)
      assert_equal ["", "error: #{dir}/none is not a directory\n", 1], port("--report", "#{dir}/none")
    end
  end

  test "arguments that are missing or make no sense" do
    [[], ["--report"], ["--report", "x", "--full", "--json"], ["--report", "x", "--fast"]].each do |args|
      _, err, status = port(*args)
      assert err.start_with?("error: usage: cybertrain port --report RAILS_APP"), args.inspect
      assert_equal 1, status
    end
    assert_equal "error: --rails-rss takes a number above 0\n", port("--report", "x", "--rails-rss", "many")[1]
  end

  test "a file that cannot be read is named, and the rest is reported" do
    app("app/models/broken.rb" => "class Broken\n  def x(\nend\n", "app/models/latin.rb" => "# caf\xE9\n".b) do |root|
      out, err, status = port("--report", root)
      assert_equal ["", 0], [err, status]
      assert_includes out, "- `app/models/broken.rb`: not read (line "
      assert_includes out, "- `app/models/latin.rb`: not read (not UTF-8)."
      assert_includes out, " | app/models/order.rb:2 | delete it: "
      assert_includes out, "| Models (3 files, 6 lines) | 0 | 1 | 0 | 2 |"
    end
  end

  test "a link out of the application is not followed" do
    app({}) do |root|
      outside = File.join(File.dirname(root), "secret.rb")
      File.write(outside, "class Secret < ApplicationRecord\nend\n")
      File.symlink(outside, File.join(root, "app/models/secret.rb"))
      assert_not_includes port("--report", root, "--json")[0], "secret.rb"
    end
  end

  test "a line that names a class of Rails has a finding, though no other rule knows it" do
    job = <<~RUBY
      class SyncJob < ApplicationJob
        def perform
          Rails.application.name
          Rails.error.report(1) if defined?(Rails::Console)
          [Rails.env.test?, Rails.root.join("x")]
          Rails.logger.info(Rails.env)
          raise ActionController::RoutingError, "gone"
        rescue ActiveRecord::RecordNotUnique
          ActionPack::Token.new
        end
      end
    RUBY
    app("app/jobs/sync_job.rb" => job, "lib/size.rb" => "class Size\n  extend ActiveSupport::Concern\nend\n",
        "app/controllers/pay_controller.rb" => "class PayController < ActionController::API\nend\n",
        "lib/action_pack/token.rb" => "module ActionPack\n  class Token\n  end\nend\n") do |root|
      report = JSON.parse(port("--report", root, "--json")[0])
      found = report["findings"].select { |entry| entry["rule"] == "ruby.rails_name" }
      assert_equal [["app/jobs/sync_job.rb", 3, "Rails.application.name"],
                    ["app/jobs/sync_job.rb", 4, "Rails.error.report"],
                    ["app/jobs/sync_job.rb", 5, "Rails.root.join"],
                    ["app/jobs/sync_job.rb", 8, "ActiveRecord::RecordNotUnique"]],
                   found.map { |entry| entry.values_at("path", "line", "text") }
      lines = report["findings"].map { |entry| entry.values_at("path", "line") }
      assert_equal found.size, found.count { |entry| lines.count(entry.values_at("path", "line")) == 1 }
    end
  end

  DATABASE = { "config/database.yml" => "production:\n  adapter: sqlite3\n" }.freeze

  test "an application without a schema is not called ready" do
    app(DATABASE) do |root|
      out, = port("--report", root)
      assert_includes out, "no schema file"
      assert_includes out, "**Look at the database first**"
      assert_includes out, "- The database: no db/schema.rb, db/structure.sql or migration says what it holds."
      assert_not_includes out, "0 tables"
      assert_not_includes out, "Ready for a full migration"
      assert_not_includes out, "Nothing needs a decision first"
      assert_equal "none", JSON.parse(port("--report", root, "--json")[0])["tables_from"]
    end
  end

  test "structure.sql is said to be read for its tables only" do
    app(DATABASE.merge("db/structure.sql" => "CREATE TABLE orders (id integer);\n")) do |root|
      out, = port("--report", root)
      assert_includes out, "1 table"
      assert_includes out, "- The columns and keys of the tables: db/structure.sql is read for their names only."
      assert_includes out, " Look at the columns first: db/structure.sql is read for its tables only."
    end
    app(DATABASE.merge("db/schema.rb" => "create_table(\"orders\") { |t| t.string \"a\" }\n")) do |root|
      out, = port("--report", root)
      assert_includes out, "Ready for a full migration"
      assert_not_includes out, "db/structure.sql is read"
    end
  end

  test "bcrypt is replaced by Cybertrain::Password" do
    app("Gemfile" => "gem \"bcrypt\"\n") do |root|
      row = port("--report", root)[0].lines.find { |line| line.include?("bcrypt") }
      assert_includes row, "`Cybertrain::Password`; bcrypt digests still verify"
    end
  end

  test "a linked directory out of the application is not followed" do
    app({}) do |root|
      outside = File.join(File.dirname(root), "outside")
      FileUtils.mkdir_p(outside)
      File.write(File.join(outside, "secret.rb"), "class Secret < ApplicationRecord\nend\n")
      File.symlink(outside, File.join(root, "app/models/linked"))
      File.symlink(outside, File.join(root, "lib"))
      out, err, status = port("--report", root, "--json")
      assert_equal ["", 0], [err, status]
      assert_not_includes out, "secret"
    end
  end

  # An expression this long is deeper than the scans' recursion goes.
  test "a file whose analysis fails is named and counts as to check, and the rest is reported" do
    app("app/models/deep.rb" => "X = #{(["\"a\""] * 8_000).join(" + ")}\n") do |root|
      out, err, status = port("--report", root)
      assert_equal ["", 0], [err, status]
      assert_includes out, "- `app/models/deep.rb`: not read (could not be analysed: SystemStackError)."
      assert_includes out, "| Models (2 files, 4 lines) | 0 | 1 | 0 | 1 |"
      assert_includes out, " | app/models/order.rb:2 | delete it: "
      report = JSON.parse(port("--report", root, "--json")[0])
      assert_equal({ "app/models/deep.rb" => "could not be analysed: SystemStackError" }, report["not_read"])
      classes = report["resources"].flat_map { |entry| entry["files"] }.to_h { |file| file.values_at("path", "class") }
      assert_equal %w[check rewrite], classes.values_at("app/models/deep.rb", "app/models/order.rb")
    end
  end

  test "a file whose name is not UTF-8 is named" do
    name = "app/assets/images/caf\xE9.png".b
    line = "- `app/assets/images/caf\uFFFD.png`: not read (its name is not UTF-8)."
    wanted = ["", 0, true, 0]
    answer = begin
      app(name => "x") do |root|
        out, err, status = port("--report", root)
        [err, status, out.include?(line), port("--report", root, "--json")[2]]
      end
    rescue Errno::EILSEQ
      wanted # macOS has no such names
    end
    assert_equal wanted, answer
  end

  test "a directory with a name outside ASCII, whatever the locale" do
    app({}) do |root|
      moved = File.join(File.dirname(root), "caf\u00E9")
      File.rename(root, moved)
      out, err, status = Open3.capture3({ "LC_ALL" => "C" }, RbConfig.ruby, "-I#{ROOT}", "#{ROOT}/exe/cybertrain",
                                        "port", "--report", moved)
      assert_equal ["", 0], [err, status.exitstatus]
      assert_includes out.force_encoding("UTF-8"), "# Porting report: caf\u00E9\n"
    end
  end

  test "a gem's name that is not UTF-8" do
    app("Gemfile" => "gem \"a\\xff\"\n") do |root|
      assert_includes port("--report", root)[0], "| `a\uFFFD` (check) |"
      assert_equal "a\uFFFD", JSON.parse(port("--report", root, "--json")[0])["gems"][0]["name"]
    end
  end

  test "without prism, the command says what to install" do
    Dir.mktmpdir do |dir|
      File.write("#{dir}/prism.rb", "raise LoadError, \"cannot load such file -- prism\"\n")
      _, err, status = Open3.capture3(RbConfig.ruby, "-I#{dir}", "-I#{ROOT}", "#{ROOT}/exe/cybertrain", "port",
                                      "--report", "#{ROOT}/bench/rails_app")
      assert_equal [1, 1], [status.exitstatus, err.lines.size]
      assert err.start_with?("error: cybertrain port reads Ruby with prism"), err
      assert err.end_with?("gem install prism\n"), err
    end
  end

  test "PostgreSQL is said first" do
    app("config/database.yml" => "production:\n  adapter: postgresql\n") do |root|
      assert_includes port("--report", root)[0], "## Summary\n\n**The database comes first: it is PostgreSQL**"
    end
  end

  test "RSpec is named, and its examples are counted" do
    app("spec/models/order_spec.rb" => "RSpec.describe Order do\n  it(\"adds\") { }\n  it(\"ships\") { }\nend\n") do |root|
      assert_includes port("--report", root)[0], "2 tests (RSpec)."
    end
  end

  test "text of the application stays in its cell" do
    app("app/models/a|b\e[31m.rb" => "class Order < ApplicationRecord\n  self.implicit_order_column = \"id\"\nend\n") do |root|
      out, = port("--report", root)
      assert_not_includes out, "\e"
      assert_includes out, "app/models/a\\|b"
    end
  end

  test "names of the application are no Markdown, HTML or terminal codes" do
    app("app/models/a`<img src=x>[b](c)\u202E&.rb" => "class A < ApplicationRecord\n  self.implicit_order_column = \"id\"\nend\n",
        "Gemfile.lock" => "GEM\n  specs:\n    rails (<b>8|)\n") do |root|
      out, = port("--report", root, "--full")
      assert_includes out, "app/models/a\\`\\<img src=x\\>\\[b\\](c) \\&.rb:2"
      assert_includes out, "Rails \\<b\\>8\\|,"
      assert_not_includes out, "\u202E"
    end
    assert_equal "error: a [31m b is not a directory\n", port("--report", "a\e[31m\nb")[1]
  end

  test "the application's own figures give a range" do
    app({}) do |root|
      out, = port("--report", root, "--rails-rss", "420")
      assert_includes out, "| Memory after load (RSS) | 6.4x to 7.5x | 24 to 30 MB | 420 MB | 56 to 66 MB |"
      assert_includes out, "**These are estimates, not measurements of this application.**"
    end
  end

  test "--json names each finding's rule and class" do
    app({}) do |root|
      report = JSON.parse(port("--report", root, "--json", "--rails-boot", "2")[0])
      assert_equal 1, report["format"]
      finding = report["findings"].find { |entry| entry["path"] == "app/models/order.rb" }
      rule = report["rules"].fetch(finding["rule"])
      assert_equal ["rewrite", "S"], rule.values_at("class", "size")
      assert File.file?(File.join(ROOT, rule["doc"])), rule["doc"]
      assert_equal 2.0, report["estimate"]["start"]["rails"]
      assert_equal ["orders", "shared"], report["resources"].map { |entry| entry["name"] }.sort
    end
  end

  test "--full gives every place" do
    model = "class Order < ApplicationRecord\n  self.implicit_order_column = \"id\"\nend\n"
    files = (1..5).to_h { |n| ["app/models/order#{n}.rb", model.sub("Order", "Order#{n}")] }
    app(files) do |root|
      assert_includes port("--report", root)[0], " and 3 more files"
      assert_not_includes port("--report", root, "--full")[0], " more file"
    end
  end
end

class PortDataTest < Cybertrain::Test::Case
  Cybertrain::CLI::Port.load_prism
  require "cybertrain/cli/port/report"
  Port = Cybertrain::CLI::Port

  test "every rule names a file of this repository" do
    missing = Port::Rules::ALL.values.reject { |rule| File.file?(File.join(ROOT, rule.doc.to_s)) }
    assert_equal [], missing.map { |rule| [rule.id, rule.doc] }
  end

  test "the estimate's figures are the recorded runs'" do
    { "2026-11-24-scaffold.json" => Port::Estimate::SCAFFOLD, "2026-11-24.json" => Port::Estimate::BLOG }.each do |file, known|
      run = JSON.parse(File.read("#{ROOT}/bench/results/#{file}"))
      sides = run["configs"]["1cpu"]["frameworks"]
      memory = known[:memory]
      { "rails" => memory.rails, "cybertrain" => memory.cybertrain }.each do |side, value|
        assert_in_delta sides[side]["memory_kb"]["after_load"]["rss"] / 1024.0, value, 0.06
      end
      bytes = %w[rails cybertrain].map { |side| run["sizes"][side].sum { |key, value| key.end_with?("_bytes") ? value : 0 } }
      assert_in_delta bytes[0] / 1e6, known[:size].rails, 0.06
      assert_in_delta bytes[1] / 1e6, known[:size].cybertrain, 0.06
    end
  end

  test "a scan that fails outside a file keeps its findings and the other scans" do
    app({}) do |root|
      analysis = Port::Analysis.new(Port::Source.new(root))
      failing = Class.new(Port::ModelScan) do
        define_method(:scan) do
          hit("models.class_setting", "app/models/order.rb", 1)
          raise "broken"
        end
      end
      Port.const_set(:FailingScan, failing)
      assert_equal ["models.class_setting"], analysis.send(:results, failing).map { |finding| finding.rule.id }
      assert_equal({ "(FailingScan)" => "the scan did not end: RuntimeError" }, analysis.source.unread)
    end
  end

  test "the gem has every file of the command" do
    listed = Gem::Specification.load("#{ROOT}/cybertrain.gemspec").files.grep(%r{\Acybertrain/cli/port})
    assert_equal Dir.glob("cybertrain/cli/port{.rb,/**/*.{rb,md}}", base: ROOT).sort, listed.sort
  end

  test "the command loads nothing the gem lacks" do
    script = <<~RUBY
      require "cybertrain/cli/port"
      Cybertrain::CLI::Port.run(["port", "--report", "bench/rails_app", "--json"])
      warn $LOADED_FEATURES.grep(/\\A\#{Regexp.escape(Dir.pwd)}\\//).map { |path| path.delete_prefix("\#{Dir.pwd}/") }
    RUBY
    _out, loaded, status = Open3.capture3(RbConfig.ruby, "-I", ROOT, "-e", script, chdir: ROOT)
    assert status.success?, loaded
    assert_includes loaded, "cybertrain/cli/port/scan/models.rb"
    assert_equal [], loaded.lines(chomp: true) - Gem::Specification.load("#{ROOT}/cybertrain.gemspec").files
  end
end

Cybertrain::Test.run!
