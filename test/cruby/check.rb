require "cybertrain/test"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "cybertrain/check/command"

# cybertrain/check.rb run as the CLI runs it, a program in an application's
# directory: what it prints and its exit status, for people and as JSON, on
# copies of the example applications as they are (nothing is found) and
# broken on purpose (each rule finds its fault, where it is). The CLI around
# it is test/cli_test_command.rb's and test/cruby/test_command.rb's; its
# parts are test/cruby/check_parts.rb's.

REPO = File.expand_path("../..", __dir__)
ROOT = File.realpath(Dir.mktmpdir("cybertrain-check"))
at_exit { FileUtils.rm_rf(ROOT) }

# The packages the examples are built from, on the load path as `spin flags` puts them there.
PACKAGES = %w[spinel-http spinel-telemetry cybertrain-hotwire cybertrain-agent].map do |name|
  "-I#{$LOAD_PATH.find { |entry| File.basename(entry).start_with?("#{name}-") }}"
end

# A fresh copy of the example, without what running it left there.
def copy(example)
  dir = File.join(ROOT, "#{example}-#{Dir.children(ROOT).size}")
  FileUtils.mkdir_p(dir)
  Dir.children(File.join(REPO, "examples", example)).each do |entry|
    next if %w[build dist tmp storage log].include?(entry)

    FileUtils.cp_r(File.join(REPO, "examples", example, entry), dir)
  end
  dir
end

# Runs the program in dir: [status, stdout, stderr].
def check(dir, *args, env: {}, ruby: [], packages: PACKAGES)
  out, err, status = Open3.capture3({ "RUBYOPT" => nil }.merge(env), RbConfig.ruby, "-E", "UTF-8", *ruby, "-I#{REPO}", *packages, "-I#{dir}",
                                    File.join(REPO, "cybertrain/check.rb"), *args, chdir: dir)
  [status.exitstatus, out, err]
end

def json(dir, *args, **options)
  status, out, = check(dir, "--format=json", *args, **options)
  [status, JSON.parse(out)]
end

def edit(dir, file)
  path = File.join(dir, file)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, yield(File.file?(path) ? File.read(path, encoding: "UTF-8") : +""))
end

SHOW = "app/views/articles/show.html.erb"
# The rules that run only when they are asked for.
OFF = %w[params-never-sent index-where].map { |rule| { "rule" => rule, "reason" => "off unless --enable=#{rule}" } }.freeze
KEYS = %w[version status reason summary skipped findings].freeze

%w[blog chat].each do |example|
  test "examples/#{example} as it is: no finding, with every rule on" do
    dir = copy(example)
    assert_equal [0, "", ""], check(dir)
    count = Cybertrain::Check::Rules.all.size - OFF.size
    assert_equal [0, "no problems: spin.lock and gen/ are current, #{count} rules checked\n", ""], check(dir, "--freshness")
    enable = "--enable=#{(%w[gen-refused template-syntax unknown-rule] + OFF.map { |skip| skip["rule"] }).join(",")}"
    status, report = json(dir, "--freshness", "--strict", enable)
    assert_equal 0, status
    assert_equal KEYS, report.keys
    assert_equal ["passed", nil, [], []], report.values_at("status", "reason", "skipped", "findings")
  end
end

test "a template that does not parse: its file, line and column, and exit 1" do
  dir = copy("blog")
  edit(dir, SHOW) { |text| text.sub("<h1>", "<h1>\n  <%= link_to(\n        \"x\",\n        a ? b) %>") }
  status, out, err = check(dir)
  assert_equal [1, ""], [status, err]
  assert_equal "#{SHOW}:4:14: error: ", out[/\A.*? error: /]
  assert_includes out, " [template-syntax]\nnot checked: template-missing-partial, "
  assert out.end_with?(": #{SHOW} does not parse\n1 error, 0 warnings\n")
end

test "a template nothing renders, and a component's, are read too" do
  dir = copy("blog")
  edit(dir, "app/views/articles/_unused.html.erb") { "ok\n<% if @x %>\n" }
  edit(dir, "app/components/lost_component.html.erb") { "<%= 1 + %>\n" }
  edit(dir, "app/components/lost_component.rb") { "class LostComponent < Cybertrain::Component\nend\n" }
  _, report = json(dir)
  places = report["findings"].map { |finding| finding.values_at("rule", "file", "line") }
  assert_includes places, ["template-syntax", "app/views/articles/_unused.html.erb", 2]
  assert_includes places, ["template-syntax", "app/components/lost_component.html.erb", 1]
  assert_equal 2, places.count { |rule, _, _| rule == "template-syntax" }
end

test "the JSON of a finding has every key" do
  dir = copy("blog")
  edit(dir, SHOW) { |text| "#{text}<% if @article %>\n" }
  last = File.read(File.join(dir, SHOW)).lines.size
  status, report = json(dir)
  assert_equal 1, status
  assert_equal KEYS, report.keys
  assert_equal [1, "failed", nil], report.values_at("version", "status", "reason")
  # What the template that does not parse renders is not known, so every
  # other render is left alone, and the report says so.
  assert report["summary"].delete("unjudged").positive?
  assert_equal({ "errors" => 1, "warnings" => 0, "disabled" => 0 }, report["summary"])
  assert_equal OFF + [{ "rule" => "stale-lock", "reason" => "only `cybertrain check` looks" },
                      { "rule" => "stale-gen", "reason" => "only `cybertrain check` looks" }], report["skipped"].first(4)
  assert_equal [["#{SHOW} does not parse"], true],
               [report["skipped"].drop(4).map { |skip| skip["reason"] }.uniq,
                report["skipped"].any? { |skip| skip["rule"] == "template-missing-partial" }]
  assert_equal [{ "rule" => "template-syntax", "severity" => "error", "file" => SHOW, "line" => last, "column" => 4,
                  "message" => "'if' without 'end'", "did_you_mean" => [], "fixes" => [], "disable" => nil }], report["findings"]
end

test "a declaration gen refuses: gen's words, at its line, once" do
  dir = copy("blog")
  edit(dir, "app/models/article.rb") { |text| text.sub(/^class Article.*\n/) { "#{$&}  has_many :nopes\n" } }
  line = File.read(File.join(dir, "app/models/article.rb")).lines.index("  has_many :nopes\n") + 1
  [[], ["--freshness"]].each do |args|
    status, report = json(dir, *args)
    assert_equal 1, status
    found = report["findings"]
    assert_equal [["gen-refused", "app/models/article.rb", line]], found.map { |f| f.values_at("rule", "file", "line") }
    assert found[0]["message"].start_with?("has_many :nopes: Nope is not a model")
  end
end

test "what a package adds to gen and is not there: the package and the command, once" do
  add = "(cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.4)"
  needs = "needs require \"cybertrain/generator/agent\" in bin/gen.rb, from the package cybertrain-agent #{add}"
  without = PACKAGES.reject { |flag| File.file?(File.join(flag.delete_prefix("-I"), "cybertrain/generator/agent.rb")) }
  # The route needs it, and no line of bin/gen.rb has it.
  routed = copy("chat")
  edit(routed, "config/routes.rb") { |text| text.sub(/^(\s*)resources :\w+/) { "#{$1}resources :notes, agent: true\n#{$&}" } }
  status, out, err = check(routed, "--freshness", packages: without)
  assert_equal [1, "", 1], [status, err, out.scan("cybertrain spin add").size]
  assert_includes out, "config/routes.rb:1:1: error: agent: #{needs} [gen-refused]\n"

  # A mailbox needs another package's, and a job that names an error of it.
  add_mailbox = "(cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0)"
  mailbox = "needs require \"cybertrain/generator/mailbox\" in bin/gen.rb, from the package cybertrain-mailbox #{add_mailbox}"
  mailed = copy("chat")
  edit(mailed, "app/mailboxes/application_mailbox.rb") { "class ApplicationMailbox < Cybertrain::Mailbox::Base\nend\n" }
  status, out, err = check(mailed, "--freshness", packages: without)
  assert_equal [1, "", 1], [status, err, out.scan("cybertrain spin add").size]
  assert_includes out, "bin/gen.rb:1:1: error: app/mailboxes: #{mailbox} [gen-refused]\n"
  FileUtils.rm_r(File.join(mailed, "app/mailboxes"))
  edit(mailed, "app/jobs/late_job.rb") do
    "class LateJob < Cybertrain::Job::Base\n  retry_on Cybertrain::InboundMail::TooLarge\n\n  def perform(args)\n  end\nend\n"
  end
  status, out, err = check(mailed, "--freshness", packages: without)
  assert_equal [1, "", 1], [status, err, out.scan("cybertrain spin add").size]
  assert_includes out, "app/jobs/late_job.rb:1:1: error: Cybertrain::InboundMail::TooLarge #{mailbox} [gen-refused]\n"

  # The line is there and the package is not.
  lined = copy("chat")
  edit(lined, "bin/gen.rb") { |text| text.sub("\n", "\nrequire \"cybertrain/generator/agent\"\n") }
  status, out, err = check(lined, "--freshness", packages: without)
  assert_equal [1, "", 1], [status, err, out.scan("cybertrain spin add").size]
  assert_includes out, "bin/gen.rb:1:1: error: cannot load such file -- cybertrain/generator/agent; " \
                       "bin/gen.rb: require \"cybertrain/generator/agent\" needs the package cybertrain-agent #{add} [gen-refused]\n"

  # Another file is missing above that line: the package is not the reason.
  stopped = copy("chat")
  edit(stopped, "bin/gen.rb") { |text| text.sub("\n", "\nrequire \"nowhere\"\nrequire \"cybertrain/generator/agent\"\n") }
  status, out, err = check(stopped, "--freshness", packages: without)
  assert_equal [1, "", 0], [status, err, out.scan("cybertrain-agent").size]
  assert_includes out, "bin/gen.rb:1:1: error: cannot load such file -- nowhere [gen-refused]\n"

  # With the package nothing is said of it.
  package = File.join(ROOT, "agent-package")
  edit(package, "cybertrain/generator/agent.rb") do
    "class PackagedAgent < Cybertrain::Gen::Extension\n  def extension_name = \"agent\"\nend\n" \
      "Cybertrain::Gen::Extensions.register_extension(PackagedAgent.new)\n"
  end
  status, out, err = check(lined, "--freshness", packages: without + ["-I#{package}"])
  assert_equal [0, ""], [status, err]
  assert_match(/\Ano problems: .*\n\z/, out)
end

test "refusals of different kinds are all there, not the first alone" do
  dir = copy("blog")
  edit(dir, "app/models/article.rb") { |text| text.sub(/^class Article.*\n/) { "#{$&}  has_many :nopes\n" } }
  edit(dir, "config/routes.rb") { |text| "#{text}raise ArgumentError, \"no such route\"\n" }
  edit(dir, SHOW) { |text| "#{text}<% end %>\n" }
  _, report = json(dir)
  assert_equal [["app/models/article.rb", "gen-refused"], [SHOW, "template-syntax"], ["config/routes.rb", "gen-refused"]],
               report["findings"].map { |f| f.values_at("file", "rule") }
  assert_equal File.read(File.join(dir, "config/routes.rb")).lines.size, report["findings"].last["line"]
end

test "spin.lock and gen/ out of date: a finding each, with the command that repairs it" do
  dir = copy("blog")
  edit(dir, "gen/routes.rb") { |text| "#{text}# edited\n" }
  status, out, = check(dir, "--freshness", "--lock=stale")
  assert_equal 1, status
  assert_equal <<~TEXT, out
    gen/routes.rb:1:1: error: not what gen would write [stale-gen]
      fix: write gen/ again and commit it (cybertrain gen)
    spin.lock:1:1: error: not what `cybertrain spin lock` would write [stale-lock]
      fix: write it again and commit it (cybertrain spin lock)
    2 errors, 0 warnings
  TEXT
  _, report = json(dir, "--freshness", "--lock=stale")
  assert_equal OFF, report["skipped"]
  assert_equal ["cybertrain gen", "cybertrain spin lock"], report["findings"].map { |f| f["fixes"][0]["command"] }
  # Without --freshness neither is looked at.
  assert_equal [0, "", ""], check(dir)
end

test "--strict: a warning exits 1" do
  dir = copy("blog")
  edit(dir, "app/models/article.rb") { |text| "# cybertrain:disable template-syntax -- no\n#{text}" }
  status, out, = check(dir)
  assert_equal 0, status
  assert_equal <<~TEXT, out
    app/models/article.rb:1:1: warning: template-syntax cannot be disabled [unused-disable]
      fix: remove the comment
    0 errors, 1 warning
  TEXT
  assert_equal 1, check(dir, "--strict")[0]
end

test "arguments it does not take: exit 2, JSON when asked for" do
  dir = copy("blog")
  assert_equal [2, "", "cannot check: unknown argument --lock=old\n"], check(dir, "--lock=old")
  assert_equal [2, "", "cannot check: --format is json or text, not \"xml\"\n"], check(dir, "--format", "xml")
  reason = "there is no rule template-synta (did you mean template-syntax?)"
  assert_equal [2, "", "cannot check: #{reason}\n"], check(dir, "--enable=template-synta")
  status, report = json(dir, "--enable", "template-synta")
  assert_equal [2, KEYS, "unavailable", reason], [status, report.keys, report["status"], report["reason"]]
end

test "a Ruby without prism: exit 2 and the reason, in both formats" do
  dir = copy("blog")
  without = File.join(ROOT, "without-prism")
  FileUtils.mkdir_p(without)
  File.write(File.join(without, "prism.rb"), "raise LoadError, \"cannot load such file -- prism\"\n")
  reason = "Ruby #{RUBY_VERSION} has no prism (gem install prism)"
  ruby = ["-I#{without}"]
  assert_equal [2, "rules not checked: #{reason}\n", ""], check(dir, ruby: ruby)
  assert_equal [2, "cannot check: #{reason}\n", ""], check(dir, "--freshness", ruby: ruby)
  status, report = json(dir, ruby: ruby)
  assert_equal [2, KEYS, "unavailable", reason], [status, report.keys, report["status"], report["reason"]]
end

test "a rule stopped by what should not be so: never passed, never `no problems`" do
  dir = copy("blog")
  # Only what its bin/gen.rb needs: without that gen refuses, a finding.
  gen_only = PACKAGES.select { |flag| File.file?(File.join(flag.delete_prefix("-I"), "cybertrain/generator/agent.rb")) }
  assert_equal 1, gen_only.size
  status, report = json(dir, packages: gen_only)
  assert_equal [0, "incomplete", []], [status, report["status"], report["findings"]]
  status, out, = check(dir, "--freshness", packages: gen_only)
  assert_equal 0, status
  refute out.include?("no problems")
  assert_includes out, "not checked: i18n-missing-argument, i18n-missing-key, i18n-locale-gap, i18n-argument-mismatch: "
  assert_match(/nothing found, but only \d+ of \d+ rules checked everything\n\z/, out)
end

test "Ruby that does not parse, in app, lib, config and bin; not a template of a generator's, nor a test" do
  dir = copy("blog")
  files = %w[app/models/tag.rb bin/tool.rb config/more.rb lib/x.rb]
  (files + %w[lib/tasks/templates/x.rb test/x_test.rb]).each { |file| edit(dir, file) { "x = 1\ndef x(\n" } }
  status, report = json(dir)
  assert_equal [1, "failed"], [status, report["status"]]
  assert_equal files.map { |file| [file, "ruby-syntax", "error", nil] }.sort,
               report["findings"].map { |f| f.values_at("file", "rule", "severity", "disable") }.sort
end

test "what config/routes.rb and db/schema.rb print goes to stderr" do
  dir = copy("blog")
  edit(dir, "config/routes.rb") { |text| "puts \"drawing\"\nSTDOUT.puts \"it\"\nsystem \"echo out\"\n#{text}" }
  status, out, err = check(dir, "--format=json")
  assert_equal [0, "passed"], [status, JSON.parse(out)["status"]]
  assert_equal %w[drawing it out], err.lines.map(&:chomp).uniq
end

test "an exit, an abort or any error there: gen refuses it, at its line" do
  { "exit" => "it calls exit, which ends gen", "abort \"no\"" => "it ends gen: no", "throw :x" => "uncaught throw :x",
    "raise NotImplementedError, \"later\"" => "later" }.each do |code, message|
    dir = copy("blog")
    edit(dir, "config/routes.rb") { |text| "#{code}\n#{text}" }
    [[], ["--freshness"]].map { |args| Thread.new { json(dir, *args) } }.map(&:value).each do |status, report|
      assert_equal [1, [["gen-refused", "config/routes.rb", 1, message]]],
                   [status, report["findings"].map { |f| f.values_at("rule", "file", "line", "message") }]
    end
  end
end

test "an environment gen refuses: at its file, once" do
  dir = copy("blog")
  File.write(File.join(dir, "config/environments/local.rb"), "Cybertrain.configure { |c| }\n")
  [[], ["--freshness"]].map { |args| Thread.new { json(dir, *args) } }.map(&:value).each do |status, report|
    assert_equal [1, [["gen-refused", "config/environments/local.rb", 1, "'local' is a reserved environment name"]]],
                 [status, report["findings"].map { |f| f.values_at("rule", "file", "line", "message") }]
  end
end

test "an exception of Rails that CyberTrain has not: at its line, once; the names it has are fine everywhere" do
  service = <<~RUBY
    class Importer
      def self.run(flag)
        ActiveRecord::Base.transaction do
          raise ActiveRecord::Rollback unless ActiveModel::Type::Boolean.new.cast(flag)
          Article.create!(title: "")
        end
      rescue ActiveRecord::RecordInvalid => e
        e.record.errors.full_messages
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked, ActiveRecord::ConnectionNotEstablished
        []
      end
    end
  RUBY
  dir = copy("blog")
  File.write(File.join(dir, "app/models/importer.rb"), service)
  assert_equal [0, []], json(dir).then { |status, report| [status, report["findings"]] }
  File.write(File.join(dir, "app/models/importer.rb"), service.sub("Deadlocked", "QueryCanceled"))
  message = "CyberTrain has no ActiveRecord::QueryCanceled: a statement that ran out of its time or was " \
            "stopped raises ActiveRecord::StatementTimeout"
  [[], ["--freshness"]].map { |args| Thread.new { json(dir, *args) } }.map(&:value).each do |status, report|
    assert_equal [1, [["gen-refused", "app/models/importer.rb", 9, message]]],
                 [status, report["findings"].map { |f| f.values_at("rule", "file", "line", "message") }]
  end
  File.write(File.join(dir, "app/models/importer.rb"), "module ActiveRecord\n  class RecordNotFound < StandardError\n  end\nend\n")
  status, report = json(dir)
  assert_equal [1, ["gen-refused", "app/models/importer.rb", 2,
                    "ActiveRecord::RecordNotFound: remove this definition, or leave out the superclass: " \
                    "CyberTrain has the name"]],
               [status, report["findings"].first.values_at("rule", "file", "line", "message")]
end

test "environment files that would never run: once, with the line to add" do
  dir = copy("blog")
  edit(dir, "config/app.rb") { |text| text.sub(/^require_relative "\.\.\/gen\/environments"\n/, "") }
  _, report = json(dir, "--freshness")
  found = report["findings"].select { |f| f["rule"] == "gen-refused" }
  assert_equal ["config/environments/development.rb"], found.map { |f| f["file"] }
  assert found[0]["message"].end_with?("require_relative \"../gen/environments\"")
end

test "a link to nowhere: refused as gen does, or no matter to it" do
  runs = %w[app/models/gone.rb app/views/articles/gone.html.erb config/locales/gone.yml].map do |file|
    dir = copy("blog")
    File.symlink("/nowhere/x", File.join(dir, file))
    Thread.new { [file, *json(dir, "--freshness")] }
  end
  runs.map(&:value).each do |file, status, report|
    assert_equal [], report["skipped"].map { |skip| skip["reason"] }.grep(/bug/)
    assert_equal [file, []], [file, report["findings"].map { |f| f.values_at("rule", "file") } - [["gen-refused", file]]]
    assert_equal report["findings"].size, status
  end
end

test "TERM ends it, and the gen it runs" do
  dir = copy("blog")
  # Loaded by the check's gen too, a process of its own.
  edit(dir, "config/routes.rb") { |text| "File.write(\"pid-\#{Process.pid}\", \"\")\nsleep 60 if Dir.glob(\"pid-*\").size > 1\n#{text}" }
  pid = Process.spawn({ "RUBYOPT" => nil }, RbConfig.ruby, "-E", "UTF-8", "-I#{REPO}", *PACKAGES, "-I#{dir}",
                      File.join(REPO, "cybertrain/check.rb"), "--freshness", chdir: dir, %i[out err] => File::NULL)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
  now = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
  sleep 0.02 until Dir.glob("#{dir}/pid-*").size > 1 || now.call > deadline
  pids = Dir.glob("#{dir}/pid-*").map { |file| file[/\d+\z/].to_i }
  assert_equal [2, true], [pids.size, pids.include?(pid)]
  Process.kill(:TERM, pid)
  _, status = Process.wait2(pid)
  assert_equal 143, status.exitstatus
  gone = lambda do |one|
    Process.kill(0, one)
    File.read("/proc/#{one}/stat").match?(/\) Z/) # ended, and not yet collected
  rescue Errno::ESRCH, Errno::ENOENT
    true
  end
  sleep 0.02 until pids.all?(&gone) || now.call > deadline
  assert pids.all?(&gone), "gen's process ended too"
end

test "a failure of its own is 2, never 1" do
  dir = copy("blog")
  broken = File.join(ROOT, "broken")
  FileUtils.mkdir_p(File.join(broken, "cybertrain/check"))
  File.write(File.join(broken, "cybertrain/check/report.rb"), "raise \"broken\"\n")
  status, out, err = check(dir, ruby: ["-I#{broken}"])
  assert_equal [2, "", "rules not checked: RuntimeError: broken\n"], [status, out, err]
  status, report = json(dir, ruby: ["-I#{broken}"])
  assert_equal [2, KEYS, "unavailable", "RuntimeError: broken"], [status, report.keys, report["status"], report["reason"]]
end

test "without the framework's packages, the translations alone are not checked, and nothing fails" do
  dir = copy("blog")
  edit(dir, SHOW) { |text| "<%= render component: \"nope\" %><%= t(\"nope.gone\") %>\n#{text}" }
  status, report = json(dir, packages: [])
  assert_equal [1, ["template-component"], "failed"], [status, report["findings"].map { |f| f["rule"] }, report["status"]]
  assert_equal %w[i18n-missing-argument i18n-missing-key i18n-locale-gap i18n-argument-mismatch],
               report["skipped"].map { |skip| skip["rule"] } - %w[stale-lock stale-gen] - OFF.map { |skip| skip["rule"] }
end

Cybertrain::Test.run!
