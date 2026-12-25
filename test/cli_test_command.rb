require "tmpdir"
require "cybertrain/test"
require "cybertrain/cli"
require_relative "support/file_tree"

# `cybertrain test` without a compile: the arguments, checked before any
# step; under CRuby (the default) and with --compiled, the steps in order,
# gen's refusal, the exit status and the last line, which says how the tests
# ran; the rules that run first and
# `cybertrain check`; the compiled run's staleness against the
# application, the framework and the toolchain, and its compile command.
# CRuby-portable; the staleness tests call `spin flags`, so spin must be on
# PATH. test/cruby/test_command.rb runs the CRuby path for real.

ROOT = Dir.mktmpdir("cybertrain-cli-test-command")
APP = "#{ROOT}/app"
FRAMEWORK = "#{ROOT}/framework"

at_exit do
  Dir.chdir("/")
  FileTree.remove(ROOT)
end

def write(path, text)
  Cybertrain::CLI::Templates.mkdir_p(File.dirname(path))
  File.write(path, text)
end

# A framework stand-in (a package spin resolves by path) and an
# application depending on it.
write("#{FRAMEWORK}/spin.toml", "[package]\nname = \"cybertrain\"\nversion = \"0.0.1\"\n")
write("#{FRAMEWORK}/cybertrain.rb", "require \"cybertrain/core\"\n")
write("#{FRAMEWORK}/cybertrain/core.rb", "module Cybertrain\nend\n")
write("#{FRAMEWORK}/cybertrain/preview.rb", "# the preview\n")
write("#{FRAMEWORK}/cybertrain/check.rb", "# the rules\n")
write("#{APP}/spin.toml", "[package]\nname = \"shop\"\nversion = \"0.1.0\"\n\n[dependencies]\ncybertrain = { path = \"../framework\" }\n")
write("#{APP}/app/models/article.rb", "class Article\nend\n")
write("#{APP}/test/test_helper.rb", "require \"cybertrain/test_help\"\n")
write("#{APP}/test/models/article_test.rb", "require \"test_helper\"\n")
write("#{APP}/test/fixtures/articles.yml", "one:\n  title: x\n")
write("#{APP}/test/legacy.rb", "test \"a\" do\nend\n")

# Records the steps instead of running them; `stale` answers stale?,
# `status` is the test run's exit status, `rules_answer`'s the rules'.
class StubRunner < Cybertrain::CLI::TestCommand::Runner
  attr_reader :steps, :said, :told

  def initialize(stale, status)
    @stale = stale
    @status = status
    @ruby_problem = ""
    @packages = Cybertrain::CLI::Packages::Resolution.new("")
    @packages.add(FRAMEWORK)
    @packages.add(APP)
    @steps = Array.new(0) { "" }
    @said = Array.new(0) { "" }
    @told = Array.new(0) { "" }
    @check_ruby_problem = ""
    @rules_status = 0
  end

  # The rules' exit status, and what keeps their ruby from running.
  def rules_answer(status, problem = "")
    @rules_status = status
    @check_ruby_problem = problem
    nil
  end

  def check_ruby_problem
    @steps << "check: ruby?"
    @check_ruby_problem
  end

  def run_rules(root, command)
    @steps << command
    @rules_status
  end

  def tell(text)
    @told << text
    nil
  end

  # A `ruby` that cannot run the preview, and packages found otherwise.
  def ruby_fails(reason)
    @ruby_problem = reason
    nil
  end

  def packages_are(resolution)
    @packages = resolution
    nil
  end

  def ruby_problem
    @steps << "ruby?"
    @ruby_problem
  end

  def packages(root)
    @steps << "packages"
    @packages
  end

  def run_cruby_tests(root, command)
    @steps << command
    @status
  end

  def become(root, command)
    @steps << command
    @status
  end

  def ready?
    @steps << "ready"
    true
  end

  def run_step(root, command)
    @steps << command
    true
  end

  # gen's binary as it is; the steps when it is not are in
  # test/cli_tool_binary.rb.
  def tool_fresh?(root, tool)
    @steps << "fresh? #{tool}"
    true
  end

  def stale?(root, build)
    @steps << "stale?"
    @stale
  end

  def run_tests(root, argv)
    @steps << "run #{argv.join(" ")}"
    @status
  end

  def say(text)
    @said << text
    nil
  end
end

def files = Cybertrain::TestFiles.list(APP)

def parse(argv) = Cybertrain::Test::Args.parse(argv, files, APP)

# Waits past the filesystem's mtime granularity, then writes: the file is
# newer than anything written before.
def touch_later(path)
  sleep 0.02
  File.write(path, File.read(path))
end

def record_now = Cybertrain::CLI::TestCommand.inputs_record(APP, `cd #{APP} && spin flags`)

# A binary and the record a compile leaves beside it.
def build_binary
  write("#{APP}/build/test/tests", "binary\n")
  write("#{APP}/build/test/tests.inputs", record_now)
end

test "file, directory and option arguments" do
  assert_equal ["test/legacy.rb", "test/models/article_test.rb"], files
  assert_equal ["test/models/article_test.rb"], parse(["./test/models/article_test.rb"]).arg_files
  assert_equal ["test/models/article_test.rb"], parse(["#{APP}/test/models/article_test.rb"]).arg_files
  assert_equal ["test/models/article_test.rb"], parse(["test/models"]).arg_files
  assert_equal "", parse(["test/models", "-n", "/title/"]).arg_error
  assert_equal "no test file at test/modles", parse(["test/modles"]).arg_error
  assert_equal "-n needs a name or /text/", parse(["-n"]).arg_error
  assert_equal "unknown option --seed", parse(["--seed", "1"]).arg_error
end

test "the files of test/system/ run only when they are named" do
  list = ["test/models/article_test.rb", "test/system/articles_test.rb"]
  all = Cybertrain::Test::Args.parse([], list, APP)
  assert all.keep?("test/models/article_test.rb", "t", "test_t")
  refute all.keep?("test/system/articles_test.rb", "t", "test_t")
  refute Cybertrain::Test::Args.parse(["-n", "t"], list, APP).keep?("test/system/articles_test.rb", "t", "test_t")
  named = Cybertrain::Test::Args.parse(["test/system/articles_test.rb"], list, APP)
  assert_equal "", named.arg_error
  assert named.keep?("test/system/articles_test.rb", "t", "test_t")
end

test "-n /TEXT/ with a regexp character, FILE:LINE and -- are answered for what they are" do
  assert_equal "-n /^test_create/: the text between the slashes is a plain substring of the test name, not a regexp " \
               "(^ would be looked for as itself); write the text to look for (-n /test_create/)",
               parse(["-n", "/^test_create/"]).arg_error
  assert_equal "-n /a.*b|c$/: the text between the slashes is a plain substring of the test name, not a regexp " \
               "(* would be looked for as itself); write the text to look for (-n /a.bc/)",
               parse(["-n", "/a.*b|c$/"]).arg_error
  assert_equal "-n /^$/: the text between the slashes is a plain substring of the test name, not a regexp " \
               "(^ would be looked for as itself); write the text to look for",
               parse(["-n", "/^$/"]).arg_error
  # Taken as themselves: test names hold them.
  assert_equal "v1.2 (draft)?", parse(["-n", "/v1.2 (draft)?/"]).arg_pattern
  assert_equal "line filters are not supported; give the file, and -n for the name", parse(["test/models/article_test.rb:14"]).arg_error
  assert_equal "line filters are not supported; give the file, and -n for the name", parse(["./test/legacy.rb:1"]).arg_error
  assert_equal "no test file at test/nope.rb:3", parse(["test/nope.rb:3"]).arg_error
  # `--` ends the options: what follows is a file or directory.
  assert_equal "", parse(["--", "test/legacy.rb"]).arg_error
  assert_equal ["test/legacy.rb"], parse(["-n", "a", "--", "test/legacy.rb"]).arg_files
  assert_equal "no test file at -n", parse(["--", "-n", "a"]).arg_error
  # filtered? (the bundle prints that nothing matched only under a filter).
  refute parse(Array.new(0) { "" }).filtered?
  assert parse(["test/legacy.rb"]).filtered?
  assert parse(["-n", "a"]).filtered?
  assert parse(["-n", "/a/"]).filtered?
end

test "a test's method name: ASCII as Rails' rule, any other character as _u<hex>_" do
  args = Cybertrain::Test::Args
  assert_equal "test_shows_an_article", args.method_for("shows an article")
  assert_equal "test_a_b_c_", args.method_for("a-b.c?")
  assert_equal "test__u30ed__u30b0__u30a4__u30f3__u3067__u304d__u308b_", args.method_for("ログインできる")
  assert_equal "test__u30ed__u30b0__u30a2__u30a6__u30c8__u3059__u308b_", args.method_for("ログアウトする")
  assert_equal "test_caf_ue9__x", args.method_for("café x")
  assert_equal "test__ue9__", args.method_for("é!")
  assert_equal "test__u1f600_", args.method_for("😀")
  # A byte that starts no well-formed sequence stands for itself.
  assert_equal "test_a_uff__ue3_b", args.method_for("a\xFF\xE3b")
  # The closing `_` keeps an escape from running into what follows.
  refute args.method_for("\u0E9A") == args.method_for("éa")
  assert_equal "test__ue9_a", args.method_for("éa")
  assert_equal "test__ue9a_", args.method_for("ບ")
  refute args.method_for("x_u3042") == args.method_for("xあ")
  # The literal text of an escape, underscore included, is the same name
  # (ASCII is kept as written); in one class gen refuses the pair.
  assert_equal args.method_for("x_u3042_"), args.method_for("xあ")
end

test "bad arguments print the usage and the reason, exit 2 and run no step" do
  runner = StubRunner.new(true, 0)
  assert_equal 2, Cybertrain::CLI::TestCommand.run(APP, ["--seed", "1"], runner)
  assert_equal ["usage: cybertrain test [--compiled] [--skip-check] [-O LEVEL] [--jobs=N] [--split-parts=N] [FILE|DIR ...] [-n NAME|-n /TEXT/]\nunknown option --seed"], runner.said
  assert_equal [], runner.steps
  runner = StubRunner.new(true, 0)
  assert_equal 2, Cybertrain::CLI::TestCommand.run(APP, ["test/modles"], runner)
  assert_equal ["usage: cybertrain test [--compiled] [--skip-check] [-O LEVEL] [--jobs=N] [--split-parts=N] [FILE|DIR ...] [-n NAME|-n /TEXT/]\nno test file at test/modles"], runner.said
  assert_equal [], runner.steps
end

RAN_CRUBY = "ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`"
LOAD = "-I'#{FRAMEWORK}' -I'#{APP}'"
CHECK_PROGRAM = "ruby -E UTF-8 #{LOAD} '#{FRAMEWORK}/cybertrain/check.rb'"
# What a run does first, unless --skip-check.
PRECHECK = ["check: ruby?", "packages", CHECK_PROGRAM]

test "by default gen and the tests run under CRuby: no toolchain, no compile" do
  runner = StubRunner.new(true, 1)
  assert_equal 1, Cybertrain::CLI::TestCommand.run(APP, ["test/models", "-n", "/it's/"], runner)
  assert_equal PRECHECK + ["ruby?", "packages", "ruby -E UTF-8 #{LOAD} bin/gen.rb",
                "ruby -E UTF-8 #{LOAD} -I gen/test -I test -r cybertrain/preview gen/tests.rb " \
                "'test/models' '-n' '/it'\\''s/'"], runner.steps
  assert_equal [RAN_CRUBY], runner.said
  runner = StubRunner.new(true, 0)
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, Array.new(0) { "" }, runner)
  assert_equal [RAN_CRUBY], runner.said
end

test "a run that never started (2: the database refused) says nothing of how it ran" do
  runner = StubRunner.new(false, 2)
  assert_equal 2, Cybertrain::CLI::TestCommand.run(APP, Array.new(0) { "" }, runner)
  assert_equal [], runner.said
  runner = StubRunner.new(false, 2)
  assert_equal 2, Cybertrain::CLI::TestCommand.run(APP, ["--compiled"], runner)
  assert_equal [], runner.said
end

# Why the CRuby run cannot be had is one line and exit status 2; it never
# becomes a compiled run.
def assert_unavailable(runner, reason)
  assert_equal 2, Cybertrain::CLI::TestCommand.run(APP, Array.new(0) { "" }, runner)
  assert_equal ["preview unavailable: #{reason}"], runner.said
  runner.steps.each { |step| assert (PRECHECK + ["ruby?"]).include?(step), step }
end

test "without a CRuby that runs the preview: the reason, exit 2, and no compile instead" do
  runner = StubRunner.new(true, 0)
  runner.ruby_fails("no ruby on PATH")
  assert_unavailable(runner, "no ruby on PATH")

  unpinned = Cybertrain::CLI::Packages::Resolution.new("")
  unpinned.refuse("spin.lock does not pin cybertrain: run `cybertrain spin lock`")
  runner = StubRunner.new(true, 0)
  runner.packages_are(unpinned)
  assert_unavailable(runner, "spin.lock does not pin cybertrain: run `cybertrain spin lock`")

  old = Cybertrain::CLI::Packages::Resolution.new("")
  old.add(APP)
  runner = StubRunner.new(true, 0)
  runner.packages_are(old)
  assert_unavailable(runner, "this application's cybertrain has no cybertrain/preview.rb")
end

# Fails gen only.
class FailingGen < StubRunner
  def run_step(root, command)
    @steps << command
    !command.end_with?("bin/gen.rb")
  end
end

test "gen's own failure under CRuby exits 1 and runs no test" do
  runner = FailingGen.new(true, 0)
  assert_equal 1, Cybertrain::CLI::TestCommand.run(APP, Array.new(0) { "" }, runner)
  assert_equal PRECHECK.size + 3, runner.steps.size
  assert_equal [], runner.said
end

test "--compiled and --skip-check are the command's own words: before `--`, not -n's value" do
  words = Cybertrain::CLI::TestCommand
  assert words.option?(["test/a.rb", "--compiled"], "--compiled")
  refute words.option?(["test/a.rb", "--compiled"], "--skip-check")
  refute words.option?(["-n", "--compiled"], "--compiled")
  refute words.option?(["--", "--compiled"], "--compiled")
  assert_equal ["test/a.rb", "-n", "--compiled", "--", "--compiled"],
               words.without_option(["--compiled", "test/a.rb", "-n", "--compiled", "--", "--compiled"], "--compiled")
end

test "an error of the rules stops either run before anything else, and --skip-check goes without them" do
  [["test/models"], ["--compiled"]].each do |argv|
    runner = StubRunner.new(false, 0)
    runner.rules_answer(1)
    assert_equal 1, Cybertrain::CLI::TestCommand.run(APP, argv, runner)
    assert_equal PRECHECK, runner.steps
    assert_equal [], runner.said
    assert_equal ["stopped by the errors above; --skip-check goes on without checking"], runner.told
  end
  runner = StubRunner.new(false, 0)
  runner.rules_answer(1)
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, ["--skip-check", "--compiled"], runner)
  assert_equal ["ready", "fresh? gen", "./build/bin/gen", "stale?", "run "], runner.steps
  assert_equal [], runner.told
end

test "rules that cannot run stop nothing, and one line says why" do
  # Their program ended without an answer, having said so itself.
  runner = StubRunner.new(false, 0)
  runner.rules_answer(2)
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, ["--compiled"], runner)
  assert_equal [], runner.told
  runner = StubRunner.new(false, 0)
  runner.rules_answer(0, "no ruby on PATH")
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, ["--compiled"], runner)
  assert_equal ["check: ruby?", "ready", "fresh? gen", "./build/bin/gen", "stale?", "run "], runner.steps
  assert_equal ["rules not checked: no ruby on PATH"], runner.told
  # A framework from before the rules.
  old = Cybertrain::CLI::Packages::Resolution.new("")
  old.add(APP)
  runner = StubRunner.new(false, 0)
  runner.packages_are(old)
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, ["--compiled"], runner)
  assert_equal ["rules not checked: this application's cybertrain has no cybertrain/check.rb"], runner.told
end

def build_of(argv) = Cybertrain::CLI::TestBuild.parse(argv)

test "-O, --jobs and --split-parts are taken out of the arguments, before `--` and not as -n's value" do
  build = build_of(["test/a.rb", "-O", "0", "--jobs=2", "-n", "-O0", "--split-parts=16", "--", "--jobs=3"])
  assert_equal ["test/a.rb", "-n", "-O0", "--", "--jobs=3"], build.build_argv
  assert_equal " -O 0 --jobs=2 --split-parts=16", build.build_words
  assert_equal "", build.build_problem(true)
  assert_equal " -O 0", build_of(["-O0"]).build_words
  # The last one counts, as with spinel.
  assert_equal " -O fast --jobs=4", build_of(["-O", "s", "--jobs=2", "-Ofast", "--jobs=4"]).build_words
  ["0", "1", "2", "3", "s", "g", "z", "fast"].each do |level|
    assert_equal "", build_of(["-O", level]).build_problem(true)
  end
  none = build_of(["test/a.rb", "-n", "x"])
  assert_equal ["test/a.rb", "-n", "x"], none.build_argv
  assert_equal "", none.build_words
  assert_equal "", none.build_problem(false)
end

# The command's answer to argv: exit 2, the usage and the reason, no step.
def assert_refused(reason, argv)
  runner = StubRunner.new(true, 0)
  assert_equal 2, Cybertrain::CLI::TestCommand.run(APP, argv, runner)
  assert_equal ["#{Cybertrain::Test::Args::USAGE}\n#{reason}"], runner.said
  assert_equal [], runner.steps
end

test "a value spinel has no meaning for is refused before any step" do
  levels = "the level is 0, 1, 2, 3, s, g, z or fast"
  assert_refused "-O needs a level: #{levels}", ["--compiled", "-O"]
  assert_refused "-O x: #{levels}", ["--compiled", "-O", "x"]
  assert_refused "-O 4: #{levels}", ["--compiled", "-O4"]
  assert_refused "-O test/legacy.rb: #{levels}", ["--compiled", "-O", "test/legacy.rb"]
  assert_refused "-O 0;true: #{levels}", ["--compiled", "-O", "0;true"]
  ["0", "-1", "x", "2x", "02", "", "1000000000"].each do |value|
    assert_refused "--jobs=#{value}: N is a whole number from 1", ["--compiled", "--jobs=#{value}"]
    assert_refused "--split-parts=#{value}: N is a whole number from 1", ["--compiled", "--split-parts=#{value}"]
  end
  assert_refused "--jobs needs its number in the same word: --jobs=N", ["--compiled", "--jobs", "2"]
  assert_refused "--split-parts needs its number in the same word: --split-parts=N", ["--compiled", "--split-parts"]
  # The first mistake is the one named.
  assert_refused "--jobs=x: N is a whole number from 1", ["--compiled", "--jobs=x", "-O", "y"]
end

test "without --compiled the options are refused: they would do nothing" do
  reason = "is about compiling the tests: add --compiled (without it they run under CRuby and nothing is compiled)"
  assert_refused "-O #{reason}", ["-O", "0"]
  assert_refused "-O #{reason}", ["test/models", "-O2", "--jobs=2"]
  assert_refused "--jobs #{reason}", ["--jobs=2"]
  assert_refused "--split-parts #{reason}", ["--split-parts=4"]
end

test "--compiled with the options: spinel gets them, the program does not" do
  runner = StubRunner.new(true, 0)
  argv = ["--compiled", "-O", "0", "--skip-check", "--jobs=2", "--split-parts=16", "test/models"]
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, argv, runner)
  assert_equal ["ready", "fresh? gen", "./build/bin/gen", "stale?",
                "spinel gen/tests.rb $(spin flags) -I gen/test -I test -O 0 --jobs=2 --split-parts=16 " \
                "-o build/test/tests",
                "run test/models"], runner.steps
  assert_equal ["ran compiled (build/test/tests)"], runner.said
end

test "--compiled: gen, the compile when stale, then the run with the arguments and its status" do
  runner = StubRunner.new(true, 1)
  assert_equal 1, Cybertrain::CLI::TestCommand.run(APP, ["test/models", "--compiled", "-n", "/title/"], runner)
  assert_equal PRECHECK + ["ready", "fresh? gen", "./build/bin/gen", "stale?", "spinel gen/tests.rb $(spin flags) -I gen/test -I test -o build/test/tests",
                "run test/models -n /title/"], runner.steps
  assert File.directory?("#{APP}/build/test")
  assert_equal ["ran compiled (build/test/tests)"], runner.said
  # The compile replaced the binary (the stub wrote none) and recorded its inputs.
  refute File.exist?("#{APP}/build/test/tests")
  assert_equal record_now, File.read("#{APP}/build/test/tests.inputs")
  refute File.exist?("#{APP}/build/test/tests.inputs.tmp")
end

# Fails the compile step only.
class FailingCompile < StubRunner
  def run_step(root, command)
    @steps << command
    !command.start_with?("spinel ")
  end
end

test "a failed compile exits 1, runs nothing and leaves no binary or record" do
  build_binary
  runner = FailingCompile.new(true, 0)
  assert_equal 1, Cybertrain::CLI::TestCommand.run(APP, ["--compiled"], runner)
  refute runner.steps.include?("run ")
  refute File.exist?("#{APP}/build/test/tests")
  refute File.exist?("#{APP}/build/test/tests.inputs")
  refute File.exist?("#{APP}/build/test/tests.inputs.tmp")
end

# The CLI passes root "."; an absolute file argument means the same as to
# the bundle, which parses against Dir.pwd.
test "from the application's directory, absolute and ./ file arguments" do
  Dir.chdir(APP)
  ["#{APP}/test/models/article_test.rb", "./test/models/article_test.rb", "#{APP}/test/models/"].each do |arg|
    runner = StubRunner.new(false, 0)
    assert_equal 0, Cybertrain::CLI::TestCommand.run(".", ["--compiled", arg], runner)
    assert_equal ["ready", "fresh? gen", "./build/bin/gen", "stale?", "run #{arg}"], runner.steps.last(5)
    assert_equal ["ran compiled (build/test/tests)"], runner.said
  end
  Dir.chdir(ROOT)
end

test "no compile when nothing is newer than the binary" do
  runner = StubRunner.new(false, 0)
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, ["-n", "test_a", "--compiled"], runner)
  assert_equal PRECHECK + ["ready", "fresh? gen", "./build/bin/gen", "stale?", "run -n test_a"], runner.steps
end

test "gen's refusal is printed and exits 1 without a compile or a run" do
  reason = "test/b.rb:3: new_client is also defined at test/a.rb:5; move shared helpers to test/support/ or into a test class"
  write("#{APP}/gen/tests.rb", "# gen/tests.rb: a header\n# Do not edit.\nabort(\"#{reason}\")\n")
  assert_equal reason, Cybertrain::CLI::TestCommand.refusal(APP)
  runner = StubRunner.new(true, 0)
  assert_equal 1, Cybertrain::CLI::TestCommand.run(APP, ["--compiled"], runner)
  assert_equal PRECHECK + ["ready", "fresh? gen", "./build/bin/gen"], runner.steps
  assert_equal [reason], runner.said
  runner = StubRunner.new(true, 0)
  assert_equal 1, Cybertrain::CLI::TestCommand.run(APP, Array.new(0) { "" }, runner)
  assert_equal PRECHECK + ["ruby?", "packages", "ruby -E UTF-8 #{LOAD} bin/gen.rb"], runner.steps
  assert_equal [reason], runner.said

  write("#{APP}/gen/tests.rb", '# header' + "\n" + 'abort("a:1: \"x\" \\\\ \#{y}\nz")' + "\n")
  assert_equal 'a:1: "x" \\ #{y}' + "\n" + "z", Cybertrain::CLI::TestCommand.refusal(APP)
  write("#{APP}/gen/tests.rb", "# header\nENV[\"CYBERTRAIN_ENV\"] = \"test\"\nabort(\"later\")\n")
  assert_equal "", Cybertrain::CLI::TestCommand.refusal(APP)
  File.delete("#{APP}/gen/tests.rb")
  assert_equal "", Cybertrain::CLI::TestCommand.refusal(APP)
end

test "an application without test files has 0 tests and runs no step" do
  empty = "#{ROOT}/empty"
  write("#{empty}/spin.toml", "[package]\nname = \"empty\"\n")
  runner = StubRunner.new(true, 0)
  assert_equal 0, Cybertrain::CLI::TestCommand.run(empty, Array.new(0) { "" }, runner)
  assert_equal ["0 tests, 0 assertions, 0 failures"], runner.said
  assert_equal [], runner.steps
end

test "stale? after an edit to a test, a model, gen's output or the framework, not after a run" do
  binary = "#{APP}/build/test/tests"
  FileTree.remove(binary)
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  write("#{APP}/gen/test/data.rb", "# the fixture rows\n")
  ["test/models/article_test.rb", "app/models/article.rb"].each do |rel|
    build_binary
    refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
    touch_later("#{APP}/#{rel}")
    assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  end
  # gen's output counts by content: written again as it was (`cybertrain
  # build` does that to gen/views.rb and gen/assets.rb) it is no reason to
  # compile; changed, added or removed it is.
  build_binary
  touch_later("#{APP}/gen/test/data.rb")
  refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
  File.write("#{APP}/gen/test/data.rb", "# other rows\n")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  build_binary
  write("#{APP}/gen/locales.rb", "# a dictionary\n")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  build_binary
  FileTree.remove("#{APP}/gen/locales.rb")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  # Not Ruby, so nothing the compiler reads: a fixture reaches it as
  # gen/test/data.rb, which gen rewrites when the rows change, and a view is
  # read when the bundle runs.
  write("#{APP}/app/views/articles/stale_probe.html.erb", "<p>probe</p>\n")
  build_binary
  ["test/fixtures/articles.yml", "app/views/articles/stale_probe.html.erb"].each do |rel|
    touch_later("#{APP}/#{rel}")
    refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
  end
  FileTree.remove("#{APP}/app/views/articles/stale_probe.html.erb")
  ["#{FRAMEWORK}/cybertrain/core.rb", "#{FRAMEWORK}/cybertrain.rb"].each do |path|
    build_binary
    refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
    touch_later(path)
    assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  end
  # What a run writes is no input: the database, logs, scratch files, the
  # binary's own directory, a release.
  build_binary
  sleep 0.02
  write("#{APP}/storage/test.sqlite3", "db")
  write("#{APP}/tmp/cache.rb", "x")
  write("#{APP}/build/test/other.rb", "x")
  write("#{APP}/dist/x.rb", "x")
  write("#{APP}/.github/workflows/ci.yml", "x")
  write("#{APP}/app/assets/application.css", "x")
  refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
end

test "stale? when the record of the binary's inputs is missing or differs" do
  binary = "#{APP}/build/test/tests"
  record = "#{binary}.inputs"
  build_binary
  refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
  File.delete(record)
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  write(record, "#{record_now}x\n")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  # A binary another compile command built (here one with `-O 0`) is
  # compiled again: the record holds the command.
  other = record_now.sub(" -o build/test/tests", " -O 0 -o build/test/tests")
  assert other != record_now, "the record names the compile command"
  write(record, other)
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)

  # A file under test/ that a test requires, deleted: no mtime is newer,
  # the record's list of test/**/*.rb differs.
  write("#{APP}/test/lib/shared.rb", "SHARED = 1\n")
  build_binary
  refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
  File.delete("#{APP}/test/lib/shared.rb")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  Dir.rmdir("#{APP}/test/lib")

  # Files older than the binary that change what it is built from: a
  # dependency pointed elsewhere (spin.toml, spin.lock), another framework
  # version, another framework checkout.
  build_binary
  toml = File.read("#{APP}/spin.toml")
  File.write("#{APP}/spin.toml", "#{toml}# repointed\n")
  File.utime(Time.at(0), Time.at(0), "#{APP}/spin.toml")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  File.write("#{APP}/spin.toml", toml)
  refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
  write("#{APP}/spin.lock", "[lock.cybertrain]\nref = \"abc\"\n")
  File.utime(Time.at(0), Time.at(0), "#{APP}/spin.lock")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  File.delete("#{APP}/spin.lock")
  write("#{FRAMEWORK}/cybertrain/version.rb", "VERSION = \"0.0.2\"\n")
  File.utime(Time.at(0), Time.at(0), "#{FRAMEWORK}/cybertrain/version.rb")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  build_binary
  refute Cybertrain::CLI::TestCommand.stale?(APP, binary)
  other = "#{ROOT}/framework2"
  write("#{other}/spin.toml", "[package]\nname = \"cybertrain\"\nversion = \"0.0.1\"\n")
  write("#{other}/cybertrain.rb", "")
  File.write("#{APP}/spin.toml", toml.sub("../framework", "../framework2"))
  File.utime(Time.at(0), Time.at(0), "#{APP}/spin.toml")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
  File.write("#{APP}/spin.toml", toml)
end

# Whether a binary built with the options `built` is compiled again by a run
# with the options `wanted`; the record is what a compile leaves.
def rebuilt?(built, wanted)
  FileTree.remove("#{APP}/build/test/tests")
  Cybertrain::CLI::TestCommand.compile_bundle(APP, build_of(built), StubRunner.new(true, 0))
  write("#{APP}/build/test/tests", "binary\n")
  Cybertrain::CLI::TestCommand.stale?(APP, "#{APP}/build/test/tests", build_of(wanted))
end

test "stale? when the binary was built with other options that change it" do
  none = Array.new(0) { "" }
  refute rebuilt?(none, none)
  assert rebuilt?(["-O", "0"], none)
  assert rebuilt?(none, ["-O", "0"])
  assert rebuilt?(["-O", "0"], ["-O", "2"])
  refute rebuilt?(["-O", "0"], ["-O0"])
  # Spinel's default level, named: the same binary, with the same record.
  refute rebuilt?(none, ["-O", "2"])
  refute rebuilt?(["-O", "2"], none)
  # Without --split-parts the jobs are the parts the C is cut into.
  assert rebuilt?(none, ["--jobs=2"])
  assert rebuilt?(["--jobs=2"], none)
  assert rebuilt?(["--jobs=2"], ["--jobs=4"])
  assert rebuilt?(["--split-parts=16"], none)
  assert rebuilt?(["--jobs=2", "--split-parts=16"], ["--jobs=2", "--split-parts=8"])
  # The jobs that compile the same parts change nothing, unless there are
  # more of them than parts or one, which never splits.
  refute rebuilt?(["--jobs=2", "--split-parts=16"], ["--jobs=4", "--split-parts=16"])
  refute rebuilt?(["--jobs=2", "--split-parts=4"], ["--jobs=4"])
  assert rebuilt?(["--jobs=2", "--split-parts=4"], ["--jobs=5", "--split-parts=4"])
  assert rebuilt?(["--jobs=2", "--split-parts=4"], ["--jobs=1", "--split-parts=4"])
  refute rebuilt?(["--jobs=1"], ["--jobs=1", "--split-parts=4"])
  # Spinel runs at most 64 jobs and cuts at most 256 parts.
  refute rebuilt?(["--jobs=64"], ["--jobs=100"])
  refute rebuilt?(["--jobs=2", "--split-parts=256"], ["--jobs=2", "--split-parts=300"])
end

test "without the options the record is what it was before there were any" do
  assert_equal record_now, Cybertrain::CLI::TestCommand.inputs_record(APP, `cd #{APP} && spin flags`, build_of(["-O2"]))
  assert record_now.start_with?("compile: spinel gen/tests.rb $(spin flags) -I gen/test -I test -o build/test/tests\nflags: ")
end

test "stale? after a source edited while the binary compiled" do
  binary = "#{APP}/build/test/tests"
  # The record is written when the compile starts, the binary at its end.
  write("#{binary}.inputs", record_now)
  touch_later("#{APP}/app/models/article.rb")
  sleep 0.02
  write(binary, "binary\n")
  assert Cybertrain::CLI::TestCommand.stale?(APP, binary)
end

test "the framework roots are the -I directories of spin flags other than the application" do
  flags = "--strict-require -I /src/cybertrain -I #{APP} -I /src/other\n"
  assert_equal ["/src/cybertrain", "/src/other"], Cybertrain::CLI::TestCommand.framework_roots(APP, flags)
  # spin prints real paths (on macOS the temporary directory is under the
  # /var symlink).
  assert_equal [File.realpath(FRAMEWORK)], Cybertrain::CLI::TestCommand.framework_roots(APP, `cd #{APP} && spin flags`)
end

# LINK is a symlink to ROOT: LINK/app is the application spelled through it,
# as /var/... is /private/var/... on macOS.
LINK = "#{ROOT}/link"
system("ln -s #{ROOT} #{LINK}")

test "a path through a symlink means the same as its real spelling" do
  assert File.directory?("#{LINK}/app/test")
  real_model = "#{File.realpath(APP)}/test/models/article_test.rb"
  # Only the argument through the link, from the application's directory.
  Dir.chdir(APP)
  runner = StubRunner.new(false, 0)
  assert_equal 0, Cybertrain::CLI::TestCommand.run(".", ["#{LINK}/app/test/models/article_test.rb"], runner)
  assert_equal [RAN_CRUBY], runner.said
  # Only the root through the link.
  runner = StubRunner.new(false, 0)
  assert_equal 0, Cybertrain::CLI::TestCommand.run("#{LINK}/app", [real_model], runner)
  assert_equal [RAN_CRUBY], runner.said
  # Both, a directory.
  runner = StubRunner.new(false, 0)
  assert_equal 0, Cybertrain::CLI::TestCommand.run("#{LINK}/app", ["#{LINK}/app/test/models/"], runner)
  assert_equal [RAN_CRUBY], runner.said
  # The bundle's parser (root Dir.pwd) agrees.
  assert_equal ["test/models/article_test.rb"], Cybertrain::Test::Args.parse(["#{LINK}/app/test/models/article_test.rb"], files, APP).arg_files
  assert_equal ["test/models/article_test.rb"], Cybertrain::Test::Args.parse([real_model], files, "#{LINK}/app").arg_files
  # A path that does not exist keeps the spelling typed.
  assert_equal "no test file at #{LINK}/app/test/modles", Cybertrain::Test::Args.parse(["#{LINK}/app/test/modles"], files, APP).arg_error
  # The application's own -I is not a framework root, whichever spelling.
  assert_equal [File.realpath(FRAMEWORK)], Cybertrain::CLI::TestCommand.framework_roots("#{LINK}/app", `cd #{LINK}/app && spin flags`)
  assert_equal [File.realpath(FRAMEWORK)], Cybertrain::CLI::TestCommand.framework_roots("#{LINK}/app", "-I #{LINK}/framework -I #{APP}")
  Dir.chdir(ROOT)
end

test "the compile command" do
  assert_equal "spinel gen/tests.rb $(spin flags) -I gen/test -I test -o build/test/tests",
               Cybertrain::CLI::TestCommand.compile_command(APP)
end

test "the run passes each argument as one word and answers the binary's status" do
  write("#{APP}/build/test/tests", "#!/bin/sh\nprintf '%s|' \"$@\" > args.txt\nexit 3\n")
  File.chmod(0o755, "#{APP}/build/test/tests")
  argv = ["test/models", "-n", "it's a \"name\" $HOME"]
  assert_equal 3, Cybertrain::CLI::TestCommand::Runner.new.run_tests(APP, argv)
  assert_equal "test/models|-n|it's a \"name\" $HOME|", File.read("#{APP}/args.txt")
end

test "cybertrain test and check outside an application" do
  Dir.chdir(ROOT)
  assert_equal 1, Cybertrain::CLI.run(["test"])
  assert_equal 2, Cybertrain::CLI.run(["check"])
  assert_equal 2, Cybertrain::CLI.run(["check", "--format", "json"])
end

# What Packages found: the framework and the application, the lock current
# or not.
def packages_with(locked)
  found = Cybertrain::CLI::Packages::Resolution.new(locked)
  found.add(FRAMEWORK)
  found.add(APP)
  found
end

test "check: the framework's program, told what spin.lock is, and its exit status" do
  check = Cybertrain::CLI::CrubyTest
  runner = StubRunner.new(false, 0)
  runner.packages_are(packages_with(Cybertrain::CLI::Packages::HEADER))
  assert_equal 0, check.check(APP, Array.new(0) { "" }, runner)
  assert_equal ["check: ruby?", "packages", "#{CHECK_PROGRAM} '--freshness' '--lock=current'"], runner.steps
  assert_equal [], runner.said

  # Another lock than `spin lock` would write; the options go along.
  runner = StubRunner.new(false, 1)
  runner.packages_are(packages_with("edited"))
  assert check.check_option?("--format=text")
  assert_equal 1, check.check(APP, ["--format=json", "--strict", "--enable=it's"], runner)
  assert_equal "#{CHECK_PROGRAM} '--format=json' '--strict' '--enable=it'\\''s' '--freshness' '--lock=stale'", runner.steps.last
  assert_equal ["--format=json", "--enable=a,b", "--strict", "--format"],
               check.check_words(["--format", "json", "--enable", "a,b", "--strict", "--format"])
end

test "gen: the generator's source under CRuby, and its exit status; 2 without a CRuby" do
  runner = StubRunner.new(false, 1)
  assert_equal 1, Cybertrain::CLI::CrubyTest.write_gen(APP, runner)
  assert_equal ["check: ruby?", "packages", "ruby -E UTF-8 #{LOAD} bin/gen.rb"], runner.steps
  runner = StubRunner.new(false, 0)
  runner.rules_answer(0, "no ruby on PATH")
  assert_equal 2, Cybertrain::CLI::CrubyTest.write_gen(APP, runner)
  assert_equal ["cannot generate: no ruby on PATH"], runner.said
end

test "the rules' exit status, 2 when a signal ended them; in the application's directory" do
  runner = Cybertrain::CLI::TestCommand::Runner.new
  assert_equal 3, runner.run_rules(APP, "sh -c 'pwd -P > rules-ran; exit 3'")
  assert_equal File.realpath(APP), File.read("#{APP}/rules-ran").chomp
  assert_equal 2, runner.run_rules(APP, "sh -c 'kill -9 $$'")
end

# `check` without an answer: said once, exit 2.
def assert_cannot_check(runner, reason)
  assert_equal 2, Cybertrain::CLI::CrubyTest.check(APP, Array.new(0) { "" }, runner)
  assert_equal ["cannot check: #{reason}"], runner.said
  runner.steps.each { |step| assert ["check: ruby?", "packages"].include?(step), step }
end

test "check without a CRuby, packages or a framework that has the rules, or with other arguments: exit 2" do
  runner = StubRunner.new(false, 0)
  runner.rules_answer(0, "no ruby on PATH")
  assert_cannot_check(runner, "no ruby on PATH")

  unpinned = Cybertrain::CLI::Packages::Resolution.new("")
  unpinned.refuse("spin.lock does not pin cybertrain: run `cybertrain spin lock`")
  runner = StubRunner.new(false, 0)
  runner.packages_are(unpinned)
  assert_cannot_check(runner, "spin.lock does not pin cybertrain: run `cybertrain spin lock`")

  old = Cybertrain::CLI::Packages::Resolution.new("")
  old.add(APP)
  runner = StubRunner.new(false, 0)
  runner.packages_are(old)
  assert_cannot_check(runner, "this application's cybertrain has no cybertrain/check.rb")

  ["gen", "--format=xml", "--enable=", "--format"].each do |word|
    runner = StubRunner.new(false, 0)
    assert_equal 2, Cybertrain::CLI::CrubyTest.check(APP, [word], runner)
    assert_equal ["usage: cybertrain check [--format=json|text] [--strict] [--enable=RULE,...]"], runner.said
    assert_equal [], runner.steps
  end
end

test "check --format=json without an answer is JSON all the same" do
  runner = StubRunner.new(false, 0)
  runner.rules_answer(0, "a \"quoted\" \\ reason\nof two lines")
  assert_equal 2, Cybertrain::CLI::CrubyTest.check(APP, ["--format=json"], runner)
  assert_equal ["{\"version\":1,\"status\":\"unavailable\",\"reason\":\"a \\\"quoted\\\" \\\\ reason\\u000aof two lines\"," \
                "\"summary\":{\"errors\":0,\"warnings\":0,\"disabled\":0,\"unjudged\":0},\"skipped\":[],\"findings\":[]}"], runner.said
end

Cybertrain::Test.run!
