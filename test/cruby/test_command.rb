require "cybertrain/test"
require "cybertrain/version"
require "cybertrain/check/command"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# `cybertrain test` and `cybertrain check` run for real on a new
# application, where there is no Spinel: PATH has a ruby and the system's
# tools and no spin. What each prints, its exit status, the refusal to
# empty a database that is not a test database, and what happens without a
# CRuby that can run the tests. The steps and their order are
# test/cli_test_command.rb's.

REPO = File.expand_path("../..", __dir__)
ROOT = File.realpath(Dir.mktmpdir("cybertrain-test-command"))
APP = File.join(ROOT, "shop")
HOME = File.join(ROOT, "home")
RUBY = RbConfig.ruby
at_exit { FileUtils.rm_rf(ROOT) }

# The `ruby` the command finds, and nothing else of its directory, where a
# spin could be.
BIN = File.join(ROOT, "bin")
FileUtils.mkdir_p(BIN)
File.write(File.join(BIN, "ruby"), "#!/bin/sh\nexec '#{RUBY}' \"$@\"\n")
File.chmod(0o755, File.join(BIN, "ruby"))
SYSTEM_PATH = "/usr/bin:/bin"

# The packages spin.lock pins, where the command keeps those it fetched:
# this program's own load path has them, so nothing is fetched.
FileUtils.mkdir_p(File.join(HOME, "packages"))
File.read(File.join(REPO, "spin.lock")).scan(/^\[lock\.([\w-]+)\]\n.*?^ref = "(\h+)"/m) do |name, sha|
  dir = $LOAD_PATH.map(&:to_s).find { |path| File.file?(File.join(path, "#{name}.rb")) }
  # The MySQL driver is not on test-cruby's load path; nothing here loads it.
  dir ||= File.join(ROOT, name).tap { |empty| FileUtils.mkdir_p(empty) }
  File.symlink(File.expand_path(dir), File.join(HOME, "packages", "#{name}-#{sha}"))
end

# Runs exe/cybertrain in dir: [status, stdout, stderr].
def cybertrain(*args, dir: APP, path: "#{BIN}:#{SYSTEM_PATH}", env: {})
  env = { "PATH" => path, "CYBERTRAIN_HOME" => HOME, "XDG_CACHE_HOME" => File.join(ROOT, "cache"),
          "CYBERTRAIN_ENV" => nil, "DATABASE_URL" => nil, "CYBERTRAIN_TEST_DATABASE" => nil, "RUBYOPT" => nil }.merge(env)
  out, err, status = Open3.capture3(env, RUBY, "-I", REPO, File.join(REPO, "exe/cybertrain"), *args, chdir: dir)
  [status.exitstatus, out, err]
end

RAN = "ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`\n"

status, out, err = cybertrain("new", "shop", "--path", REPO, "--skip-spin", dir: ROOT)
raise "cybertrain new failed: #{out}#{err}" unless status.zero?

test "there is no spin on the PATH these tests run with" do
  out, = Open3.capture2e({ "PATH" => "#{BIN}:#{SYSTEM_PATH}" }, "/bin/sh", "-c", "command -v spin spinel; echo end")
  assert_equal "end\n", out
end

test "cybertrain test generates and runs the application's tests, and says how it ran" do
  status, out, = cybertrain("test", "--unpinned")
  assert_equal [0, "test/integration/health_test.rb\n  ok   HealthTest: the health check answers\n\n" \
                   "1 test, 1 assertion, 0 failures\n#{RAN}"], [status, out]
  assert File.file?(File.join(APP, "gen/tests.rb"))
  refute File.exist?(File.join(APP, "build/test/tests"))
end

test "a failing test exits 1, and the last line is still how it ran" do
  path = File.join(APP, "test/models/sum_test.rb")
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, <<~RUBY)
    require "test_helper"

    class SumTest < ActiveSupport::TestCase
      test "one and one" do
        assert_equal 3, 1 + 1
      end

      test "two and two" do
        assert_equal 4, 2 + 2
      end
    end
  RUBY
  status, out, = cybertrain("test", "test/models")
  assert_equal 1, status
  assert_includes out, "2 tests, 2 assertions, 1 failure\n"
  assert out.end_with?(RAN)
  # The filter keeps the one that passes.
  status, out, = cybertrain("test", "-n", "/two and/")
  assert_equal 0, status
  assert_includes out, "1 test, 1 assertion, 0 failures\n"
  FileUtils.rm_rf(File.dirname(path))
end

test "bad arguments exit 2 with the usage" do
  status, out, = cybertrain("test", "--seed", "1")
  assert_equal [2, "usage: cybertrain test [--compiled] [--skip-check] [-O LEVEL] [--jobs=N] [--split-parts=N] [FILE|DIR ...] [-n NAME|-n /TEXT/]\nunknown option --seed\n"],
               [status, out]
end

test "a database that is not a test database is refused with 2 and left as it is" do
  mine = File.join(APP, "storage/mine.sqlite3")
  File.write(mine, "my data")
  status, out, err = cybertrain("test", env: { "CYBERTRAIN_TEST_DATABASE" => "storage/mine.sqlite3" })
  assert_equal 2, status
  assert_includes out + err, "cybertrain test refuses"
  refute out.include?(RAN)
  assert_equal "my data", File.read(mine)
  File.delete(mine)
end

test "gen's refusal is printed and exits 1" do
  one = File.join(APP, "test/a_test.rb")
  two = File.join(APP, "test/b_test.rb")
  [one, two].each { |path| File.write(path, "require \"test_helper\"\n\ndef helper = 1\n\ntest \"#{File.basename(path)}\" do\n  assert_equal 1, helper\nend\n") }
  status, out, = cybertrain("test")
  [one, two].each { |path| File.delete(path) }
  assert_equal 1, status
  assert_includes out, "test/b_test.rb:3: helper is also defined at test/a_test.rb:3"
  refute out.include?(RAN)
end

test "without a ruby that runs the preview: one line, exit 2, nothing compiled" do
  # Not SYSTEM_PATH: the system may have a ruby of its own.
  none = File.join(ROOT, "no-ruby")
  FileUtils.mkdir_p(none)
  status, out, = cybertrain("test", path: none)
  assert_equal [2, "preview unavailable: no ruby on PATH\n"], [status, out]

  { 4 => "Ruby cannot load fiddle (cybertrain doctor has the details)", 3 => "the ruby on PATH is older than 3.2",
    1 => "the ruby on PATH does not run" }.each do |code, reason|
    fake = File.join(ROOT, "fake#{code}")
    FileUtils.mkdir_p(fake)
    File.write(File.join(fake, "ruby"), "#!/bin/sh\nexit #{code}\n")
    File.chmod(0o755, File.join(fake, "ruby"))
    status, out, = cybertrain("test", path: "#{fake}:#{SYSTEM_PATH}")
    assert_equal [2, "preview unavailable: #{reason}\n"], [status, out]
  end
end

# Those that run when nothing is asked for.
RULES = Cybertrain::Check::Rules.all.count(&:on)
LOCK = File.join(APP, "spin.lock")
STALE_LOCK = "spin.lock:1:1: error: not what `cybertrain spin lock` would write [stale-lock]\n" \
             "  fix: write it again and commit it (cybertrain spin lock)\n"

test "check: spin.lock missing, current and edited; gen/ current and edited" do
  status, = cybertrain("test")
  assert_equal 0, status
  status, out, = cybertrain("check")
  assert_equal [1, "#{STALE_LOCK}1 error, 0 warnings\n"], [status, out]

  # What spin writes for a path dependency: its table, then those of the
  # packages it needs, as its own lock has them.
  File.write(LOCK, File.read(File.join(REPO, "spin.lock")).sub(
                     "don't edit me\n", "don't edit me\n\n[lock.cybertrain]\nversion = \"#{Cybertrain::VERSION}\"\npath = \"#{REPO}\"\n"
                   ))
  # The stand-in for the MySQL driver has no version of its own.
  File.write(File.join(ROOT, "spinel-mysql", "spin.toml"), "[package]\nversion = #{File.read(LOCK)[/spinel-mysql\]\nversion = (".*")/, 1]}\n") if File.directory?(File.join(ROOT, "spinel-mysql"))
  assert_equal [0, "no problems: spin.lock and gen/ are current, #{RULES} rules checked\n", ""], cybertrain("check")

  File.write(LOCK, "#{File.read(LOCK)}\n")
  File.write(File.join(APP, "gen/routes.rb"), "# edited\n")
  status, out, = cybertrain("check")
  assert_equal [1, "gen/routes.rb:1:1: error: not what gen would write [stale-gen]\n" \
                   "  fix: write gen/ again and commit it (cybertrain gen)\n" \
                   "#{STALE_LOCK}2 errors, 0 warnings\n"], [status, out]
  assert_equal "# edited\n", File.read(File.join(APP, "gen/routes.rb"))
end

test "gen: writes gen/ again, with no test/ and with a rule's error in the way" do
  broken_view = File.join(APP, "app/views/layouts/application.html.erb")
  view = File.read(broken_view)
  FileUtils.mv(File.join(APP, "test"), File.join(ROOT, "test-aside"))
  File.write(broken_view, "#{view}<%= render \"shared/gone\" %>\n")
  begin
    status, out, err = cybertrain("gen")
    assert_equal [0, ""], [status, err]
    assert_includes out, "gen/routes.rb"
    refute File.read(File.join(APP, "gen/routes.rb")) == "# edited\n"
    status, out, = cybertrain("check", "--format=text")
    assert_equal 1, status
    refute out.include?("[stale-gen]")
    assert_includes out, "[template-missing-partial]"
  ensure
    File.write(broken_view, view)
    FileUtils.mv(File.join(ROOT, "test-aside"), File.join(APP, "test"))
  end
  assert_equal 0, cybertrain("gen")[0]
end

test "TERM to check ends the program that checks" do
  routes = File.join(APP, "config/routes.rb")
  text = File.read(routes)
  noted = File.join(ROOT, "rules-pid")
  File.write(routes, "File.write(#{noted.inspect}, Process.pid.to_s)\nsleep 60\n#{text}")
  begin
    env = { "PATH" => "#{BIN}:#{SYSTEM_PATH}", "CYBERTRAIN_HOME" => HOME, "XDG_CACHE_HOME" => File.join(ROOT, "cache"), "RUBYOPT" => nil }
    [%w[check], %w[test]].each do |args|
      FileUtils.rm_f(noted)
      pid = Process.spawn(env, RUBY, "-I", REPO, File.join(REPO, "exe/cybertrain"), *args, chdir: APP, %i[out err] => File::NULL)
      now = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      deadline = now.call + 30
      sleep 0.02 until (File.file?(noted) && !File.empty?(noted)) || now.call > deadline
      rules = File.read(noted).to_i
      Process.kill(:TERM, pid)
      _, status = Process.wait2(pid)
      refute status.success?
      gone = lambda do
        Process.kill(0, rules)
        File.read("/proc/#{rules}/stat").match?(/\) Z/) # ended, and not yet collected
      rescue Errno::ESRCH, Errno::ENOENT
        true
      end
      sleep 0.02 until gone.call || now.call > deadline
      assert_equal [args, true], [args, gone.call]
    end
  ensure
    File.write(routes, text)
  end
end

BROKEN = File.join(APP, "app/views/home/broken.html.erb")

# With a template that does not parse in the application.
def broken_template
  FileUtils.mkdir_p(File.dirname(BROKEN))
  File.write(BROKEN, "<p>\n<% if @x %>\n")
  yield
ensure
  File.delete(BROKEN)
end

FOUND = "app/views/home/broken.html.erb:2:4: error: 'if' without 'end' [template-syntax]\n" \
        "not checked: template-missing-partial, render-missing-template, template-strict-locals, template-unknown-helper, " \
        "template-helper-arguments, template-helper-for-ivar, route-unknown-helper, route-helper-arguments, " \
        "errors-each-pair, template-unknown-method, template-hash-key, form-field-dropped, form-missing-scope, form-unknown-field, template-unassigned-ivar, template-ignored-argument: app/views/home/broken.html.erb does not parse\n" \
        "1 error, 0 warnings\n" \
        "stopped by the errors above; --skip-check goes on without checking\n"

test "an error of the rules stops test and build before they start; --skip-check goes on" do
  # Where the toolchain would be looked for, had the build got there.
  nowhere = { "CYBERTRAIN_SPINEL_HOME" => File.join(ROOT, "nowhere") }
  broken_template do
    assert_equal [1, "", FOUND], cybertrain("test")
    assert_equal [1, "", FOUND], cybertrain("test", "--compiled", env: nowhere)
    assert_equal [1, "", FOUND], cybertrain("build", env: nowhere)
    status, out, = cybertrain("test", "--skip-check")
    assert_equal 0, status
    assert out.end_with?(RAN)
    status, out, err = cybertrain("build", "--skip-check", env: nowhere)
    assert_equal 1, status
    assert_includes out, "CYBERTRAIN_SPINEL_HOME"
    assert_equal "", err
  end
end

test "a build without a ruby for the rules says so in one line and goes on" do
  none = File.join(ROOT, "no-ruby")
  status, out, err = cybertrain("build", path: none, env: { "CYBERTRAIN_SPINEL_HOME" => File.join(ROOT, "nowhere") })
  assert_equal [1, "rules not checked: no ruby on PATH\n"], [status, err]
  assert_includes out, "CYBERTRAIN_SPINEL_HOME"
end

test "beside the compiled development loop the rules print their findings and nothing waits" do
  code = "require \"cybertrain/cli\"; include Cybertrain::CLI; CrubyTest.check_beside(\".\", TestCommand::Runner.new); puts \"on\""
  env = { "PATH" => "#{BIN}:#{SYSTEM_PATH}", "CYBERTRAIN_HOME" => HOME, "XDG_CACHE_HOME" => File.join(ROOT, "cache"), "RUBYOPT" => nil }
  broken_template do
    # capture3 returns once the rules, too, have closed stderr.
    out, err, = Open3.capture3(env, RUBY, "-I", REPO, "-e", code, chdir: APP)
    assert_equal ["on\n", FOUND.lines.first(3).join], [out, err]
  end
  out, err, = Open3.capture3(env.merge("PATH" => File.join(ROOT, "no-ruby")), RUBY, "-I", REPO, "-e", code, chdir: APP)
  assert_equal ["on\n", ""], [out, err]
end

test "check --format=json: one document on stdout, whatever happens" do
  broken_template do
    status, out, = cybertrain("check", "--format=json")
    report = JSON.parse(out)
    assert_equal [1, "failed"], [status, report["status"]]
    assert_includes report["findings"].map { |finding| finding["rule"] }, "template-syntax"
  end
  status, out, = cybertrain("check", "--format", "json", dir: ROOT)
  report = JSON.parse(out)
  assert_equal [2, "unavailable"], [status, report["status"]]
  assert report["reason"].start_with?("no spin.toml")
end

Cybertrain::Test.run!
