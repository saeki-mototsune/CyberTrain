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

# The framework's packages, on the load path as `spin flags` puts them there.
PACKAGES = %w[spinel-http spinel-telemetry].map do |name|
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
KEYS = %w[version status reason summary skipped findings].freeze

%w[blog chat].each do |example|
  test "examples/#{example} as it is: no finding, with every rule on" do
    dir = copy(example)
    assert_equal [0, "", ""], check(dir)
    count = Cybertrain::Check::Rules.all.size
    assert_equal [0, "no problems: spin.lock and gen/ are current, #{count} rules checked\n", ""], check(dir, "--freshness")
    enable = "--enable=#{%w[gen-refused template-syntax unknown-rule].join(",")}"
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
  assert_equal [{ "rule" => "stale-lock", "reason" => "only `cybertrain check` looks" },
                { "rule" => "stale-gen", "reason" => "only `cybertrain check` looks" }], report["skipped"].first(2)
  assert_equal [["#{SHOW} does not parse"], true],
               [report["skipped"].drop(2).map { |skip| skip["reason"] }.uniq,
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
      fix: write gen/ again (`cybertrain test` does, first) and commit it (cybertrain test)
    spin.lock:1:1: error: not what `cybertrain spin lock` would write [stale-lock]
      fix: write it again and commit it (cybertrain spin lock)
    2 errors, 0 warnings
  TEXT
  _, report = json(dir, "--freshness", "--lock=stale")
  assert_equal [], report["skipped"]
  assert_equal ["cybertrain test", "cybertrain spin lock"], report["findings"].map { |f| f["fixes"][0]["command"] }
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

test "a failure of its own is 2, never 1" do
  dir = copy("blog")
  broken = File.join(ROOT, "broken")
  FileUtils.mkdir_p(File.join(broken, "cybertrain/check"))
  File.write(File.join(broken, "cybertrain/check/report.rb"), "raise \"broken\"\n")
  status, out, err = check(dir, ruby: ["-I#{broken}"])
  assert_equal [2, "", "rules not checked: RuntimeError: broken\n"], [status, out, err]
end

test "without the framework's packages, the translations alone are not checked, and nothing fails" do
  dir = copy("blog")
  edit(dir, SHOW) { |text| "<%= render component: \"nope\" %><%= t(\"nope.gone\") %>\n#{text}" }
  status, report = json(dir, packages: [])
  assert_equal [1, ["template-component"]], [status, report["findings"].map { |f| f["rule"] }]
  assert_equal %w[i18n-missing-argument i18n-missing-key], report["skipped"].map { |skip| skip["rule"] } - %w[stale-lock stale-gen]
end

Cybertrain::Test.run!
