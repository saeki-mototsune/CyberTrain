require "cybertrain/test"
require "cybertrain/cli/dev_server"
require "cybertrain/http/server"
require "open3"
require "rbconfig"
require "socket"
require "stringio"
require "tmpdir"
require "fileutils"
require "timeout"

# `cybertrain server` under CRuby (cybertrain/cli/dev_server.rb): reading
# `spin flags`, the refusals at startup (a port in use, an application that
# does not load, a second supervisor, the leftovers of a killed one), and
# the driver loop with stand-in children. The driver runs in a process of
# its own, in a process group of its own, so that a test can send it (and
# its children) the signals a terminal sends. Ports are 0 or taken from a
# socket bound to 0. Every process a test starts is gone when it ends.
# CRuby only.

DevServer = Cybertrain::CLI::DevServer
REPO = File.expand_path("../..", __dir__)
# spinel-http and spinel-telemetry, which the framework requires: the -I
# directories script/test-cruby gives (the checkouts spin.lock pins).
SPINEL_HTTP = $LOAD_PATH.find { |dir| File.file?(File.join(dir, "spinel-http.rb")) } ||
              abort("test/cruby/dev_server.rb: spinel-http is not on the load path (run it with script/test-cruby)")
SPINEL_TELEMETRY = $LOAD_PATH.find { |dir| File.file?(File.join(dir, "spinel-telemetry.rb")) } ||
                   abort("test/cruby/dev_server.rb: spinel-telemetry is not on the load path (run it with script/test-cruby)")
RUBY_VERSION_ON_PATH = IO.popen(["ruby", "-e", "print RUBY_VERSION"], &:read)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# Whether the system shows a process's directory and whole arguments (Linux's
# /proc). Where it does not (macOS), in_root? answers true and a child is
# known by the exact line the supervisor spawns: the assertions that need a
# directory or a relative path run only with /proc.
PROC = File.directory?("/proc/self")

# What `cybertrain server` prints when it cannot bind its port: the HTTP
# layer's PortInUse message for `reason` (a PortInUse constant's name) and
# the hint Roles::ServerRunner.port_message adds to it (`stop the other
# server or set PORT` for IN_USE). ServerRunner loads only with the
# preview's FFI shim, so a child of its own computes it, from this checkout.
def framework_port_message(host, port, reason = "IN_USE")
  script = 'require "cybertrain/roles/server"; e = Cybertrain::PortInUse.new(ARGV[0], Integer(ARGV[1]), ' \
           "Cybertrain::PortInUse.const_get(ARGV[2])); print Cybertrain::Roles::ServerRunner.port_message(e)"
  out, status = Open3.capture2(RbConfig.ruby, "-E", "UTF-8", "-I", REPO, "-I", SPINEL_HTTP, "-I", SPINEL_TELEMETRY,
                               "-r", "cybertrain/preview", "-e", script, host, port.to_s, reason)
  raise "framework_port_message: the child failed (#{status.inspect}): #{out}" unless status.success?

  out
end

def wait_until(seconds = 5)
  deadline = now + seconds
  loop do
    done = yield
    return done if done || now > deadline

    sleep 0.02
  end
end

# Gone: no such process, or a zombie nobody has reaped yet.
def gone?(pid)
  Process.kill(0, pid)
  stat = IO.popen(["ps", "-o", "stat=", "-p", pid.to_s], &:read).strip
  stat.empty? || stat.start_with?("Z")
rescue Errno::ESRCH
  true
end

def port_free?(port)
  TCPServer.new("127.0.0.1", port).close
  true
rescue Errno::EADDRINUSE
  false
end

# --- the load path ------------------------------------------------------------

test "load_path takes the -I directories of spin flags, in order" do
  assert_equal ["/a", "/b"], DevServer.load_path("--strict-require -I /a -I /b\n")
  assert_equal ["/a"], DevServer.load_path("-I/a")
  assert_equal [], DevServer.load_path("--strict-require\n")
end

# What spin 2026.11.04 printed in an application "sp ace/blog x" depending
# on a framework checkout "fw copy" (both under the scratch directory):
# directories are printed as they are, unquoted, so a directory runs to the
# next flag.
test "load_path keeps directories whose names have spaces, as spin prints them" do
  flags = "--strict-require -I /tmp/scratchpad/fw copy -I /tmp/scratchpad/sp ace/blog x\n"
  assert_equal ["/tmp/scratchpad/fw copy", "/tmp/scratchpad/sp ace/blog x"], DevServer.load_path(flags)
end

# --- startup ------------------------------------------------------------------

# A stand-in application: spin.toml, and a bin/app.rb that answers
# dev-address with the port in the file "port" (0 without it) and otherwise
# records that it was started.
def with_app
  Dir.mktmpdir("dev-server-startup") do |root|
    root = File.realpath(root)
    File.write(File.join(root, "spin.toml"), "[package]\nname = \"app\"\nversion = \"0.1.0\"\n")
    Dir.mkdir(File.join(root, "bin"))
    File.write(File.join(root, "bin", "app.rb"), <<~RUBY)
      if ARGV[0] == "dev-address"
        port = File.exist?("port") ? File.read("port").strip : "0"
        puts "127.0.0.1 \#{port}"
      else
        File.write(File.join(Dir.pwd, "child-started"), "")
        sleep 30
      end
    RUBY
    yield root
  end
end

# DevServer.run in this process, with the toolchain and spin flags stood in
# for; returns the exit code and what it printed.
def run_server(root, argv = ["server"])
  out = StringIO.new
  saved = $stdout
  $stdout = out
  originals = %i[ensure_toolchain spin_flags].to_h { |name| [name, DevServer.method(name)] }
  DevServer.define_singleton_method(:ensure_toolchain) { true }
  DevServer.define_singleton_method(:spin_flags) { |_dir| "--strict-require -I #{REPO} -I #{root}\n" }
  # A regression that goes on to serve would block here: it fails instead.
  code = Timeout.timeout(20) { Dir.chdir(root) { DevServer.run(argv) } }
  [code, out.string]
ensure
  $stdout = saved
  originals&.each { |name, method| DevServer.define_singleton_method(name, method) }
end

# --- the framework's dev files ------------------------------------------------

# The installed gem, simulated: a directory with exactly the files
# cybertrain.gemspec lists, and a stand-in framework with the four dev files
# (copied from the checkout) and a cybertrain/preview.rb that does nothing.
# The probe runs `cybertrain server` from those alone (no RubyGems, no
# RUBYLIB, the checkout nowhere on the load path), with the toolchain check
# and `spin flags` stood in for, and prints where each cybertrain file came
# from, before the run, when spin flags is asked, and after it.
DEV_FILES = %w[supervision state_file watcher watched].freeze

PROBE = <<~'RUBY'
  gem_dir, framework = ARGV
  require "cybertrain/cli/dev_server"
  dev_server = Cybertrain::CLI::DevServer
  show = lambda do |label|
    $LOADED_FEATURES.grep(%r{/cybertrain/}).sort.each do |path|
      puts "#{label} #{path.sub(gem_dir, "GEM").sub(framework, "FRAMEWORK")}"
    end
  end
  show.call("required")
  dev_server.define_singleton_method(:ensure_toolchain) { true }
  dev_server.define_singleton_method(:spin_flags) do |root|
    show.call("flags")
    "--strict-require -I #{framework} -I #{root}\n"
  end
  Cybertrain::CLI.define_singleton_method(:run) do |argv|
    puts "compiled loop #{argv.join(" ")}"
    7
  end
  code = dev_server.run(["server", *ARGV[2..]])
  show.call("ran")
  puts "exit #{code}"
RUBY

def with_installed_gem
  Dir.mktmpdir("dev-server-gem") do |dir|
    dir = File.realpath(dir)
    gem_dir = File.join(dir, "gem")
    Gem::Specification.load(File.join(REPO, "cybertrain.gemspec")).files.each do |file|
      FileUtils.mkdir_p(File.dirname(File.join(gem_dir, file)))
      FileUtils.cp(File.join(REPO, file), File.join(gem_dir, file))
    end
    framework = File.join(dir, "framework")
    FileUtils.mkdir_p(File.join(framework, "cybertrain", "dev"))
    DEV_FILES.each do |file|
      FileUtils.cp(File.join(REPO, "cybertrain", "dev", "#{file}.rb"), File.join(framework, "cybertrain", "dev"))
    end
    File.write(File.join(framework, "cybertrain", "preview.rb"), "")
    File.write(File.join(dir, "probe.rb"), PROBE)
    yield dir, gem_dir, framework
  end
end

# Runs the probe in root; returns its output (stdout and stderr together).
# extra_env adds to (or overrides) the probe's environment.
def probe(dir, gem_dir, framework, root, *args, extra_env: {})
  env = { "RUBYLIB" => nil, "RUBYOPT" => nil }.merge(extra_env)
  command = [RbConfig.ruby, "--disable-gems", "-E", "UTF-8", "-I", gem_dir, File.join(dir, "probe.rb"), gem_dir, framework, *args]
  Open3.popen2e(env, *command, chdir: root, pgroup: true) do |stdin, out, waiter|
    stdin.close
    # A regression that goes on to serve would never end: it fails instead.
    unless waiter.join(20)
      Process.kill(:KILL, -waiter.pid)
      waiter.join
      return "probe did not end within 20 s:\n#{out.read}"
    end
    out.read
  end
end

test "the gem's files alone load the supervisor; the dev files come from the application's framework, after spin flags" do
  taken = TCPServer.new("127.0.0.1", 0)
  with_installed_gem do |dir, gem_dir, framework|
    with_app do |root|
      File.write(File.join(root, "port"), taken.addr[1].to_s)
      out = probe(dir, gem_dir, framework, root)
      refute out.include?("LoadError"), out
      # Stopped at the port, which this test holds: past the loading.
      assert_includes out, "error: #{framework_port_message("127.0.0.1", taken.addr[1])}"
      assert_includes out, "exit 1"
      lines = out.lines.map(&:chomp)
      required = lines.grep(/\Arequired /)
      refute required.empty?, out
      # Only the gem's files at require.
      assert_equal [], required.reject { |line| line.start_with?("required GEM/") }
      # No dev file before spin flags names the framework.
      assert_equal [], lines.grep(%r{\Aflags .*/cybertrain/dev/})
      ran = lines.grep(/\Aran /)
      DEV_FILES.each do |file|
        assert_includes ran, "ran FRAMEWORK/cybertrain/dev/#{file}.rb"
      end
      assert_equal [], ran.grep(%r{cybertrain/dev/}).reject { |line| line.start_with?("ran FRAMEWORK/") }
      # The supervisor's own files stay the gem's.
      assert_equal [], ran.grep(%r{cybertrain/cli/}).reject { |line| line.start_with?("ran GEM/") }
    end
  end
ensure
  taken&.close
end

# The probe's output without its where-loaded lines.
def said(out)
  out.lines.map(&:chomp).grep_v(/\A(required|flags|ran) /)
end

# A framework whose cybertrain/preview.rb is there but whose supervision
# contract is not (a release between the two).
test "a framework without cybertrain/dev/supervision.rb runs the compiled loop, after one line" do
  with_installed_gem do |dir, gem_dir, framework|
    FileUtils.rm(File.join(framework, "cybertrain", "dev", "supervision.rb"))
    with_app do |root|
      out = probe(dir, gem_dir, framework, root, "4000")
      assert_equal ["preview unavailable: this application's cybertrain (#{framework}) has no cybertrain/dev/supervision.rb; " \
                    "running the compiled loop",
                    "compiled loop server 4000 --spinel", "exit 7"], said(out)
      refute File.exist?(File.join(root, "tmp", "cybertrain-dev")), "the supervisor wrote nothing"
      refute File.exist?(File.join(root, "child-started")), "no child was started"
    end
  end
end

# An application pinned to a release older than the preview: neither file.
# preview.rb is checked first, so that release gets that line alone.
test "a framework without cybertrain/preview.rb runs the compiled loop, after one line" do
  with_installed_gem do |dir, gem_dir, framework|
    FileUtils.rm(File.join(framework, "cybertrain", "preview.rb"))
    with_app do |root|
      out = probe(dir, gem_dir, framework, root, "4000")
      line = "preview unavailable: this application's cybertrain (#{framework}) has no cybertrain/preview.rb; running the compiled loop"
      assert_equal [line, "compiled loop server 4000 --spinel", "exit 7"], said(out)
      FileUtils.rm(File.join(framework, "cybertrain", "dev", "supervision.rb"))
      out = probe(dir, gem_dir, framework, root)
      assert_equal [line, "compiled loop server --spinel", "exit 7"], said(out)
      refute File.exist?(File.join(root, "tmp", "cybertrain-dev")), "the supervisor wrote nothing"
      refute File.exist?(File.join(root, "child-started")), "no child was started"
    end
  end
end

# A `ruby` first on PATH (the children's) that cannot load fiddle: the real
# one, with a directory ahead of its own whose fiddle.rb raises the
# LoadError a Ruby built without libffi gives. Yields the PATH to use.
def without_fiddle
  Dir.mktmpdir("dev-server-nofiddle") do |dir|
    real = IO.popen(["sh", "-c", "command -v ruby"], &:read).strip
    FileUtils.mkdir_p(File.join(dir, "lib"))
    File.write(File.join(dir, "lib", "fiddle.rb"), "raise LoadError, 'cannot load such file -- fiddle'\n")
    FileUtils.mkdir_p(File.join(dir, "bin"))
    File.write(File.join(dir, "bin", "ruby"), "#!/bin/sh\nexec '#{real}' -I'#{File.join(dir, "lib")}' \"$@\"\n")
    File.chmod(0o755, File.join(dir, "bin", "ruby"))
    yield "#{File.join(dir, "bin")}:#{ENV.fetch("PATH")}"
  end
end

test "a ruby on PATH that cannot load fiddle runs the compiled loop, after one line; the framework is checked first" do
  with_installed_gem do |dir, gem_dir, framework|
    with_app do |root|
      without_fiddle do |path|
        out = probe(dir, gem_dir, framework, root, "4000", extra_env: { "PATH" => path })
        assert_equal ["preview unavailable: Ruby cannot load fiddle (cybertrain doctor has the details); running the compiled loop",
                      "compiled loop server 4000 --spinel", "exit 7"], said(out)
        refute File.exist?(File.join(root, "tmp", "cybertrain-dev")), "the supervisor wrote nothing"
        refute File.exist?(File.join(root, "child-started")), "no child was started"
        FileUtils.rm(File.join(framework, "cybertrain", "preview.rb"))
        out = probe(dir, gem_dir, framework, root, extra_env: { "PATH" => path })
        assert_equal ["preview unavailable: this application's cybertrain (#{framework}) has no cybertrain/preview.rb; running the compiled loop",
                      "compiled loop server --spinel", "exit 7"], said(out)
      end
    end
  end
end

# A child outside development is not supervised and binds the port itself,
# which the supervisor holds: such an environment gets the compiled loop, as
# before the preview. Checked first, before the framework and the Ruby.
test "CYBERTRAIN_ENV other than development runs the compiled loop, after one line; checked first" do
  with_installed_gem do |dir, gem_dir, framework|
    with_app do |root|
      FileUtils.rm(File.join(framework, "cybertrain", "preview.rb"))
      out = probe(dir, gem_dir, framework, root, "4000", extra_env: { "CYBERTRAIN_ENV" => "production" })
      assert_equal ["preview unavailable: CYBERTRAIN_ENV is production, and the preview serves development only; " \
                    "running the compiled loop",
                    "compiled loop server 4000 --spinel", "exit 7"], said(out)
      refute File.exist?(File.join(root, "tmp", "cybertrain-dev")), "the supervisor wrote nothing"
      refute File.exist?(File.join(root, "child-started")), "no child was started"
      out = probe(dir, gem_dir, framework, root, extra_env: { "CYBERTRAIN_ENV" => "development" })
      assert_equal ["preview unavailable: this application's cybertrain (#{framework}) has no cybertrain/preview.rb; running the compiled loop",
                    "compiled loop server --spinel", "exit 7"], said(out)
    end
  end
end

# The supervisor's own Ruby loads fiddle (the probe above runs it); only
# the children's is judged.
test "child_ruby asks the ruby on PATH for its version and whether it loads fiddle, in one run" do
  without_fiddle do |path|
    saved = ENV["PATH"]
    ENV["PATH"] = path
    begin
      assert_equal [RUBY_VERSION_ON_PATH, DevServer::NO_FIDDLE], DevServer.child_ruby
    ensure
      ENV["PATH"] = saved
    end
  end
  assert_equal [RUBY_VERSION_ON_PATH, nil], DevServer.child_ruby
end

# No ruby on PATH is its own cause, not a Ruby without fiddle (the
# supervisor itself runs on a ruby given by its full path).
test "no ruby on PATH runs the compiled loop, after one line that says so" do
  with_installed_gem do |dir, gem_dir, framework|
    with_app do |root|
      empty = File.join(dir, "empty-bin")
      Dir.mkdir(empty)
      out = probe(dir, gem_dir, framework, root, "4000", extra_env: { "PATH" => empty })
      assert_equal ["preview unavailable: no ruby on PATH; running the compiled loop",
                    "compiled loop server 4000 --spinel", "exit 7"], said(out)
      refute File.exist?(File.join(root, "tmp", "cybertrain-dev")), "the supervisor wrote nothing"
    end
  end
end

# A ruby that hangs (a version manager's shim stuck on a prompt) does not
# hang `cybertrain server`: the probe is killed, with what it started, after
# its bound, and the reason names the bound.
test "child_ruby gives up on a ruby that does not answer, and kills it with what it started" do
  Dir.mktmpdir("dev-server-ruby") do |dir|
    pids = File.join(dir, "pids")
    File.write(File.join(dir, "ruby"), "#!/bin/sh\nsleep 30 &\necho \"$$ $!\" > '#{pids}'\nwait\n")
    File.chmod(0o755, File.join(dir, "ruby"))
    saved = ENV["PATH"]
    ENV["PATH"] = "#{dir}:#{saved}"
    begin
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert_equal ["(unknown version)", "the ruby on PATH did not answer within 0.3 s"], DevServer.child_ruby(0.3)
      took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      assert took < 1.5, "child_ruby took #{took} s"
      File.read(pids).split.map(&:to_i).each do |pid|
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
        sleep 0.02 until DevServer.ended?(pid) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        assert DevServer.ended?(pid), "pid #{pid} of the probe is still running"
      end
    ensure
      ENV["PATH"] = saved
    end
  end
end

# A ruby that answers and exits, leaving something it started in the
# background with its STDOUT (a version manager's shim that forks a
# helper): the probe does not wait for that STDOUT to close, answers at
# once with what the ruby printed, and kills what it left.
test "child_ruby returns once its ruby has exited, and kills what that ruby left holding its output" do
  Dir.mktmpdir("dev-server-ruby") do |dir|
    pids = File.join(dir, "pids")
    File.write(File.join(dir, "ruby"), "#!/bin/sh\nsleep 30 &\necho \"$!\" > '#{pids}'\nprintf '3.9.9 fiddle'\nexit 0\n")
    File.chmod(0o755, File.join(dir, "ruby"))
    saved = ENV["PATH"]
    ENV["PATH"] = "#{dir}:#{saved}"
    begin
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert_equal ["3.9.9", nil], DevServer.child_ruby(5)
      took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      assert took < 1.5, "child_ruby took #{took} s"
      sleeper = File.read(pids).to_i
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
      sleep 0.02 until DevServer.ended?(sleeper) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      assert DevServer.ended?(sleeper), "the probe's background sleeper #{sleeper} is still running"
    ensure
      ENV["PATH"] = saved
    end
  end
end

# A `ruby` on PATH that is there but cannot be started is neither "no ruby"
# nor "cannot load fiddle": the line says what is wrong with it.
test "child_ruby names a ruby on PATH that cannot be started, and why" do
  Dir.mktmpdir("dev-server-ruby") do |dir|
    ruby = File.join(dir, "ruby")
    saved = ENV["PATH"]
    ENV["PATH"] = dir
    begin
      File.write(File.join(dir, "interpreter"), "not a program\n")
      File.write(ruby, "#!#{File.join(dir, "interpreter")}\n")
      File.chmod(0o755, ruby)
      assert_equal ["(unknown version)", "the ruby on PATH cannot be started (#{ruby}: Permission denied)"],
                   DevServer.child_ruby
      File.write(ruby, "#!#{File.join(dir, "no-such-interpreter")}\n")
      assert_equal ["(unknown version)",
                    "the ruby on PATH cannot be started (#{ruby}: its #! interpreter is missing (No such file or directory))"],
                   DevServer.child_ruby
      File.chmod(0o644, ruby)
      assert_equal ["(unknown version)", "the ruby on PATH cannot be started (#{ruby}: it is not executable)"],
                   DevServer.child_ruby
      File.delete(ruby)
      assert_equal ["(unknown version)", DevServer::NO_RUBY], DevServer.child_ruby
    ensure
      ENV["PATH"] = saved
    end
  end
end

test "bounded_run answers a pipe it cannot make as a failure, and keeps a bounded part of the output" do
  original = IO.singleton_class.instance_method(:pipe)
  IO.singleton_class.send(:define_method, :pipe) { |*_args| raise Errno::EMFILE }
  begin
    assert_equal ["Too many open files", :failed], DevServer.bounded_run(["sh", "-c", "exit 0"], 1)
    assert_equal ["(unknown version)", "the ruby on PATH cannot be started (Too many open files)"], DevServer.child_ruby
  ensure
    IO.singleton_class.send(:define_method, :pipe, original)
  end
  out, status = DevServer.bounded_run(["sh", "-c", "head -c 200000 /dev/zero; echo done >&2"], 5)
  assert_equal DevServer::BOUNDED_OUTPUT, out.bytesize
  assert status.success?
end

# CRuby raises TERM and HUP as a SignalException until `serve` traps them:
# the probe's ensure stops its process group, and the supervisor still ends
# by the signal.
test "a TERM or HUP during the probe of the children's ruby stops the probe's process group too" do
  Dir.mktmpdir("dev-server-ruby") do |dir|
    pids = File.join(dir, "pids")
    File.write(File.join(dir, "ruby"), "#!/bin/sh\nsleep 30 &\necho \"$$ $!\" > '#{pids}'\nwait\n")
    File.chmod(0o755, File.join(dir, "ruby"))
    probe = "require 'cybertrain/cli/dev_server'; Cybertrain::CLI::DevServer.child_ruby(30)"
    [:TERM, :HUP].each do |name|
      File.delete(pids) if File.exist?(pids)
      supervisor = Process.spawn({ "PATH" => "#{dir}:#{ENV.fetch("PATH")}" }, RbConfig.ruby, "-I", REPO, "-e", probe)
      begin
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
        sleep 0.02 until (File.exist?(pids) && File.read(pids).split.size == 2) ||
                         Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        started = File.read(pids).split.map(&:to_i)
        Process.kill(name, supervisor)
        _, status = Process.wait2(supervisor)
        assert_equal Signal.list[name.to_s], status.termsig
        started.each do |pid|
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
          sleep 0.02 until DevServer.ended?(pid) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          assert DevServer.ended?(pid), "pid #{pid} of the probe is still running after #{name}"
        end
      ensure
        begin
          Process.kill(:KILL, supervisor)
          Process.wait(supervisor)
        rescue SystemCallError
          nil
        end
      end
    end
  end
end

test "a port that is in use is refused with today's wording, before any child" do
  taken = TCPServer.new("127.0.0.1", 0)
  port = taken.addr[1]
  with_app do |root|
    File.write(File.join(root, "port"), port.to_s)
    code, out = run_server(root)
    assert_equal 1, code
    assert_includes out, "error: #{framework_port_message("127.0.0.1", port)}"
    refute File.exist?(File.join(root, "child-started")), "no child was started"
    refute File.exist?(File.join(root, "tmp", "cybertrain-dev", "supervisor.pid")), "no supervisor.pid is left"
  end
ensure
  taken&.close
end

test "a port argument overrides the application's port" do
  taken = TCPServer.new("127.0.0.1", 0)
  port = taken.addr[1]
  with_app do |root|
    code, out = run_server(root, ["server", port.to_s])
    assert_equal 1, code
    assert_includes out, "error: #{framework_port_message("127.0.0.1", port)}"
  end
ensure
  taken&.close
end

test "the supervisor's port messages are the ones `cybertrain server` prints, hint included" do
  # cli/dev_server.rb restates them (the gem does not ship the framework):
  # the supervisor's refusal and the compiled server's must not drift.
  assert_equal framework_port_message("127.0.0.1", 3000), "port 3000 on 127.0.0.1 #{DevServer::PORT_IN_USE}"
  assert_equal framework_port_message("127.0.0.1", 80, "PERMISSION_DENIED"), "port 80 on 127.0.0.1 #{DevServer::PORT_DENIED}"
end

test "a PORT that is not a number, or a word after it, is refused" do
  with_app do |root|
    code, out = run_server(root, ["server", "abc"])
    assert_equal 1, code
    assert_includes out, "error: PORT must be a number"
    code, out = run_server(root, ["server", "4000", "extra"])
    assert_equal 1, code
    assert_includes out, "error: unexpected argument 'extra'"
  end
end

# docs/design.md D89; test/cli_framework_version.rb has what is compared.
test "an application on another release of the framework is refused, with the ways out" do
  with_app do |root|
    File.write(File.join(root, "spin.toml"), "[package]\nname = \"app\"\nversion = \"0.1.0\"\n\n[dependencies]\n" \
      "cybertrain = { git = \"https://github.com/saeki-mototsune/cybertrain\", ref = \"v999.0.0\" }\n")
    File.write(File.join(root, "spin.lock"), "[lock.cybertrain]\nversion = \"999.0.0\"\n" \
      "git = \"https://github.com/saeki-mototsune/cybertrain\"\nref = \"#{"0" * 40}\"\n")
    code, out = run_server(root)
    assert_equal 1, code
    assert_includes out, "error: this application's framework is cybertrain 999.0.0 (spin.lock), but this cybertrain command is #{Cybertrain::VERSION}."
    assert_includes out, "gem install cybertrain -v 999.0.0"
    assert_includes out, "cybertrain spin lock"
    refute File.exist?(File.join(root, "child-started"))
  end
end

test "an application that does not load under CRuby is refused, naming --spinel" do
  with_app do |root|
    File.write(File.join(root, "bin", "app.rb"), "raise SyntaxError, 'unexpected end'\n")
    code, out = run_server(root)
    assert_equal 1, code
    assert_includes out, "error: "
    assert_includes out, "unexpected end"
    assert_includes out, "cybertrain server --spinel"
  end
end

# bin/app.rb requires gen/, which only gen writes: a gen/ that is missing
# or stale when the server starts is regenerated before the application is
# refused.
test "an application that loads only after gen is not refused: gen runs once and the address is asked again" do
  taken = TCPServer.new("127.0.0.1", 0)
  with_app do |root|
    File.write(File.join(root, "port"), taken.addr[1].to_s)
    File.write(File.join(root, "bin", "app.rb"), "require_relative '../gen/app'\n" + File.read(File.join(root, "bin", "app.rb")))
    File.write(File.join(root, "bin", "gen.rb"),
               "Dir.mkdir('gen') unless Dir.exist?('gen')\nFile.write('gen/app.rb', '# generated')\nFile.write('gen-ran', '')\n")
    code, out = run_server(root)
    # Past the address: it stops at the port, which this test holds.
    assert_equal 1, code
    assert_includes out, "error: #{framework_port_message("127.0.0.1", taken.addr[1])}"
    assert File.exist?(File.join(root, "gen-ran")), "gen ran"
  end
ensure
  taken&.close
end

test "under the build lock, or when gen fails too, the application that does not load is refused" do
  with_app do |root|
    File.write(File.join(root, "bin", "app.rb"), "require_relative '../gen/app'\n")
    File.write(File.join(root, "bin", "gen.rb"), "File.write('gen-ran', '')\nwarn 'gen: no such model'\nexit 1\n")
    code, out = run_server(root)
    assert_equal 1, code
    assert_includes out, "does not load under CRuby"
    assert_includes out, "bin/gen.rb failed too:\ngen: no such model"
    assert File.exist?(File.join(root, "gen-ran")), "gen ran"
    File.delete(File.join(root, "gen-ran"))
    FileUtils.mkdir_p(File.join(root, "tmp"))
    holder = Cybertrain::CLI::BuildLock.new(root)
    assert holder.take
    begin
      code, out = run_server(root)
    ensure
      holder.release_build_lock
    end
    assert_equal 1, code
    assert_includes out, "does not load under CRuby"
    refute File.exist?(File.join(root, "gen-ran")), "gen does not run under the lock"
  end
end

test "a second supervisor for the same application is refused" do
  # The port is held too, so that a supervisor that went past the check
  # stops at the port instead of serving.
  taken = TCPServer.new("127.0.0.1", 0)
  with_app do |root|
    File.write(File.join(root, "port"), taken.addr[1].to_s)
    Dir.mkdir(File.join(root, "fake"))
    File.write(File.join(root, "fake", "cybertrain"), "sleep 30\n")
    other = Process.spawn(RbConfig.ruby, File.join(root, "fake", "cybertrain"), "server", chdir: root)
    begin
      FileUtils.mkdir_p(File.join(root, "tmp", "cybertrain-dev"))
      File.write(File.join(root, "tmp", "cybertrain-dev", "supervisor.pid"), other.to_s)
      code, out = run_server(root)
      assert_equal 1, code
      assert_includes out, "error: a cybertrain server is already running here (pid #{other})"
      refute File.exist?(File.join(root, "child-started")), "no child was started"
      assert_equal other.to_s, File.read(File.join(root, "tmp", "cybertrain-dev", "supervisor.pid"))
    ensure
      Process.kill(:KILL, other)
      Process.wait(other)
    end
  end
ensure
  taken&.close
end

# A PID reused by another application's `cybertrain server`: its working
# directory is not this application's, so it does not refuse this one.
test "a cybertrain server in another directory is not a refusal" do
  taken = TCPServer.new("127.0.0.1", 0)
  with_app do |root|
    File.write(File.join(root, "port"), taken.addr[1].to_s)
    Dir.mktmpdir("dev-server-elsewhere") do |elsewhere|
      File.write(File.join(elsewhere, "cybertrain"), "sleep 30\n")
      other = Process.spawn(RbConfig.ruby, File.join(elsewhere, "cybertrain"), "server", chdir: elsewhere)
      begin
        FileUtils.mkdir_p(File.join(root, "tmp", "cybertrain-dev"))
        File.write(File.join(root, "tmp", "cybertrain-dev", "supervisor.pid"), other.to_s)
        wait_until { DevServer.command_line(other).include?("server") }
        if PROC
          refute DevServer.in_root?(other, root)
          code, out = run_server(root)
          # Past the check: it stops at the port, which this test holds.
          assert_equal 1, code
          assert_includes out, "error: #{framework_port_message("127.0.0.1", taken.addr[1])}"
          refute gone?(other), "the other application's server is left alone"
        else
          assert DevServer.in_root?(other, root), "without /proc the directory is not known"
        end
      ensure
        Process.kill(:KILL, other)
        Process.wait(other)
      end
    end
  end
ensure
  taken&.close
end

# Where the system does not show a process's directory, a `cybertrain
# server` command line is enough, as before.
test "without the process's directory a cybertrain server's command line is enough" do
  original = DevServer.method(:process_cwd)
  DevServer.define_singleton_method(:process_cwd) { |_pid| nil }
  assert DevServer.in_root?(1, "/srv/app")
ensure
  DevServer.define_singleton_method(:process_cwd, original)
end

test "a supervisor.pid naming a process that is not a cybertrain server is not a refusal" do
  taken = TCPServer.new("127.0.0.1", 0)
  with_app do |root|
    File.write(File.join(root, "port"), taken.addr[1].to_s)
    stranger = Process.spawn(RbConfig.ruby, "-e", "sleep 30")
    begin
      FileUtils.mkdir_p(File.join(root, "tmp", "cybertrain-dev"))
      File.write(File.join(root, "tmp", "cybertrain-dev", "supervisor.pid"), stranger.to_s)
      code, out = run_server(root)
      # Past the check: it stops at the port, which this test holds.
      assert_equal 1, code
      assert_includes out, "error: #{framework_port_message("127.0.0.1", taken.addr[1])}"
      refute gone?(stranger), "the stranger is left alone"
    ensure
      Process.kill(:KILL, stranger)
      Process.wait(stranger)
    end
  end
ensure
  taken&.close
end

test "a leftover child of this application is stopped; another process is left alone" do
  with_app do |root|
    dev = File.join(root, "tmp", "cybertrain-dev")
    FileUtils.mkdir_p(dev)
    leftover = Process.spawn(RbConfig.ruby, File.join(root, "bin", "app.rb"), "4000", chdir: root)
    stranger = Process.spawn(RbConfig.ruby, "-e", "sleep 30")
    begin
      assert wait_until { File.exist?(File.join(root, "child-started")) }
      File.write(File.join(dev, "child.pid"), stranger.to_s)
      DevServer.stop_leftover_child(root, "app", StringIO.new)
      refute gone?(stranger), "a process that is not this application's child is left alone"
      # Without /proc a child is known only by the line the supervisor
      # spawns (the tests "without /proc ..." below), not this one's.
      if PROC
        File.write(File.join(dev, "child.pid"), leftover.to_s)
        log = StringIO.new
        DevServer.stop_leftover_child(root, "app", log)
        assert gone?(leftover), "the leftover child is stopped"
        assert_includes log.string, "pid #{leftover}"
        refute File.exist?(File.join(dev, "child.pid"))
      end
    ensure
      [leftover, stranger].each do |pid|
        Process.kill(:KILL, pid)
      rescue Errno::ESRCH
        nil
      end
      [leftover, stranger].each { |pid| Process.wait(pid) }
    end
  end
end

# Identity by whole arguments: a process is this application's child only when it
# runs this application's bin/app.rb (a relative path resolved against the
# process's directory) or is its build/bin/app. Each case is a live process
# named by child.pid; startup stops it or leaves it alone.
test "only this application's bin/app.rb or build/bin/app is taken for a leftover child" do
  with_app do |root|
    dev = File.join(root, "tmp", "cybertrain-dev")
    FileUtils.mkdir_p(dev)
    FileUtils.mkdir_p(File.join(root, "build", "bin"))
    sleeper = "trap(:TERM) { exit 0 }\nsleep 30\n"
    File.write(File.join(root, "sleeper.rb"), sleeper)
    ["build/bin/app", "build/bin/appx"].each do |path|
      File.write(File.join(root, path), "#!#{RbConfig.ruby}\n#{sleeper}")
      File.chmod(0o755, File.join(root, path))
    end
    Dir.mktmpdir("dev-server-other") do |other|
      other = File.realpath(other)
      FileUtils.mkdir_p(File.join(other, "bin"))
      File.write(File.join(other, "bin", "app.rb"), sleeper)
      cases = [
        # [command, directory, stopped?]
        [[RbConfig.ruby, "-E", "UTF-8", "-I", root, "-r", "socket", "bin/app.rb", "4000"], root, true],
        [[RbConfig.ruby, File.join(root, "bin", "app.rb"), "4000"], other, true],
        [["build/bin/app", "4000"], root, true],
        [[File.join(root, "build", "bin", "app"), "4000"], other, true],
        # An editor-like process naming the file, another file, another
        # application's bin/app.rb, a binary whose name starts the same.
        [[RbConfig.ruby, "sleeper.rb", "bin/app.rb"], root, false],
        [[RbConfig.ruby, "-e", "sleep 30", "bin/app.rb"], root, false],
        [[RbConfig.ruby, "bin/app.rb", "4000"], other, false],
        [["build/bin/appx", "4000"], root, false]
      ]
      # Without /proc the directory a relative path is read against is not
      # known, and a child is recognised by the exact line the supervisor
      # spawns (the tests "without /proc ..." cover that): these cases need
      # /proc.
      cases = [] unless PROC
      cases.each do |command, dir, stopped|
        pid = Process.spawn(*command, chdir: dir, out: File::NULL)
        begin
          # Until the exec: a forked process shows this test's command line.
          mine = DevServer.command_line(Process.pid)
          wait_until { DevServer.command_line(pid) != mine }
          File.write(File.join(dev, "child.pid"), pid.to_s)
          DevServer.stop_leftover_child(root, "app", StringIO.new)
          if stopped
            assert gone?(pid), "stopped: #{command.join(" ")} in #{dir}"
          else
            refute gone?(pid), "left alone: #{command.join(" ")} in #{dir}"
          end
        ensure
          begin
            Process.kill(:KILL, pid)
          rescue Errno::ESRCH
            nil
          end
          Process.wait(pid)
        end
      end
    end
  end
end

test "only this application's `spin build NAME` is taken for a leftover build" do
  with_app do |root|
    dev = File.join(root, "tmp", "cybertrain-dev")
    FileUtils.mkdir_p(dev)
    Dir.mktmpdir("dev-server-other") do |other|
      other = File.realpath(other)
      spin = File.join(other, "spin")
      File.write(spin, "#!#{RbConfig.ruby}\nsleep 30\n")
      File.chmod(0o755, spin)
      cases = [
        [[spin, "build", "app", "--", "--incremental"], root, true],
        [[spin, "build", "app"], root, true],
        [[spin, "build", "app"], other, false],
        [[spin, "build", "apps"], root, false],
        [[spin, "run", "app"], root, false],
        [[RbConfig.ruby, "-e", "sleep 30", "spin", "build", "app"], root, false]
      ]
      # Without /proc a process's directory is not known (in_root? answers
      # true): the case in another directory needs /proc.
      cases.reject! { |_command, dir, _stopped| dir != root } unless PROC
      cases.each do |command, dir, stopped|
        pid = Process.spawn(*command, chdir: dir, pgroup: true)
        begin
          mine = DevServer.command_line(Process.pid)
          wait_until { DevServer.command_line(pid) != mine }
          File.write(File.join(dev, "build.pid"), pid.to_s)
          log = StringIO.new
          DevServer.stop_leftover_build(root, "app", log)
          if stopped
            assert gone?(pid), "stopped: #{command.join(" ")} in #{dir}"
            assert_includes log.string, "(pid #{pid})"
          else
            refute gone?(pid), "left alone: #{command.join(" ")} in #{dir}"
          end
          refute File.exist?(File.join(dev, "build.pid"))
        ensure
          begin
            Process.kill(:KILL, pid)
          rescue Errno::ESRCH
            nil
          end
          Process.wait(pid)
        end
      end
    end
  end
end

# A build left by a killed supervisor that has ended before the next start
# wrote its binary with nobody to stamp it: build.pid's own time is
# its launch, and the binary goes back to it, so that a save made while it
# ran is newer than the binary and the first build compiles it.
test "a build left by a killed supervisor that has since ended: the binary goes back to its launch, never forward" do
  with_app do |root|
    dev = File.join(root, "tmp", "cybertrain-dev")
    FileUtils.mkdir_p(dev)
    FileUtils.mkdir_p(File.join(root, "build", "bin"))
    ended = Process.spawn(RbConfig.ruby, "-e", "exit 0")
    Process.wait(ended)
    pid_file = File.join(dev, "build.pid")
    binary = File.join(root, "build", "bin", "app")
    launch = Time.at(Time.now.to_i - 60, 250_000_000, :nsec)
    File.write(pid_file, ended.to_s)
    File.utime(launch, launch, pid_file)
    File.write(binary, "binary")
    log = StringIO.new
    DevServer.stop_leftover_build(root, "app", log)
    assert File.mtime(binary) == launch, "set back to the launch: #{File.mtime(binary).to_r} is not #{launch.to_r}"
    refute File.exist?(pid_file)
    assert_equal "", log.string
    older = launch - 30
    File.utime(older, older, binary)
    File.write(pid_file, ended.to_s)
    File.utime(launch, launch, pid_file)
    DevServer.stop_leftover_build(root, "app", StringIO.new)
    assert File.mtime(binary) == older, "an older binary keeps its time"
    refute File.exist?(pid_file)
  end
end

# A live supervisor that the command-line check does not know (RubyGems'
# version selector `cybertrain _0.4.0_ server`, a wrapper script): its child
# and its build are not leftovers, and the second start is refused before
# it touches them.
FAKE_SUPERVISOR = <<~'RUBY'
  dev = File.join("tmp", "cybertrain-dev")
  pid = if ARGV.last == "child"
          Process.spawn(RbConfig.ruby, "bin/app.rb", "4000")
        else
          Process.spawn(File.join(Dir.pwd, "fake", "spin"), "build", "app", pgroup: true)
        end
  File.write(File.join(dev, ARGV.last == "child" ? "child.pid" : "build.pid"), pid.to_s)
  File.write("fake-ready", pid.to_s)
  sleep 30
RUBY

test "a child or build of a live supervisor whose command line is not recognised refuses the start and is left alone" do
  taken = TCPServer.new("127.0.0.1", 0)
  with_app do |root|
    File.write(File.join(root, "port"), taken.addr[1].to_s)
    dev = File.join(root, "tmp", "cybertrain-dev")
    FileUtils.mkdir_p(dev)
    FileUtils.mkdir_p(File.join(root, "fake"))
    File.write(File.join(root, "fake", "cybertrain"), FAKE_SUPERVISOR)
    File.write(File.join(root, "fake", "spin"), "#!#{RbConfig.ruby}\nsleep 30\n")
    File.chmod(0o755, File.join(root, "fake", "spin"))
    # The fake's child runs `ruby bin/app.rb 4000`, which only /proc tells
    # for this application's; its build is known by ps as well.
    (PROC ? ["child", "build"] : ["build"]).each do |what|
      File.delete(File.join(root, "fake-ready")) if File.exist?(File.join(root, "fake-ready"))
      fake = Process.spawn(RbConfig.ruby, File.join(root, "fake", "cybertrain"), "_0.4.0_", "server", what, chdir: root)
      started = nil
      begin
        File.write(File.join(dev, "supervisor.pid"), fake.to_s)
        assert wait_until { File.exist?(File.join(root, "fake-ready")) }, "the fake supervisor started its #{what}"
        started = File.read(File.join(root, "fake-ready")).to_i
        mine = DevServer.command_line(Process.pid)
        wait_until { DevServer.command_line(started) != mine && DevServer.command_line(started) != DevServer.command_line(fake) }
        refute DevServer.supervisor?(DevServer.command_line(fake)), "not known by its command line"
        code, out = run_server(root)
        assert_equal 1, code
        assert_includes out, "error: a cybertrain server is already running here (pid #{fake})"
        refute gone?(started), "the live supervisor's #{what} is left alone"
        assert File.exist?(File.join(dev, what == "child" ? "child.pid" : "build.pid")), "its PID file stays"
      ensure
        [started, fake].compact.each do |pid|
          Process.kill(:KILL, what == "build" && pid == started ? -pid : pid)
        rescue Errno::ESRCH
          nil
        end
        Process.wait(fake)
      end
    end
  end
ensure
  taken&.close
end

# The final KILL goes to the group only while it has a member: a leftover's
# leader is not this process's child, so once it is gone the group's id may
# be another group's.
test "stop_group sends no KILL to a group with no member left" do
  sent = []
  originals = %i[signal group_pids].to_h { |name| [name, DevServer.method(name)] }
  DevServer.define_singleton_method(:signal) { |pid, name| sent << [pid, name] }
  DevServer.define_singleton_method(:group_pids) { |_pgid| [] }
  DevServer.stop_group(4321, 0.05) { true }
  assert_equal [], sent
  DevServer.define_singleton_method(:group_pids) { |_pgid| [4321, 4322] }
  DevServer.stop_group(4321, 0.05) { true }
  assert_equal [[4322, :TERM], [-4321, :KILL]], sent
ensure
  originals&.each { |name, method| DevServer.define_singleton_method(name, method) }
end

# A ps that cannot list the groups (busybox's rejects -A and -o) is not a
# group with no member: group_pids says nil, and the final KILL then asks
# the group itself (signal 0), so a cancelled build still gets it, while a
# group with no member left still gets none.
test "stop_group's final KILL, where ps cannot list the group (busybox)" do
  Dir.mktmpdir("dev-server-busybox") do |dir|
    File.write(File.join(dir, "ps"), "#!/bin/sh\necho \"ps: invalid option -- 'A'\" >&2\nexit 1\n")
    File.chmod(0o755, File.join(dir, "ps"))
    saved = ENV["PATH"]
    ENV["PATH"] = "#{dir}:#{saved}"
    sent = []
    original = DevServer.method(:signal)
    DevServer.define_singleton_method(:signal) { |pid, name| sent << [pid, name] }
    group = Process.spawn("sleep", "30", pgroup: true)
    begin
      # ps could not list: not the same as a group with no member.
      assert_nil DevServer.group_pids(group)
      DevServer.stop_group(group, 0.05) { true }
      assert_equal [[-group, :KILL]], sent
    ensure
      Process.kill(:KILL, group)
      Process.wait(group)
    end
    sent.clear
    DevServer.stop_group(group, 0.05) { true }
    assert_equal [], sent
  ensure
    ENV["PATH"] = saved if saved
    DevServer.define_singleton_method(:signal, original) if original
  end
end

test "program finds a ruby interpreter's script after its options" do
  assert_equal ["bin/app.rb", ["4000"]],
               DevServer.program(["/usr/bin/ruby", "-E", "UTF-8", "-I/a", "-I", "/b c", "-r", "cybertrain/preview", "bin/app.rb", "4000"])
  assert_equal ["build/bin/app", ["4000"]], DevServer.program(["build/bin/app", "4000"])
  assert_equal ["x.rb", []], DevServer.program(["ruby3.3", "-w", "--", "x.rb"])
  assert_equal [nil, []], DevServer.program(["ruby", "-e", "sleep", "bin/app.rb"])
  assert_equal [nil, []], DevServer.program(["ruby", "-W0"])
  assert_equal [nil, []], DevServer.program([])
  # The long options that take their value as the next word.
  assert_equal ["bin/app.rb", ["4000"]], DevServer.program(["ruby", "--disable", "gems", "bin/app.rb", "4000"])
  assert_equal ["bin/app.rb", ["4000"]], DevServer.program(["ruby", "--enable", "frozen-string-literal", "bin/app.rb", "4000"])
  assert_equal ["bin/app.rb", ["4000"]],
               DevServer.program(["ruby", "--external-encoding", "UTF-8", "--internal-encoding", "UTF-8", "bin/app.rb", "4000"])
  assert_equal ["bin/app.rb", ["4000"]], DevServer.program(["ruby", "--dump", "insns", "bin/app.rb", "4000"])
  assert_equal ["bin/app.rb", ["4000"]], DevServer.program(["ruby", "--disable=gems", "bin/app.rb", "4000"])
end

# Without /proc (macOS) ps prints the arguments joined by spaces, and an -I
# directory may have one: the whole line is compared with what the
# supervisor spawns, from its first option on (a version manager may have
# replaced the program's name with its full path).
test "without /proc a leftover child is known by the line the supervisor spawned, spaces included" do
  dirs = ["/srv/my fw", "/srv/my app"]
  line = "ruby -E UTF-8 -I/srv/my fw -I/srv/my app -r cybertrain/preview bin/app.rb 4000"
  refute DevServer.program(line.split)[0] == "bin/app.rb", "split at spaces, the script is lost"
  assert DevServer.spawned_child_line?(line, "app", dirs)
  assert DevServer.spawned_child_line?(line.sub("ruby", "/opt/my rubies/3.3/bin/ruby").sub("4000", "39001"), "app", dirs)
  assert DevServer.spawned_child_line?("build/bin/app 4000", "app", dirs)
  refute DevServer.spawned_child_line?(line.sub("my app", "other app"), "app", dirs)
  refute DevServer.spawned_child_line?(line.sub(" 4000", ""), "app", dirs)
  refute DevServer.spawned_child_line?("#{line} extra", "app", dirs)
  refute DevServer.spawned_child_line?(line.sub("bin/app.rb", "bin/appx.rb"), "app", dirs)
  refute DevServer.spawned_child_line?("ruby -E UTF-8", "app", dirs)
  refute DevServer.spawned_child_line?("build/bin/appx 4000", "app", dirs)
  refute DevServer.spawned_child_line?("vim bin/app.rb", "app", dirs)
  refute DevServer.spawned_child_line?("", "app", dirs)
end

# The same through a real process and the real ps, /proc set aside.
test "without /proc a leftover child whose -I directory has a space is stopped" do
  with_app do |root|
    dev = File.join(root, "tmp", "cybertrain-dev")
    FileUtils.mkdir_p(dev)
    spaced = File.join(root, "a framework dir")
    FileUtils.mkdir_p(File.join(spaced, "cybertrain"))
    File.write(File.join(spaced, "cybertrain", "preview.rb"), "")
    dirs = [spaced, root]
    command = ["ruby"] + DevServer.cruby_child_args(dirs, "app") + ["4000"]
    original = DevServer.method(:proc_args)
    DevServer.define_singleton_method(:proc_args) { |_pid| nil }
    leftover = Process.spawn(*command, chdir: root)
    begin
      assert wait_until { File.exist?(File.join(root, "child-started")) }
      File.write(File.join(dev, "child.pid"), leftover.to_s)
      DevServer.stop_leftover_child(root, "app", StringIO.new, [root])
      refute gone?(leftover), "another load path is another application's child"
      File.write(File.join(dev, "child.pid"), leftover.to_s)
      DevServer.stop_leftover_child(root, "app", StringIO.new, dirs)
      assert gone?(leftover), "the leftover child is stopped"
    ensure
      DevServer.define_singleton_method(:proc_args, original)
      begin
        Process.kill(:KILL, leftover)
      rescue Errno::ESRCH
        nil
      end
      Process.wait(leftover)
    end
  end
end

# Where a process's directory cannot be read (no /proc), a relative path
# counts only when written as the supervisor spawns it.
test "without the process's directory a relative path must be the one the supervisor spawns" do
  original = DevServer.method(:process_cwd)
  DevServer.define_singleton_method(:process_cwd) { |_pid| nil }
  assert DevServer.names?(1, "bin/app.rb", "/srv/app", "bin/app.rb")
  refute DevServer.names?(1, "./bin/app.rb", "/srv/app", "bin/app.rb")
  refute DevServer.names?(1, "bin/appx.rb", "/srv/app", "bin/app.rb")
  assert DevServer.names?(1, "/srv/app/bin/../bin/app.rb", "/srv/app", "bin/app.rb")
  refute DevServer.names?(1, "/srv/other/bin/app.rb", "/srv/app", "bin/app.rb")
ensure
  DevServer.define_singleton_method(:process_cwd, original)
end

# `ps` cuts its output at $COLUMNS (or the terminal's width) unless told not
# to; the leftover's bin/app.rb comes after every -I directory.
test "a leftover child is recognised with COLUMNS=40 exported, through ps as well" do
  with_app do |root|
    dev = File.join(root, "tmp", "cybertrain-dev")
    FileUtils.mkdir_p(dev)
    dirs = (1..4).map { |i| File.join(root, "a-long-load-path-directory-#{i}") }
    command = [RbConfig.ruby, "-E", "UTF-8", *dirs.map { |dir| "-I#{dir}" }, "bin/app.rb", "4000"]
    saved = ENV["COLUMNS"]
    ENV["COLUMNS"] = "40"
    leftover = Process.spawn(*command, chdir: root)
    begin
      assert wait_until { File.exist?(File.join(root, "child-started")) }
      assert_equal command, DevServer.command_line(leftover)
      assert_equal command, DevServer.ps_command_line(leftover)
      # Stopping it needs /proc: this line is not the one the supervisor
      # spawns (no -r cybertrain/preview), which is all ps can go by.
      if PROC
        File.write(File.join(dev, "child.pid"), leftover.to_s)
        DevServer.stop_leftover_child(root, "app", StringIO.new)
        assert gone?(leftover), "the leftover child is stopped"
      end
    ensure
      ENV["COLUMNS"] = saved
      begin
        Process.kill(:KILL, leftover)
      rescue Errno::ESRCH
        nil
      end
      Process.wait(leftover)
    end
  end
end

test "a second supervisor is recognised with COLUMNS=40 exported" do
  taken = TCPServer.new("127.0.0.1", 0)
  with_app do |root|
    File.write(File.join(root, "port"), taken.addr[1].to_s)
    fake = File.join(root, "a-long-directory-name-that-pushes-the-command-past-forty-columns", "cybertrain")
    FileUtils.mkdir_p(File.dirname(fake))
    File.write(fake, "sleep 30\n")
    saved = ENV["COLUMNS"]
    ENV["COLUMNS"] = "40"
    other = Process.spawn(RbConfig.ruby, fake, "server", chdir: root)
    begin
      FileUtils.mkdir_p(File.join(root, "tmp", "cybertrain-dev"))
      File.write(File.join(root, "tmp", "cybertrain-dev", "supervisor.pid"), other.to_s)
      wait_until { DevServer.command_line(other).include?("server") }
      code, out = run_server(root)
      assert_equal 1, code
      assert_includes out, "error: a cybertrain server is already running here (pid #{other})"
    ensure
      ENV["COLUMNS"] = saved
      Process.kill(:KILL, other)
      Process.wait(other)
    end
  end
ensure
  taken&.close
end

# --- the driver ---------------------------------------------------------------

# The child stand-in: dev-address answers with the port in the file "port"
# (0 without it); with "leftover" it is a child a killed supervisor left,
# listening on a port of its own; otherwise it serves its kind's name on the
# inherited listener once ready. TERM ends it; INT, by default, too.
CHILD = <<~'RUBY'
  require "socket"
  kind = File.basename($PROGRAM_NAME) == "app.rb" ? "cruby" : "spinel"
  if ARGV[0] == "dev-address"
    port = File.exist?("port") ? File.read("port").strip : "0"
    puts "127.0.0.1 #{port}"
    exit 0
  end
  if ARGV[0] == "leftover"
    server = TCPServer.new("127.0.0.1", 0)
    File.write("port.tmp", server.addr[1].to_s)
    File.rename("port.tmp", "port")
    sleep 60
  end
  trap(:TERM) { exit 0 }
  server = TCPServer.for_fd(Integer(ENV.fetch("CYBERTRAIN_DEV_LISTEN_FD")))
  File.write(ENV.fetch("CYBERTRAIN_DEV_READY_FILE"), ENV.fetch("CYBERTRAIN_DEV_GENERATION"))
  loop do
    client = server.accept
    client.readpartial(4096)
    client.write("HTTP/1.1 200 OK\r\nContent-Length: #{kind.size}\r\nConnection: close\r\n\r\n#{kind}")
    client.close
  end
RUBY

# The spin stand-in on PATH: `spin flags` names the checkout and the
# application; `spin build` writes build/bin/app (the child stand-in, as
# the binary) after a moment, or never finishes when the file "slow-build"
# exists: it then starts a grandchild (a compiler, in the build's process
# group) and writes both PIDs to "build-pids".
SPIN = <<~RUBY
  #!#{RbConfig.ruby}
  root = Dir.pwd
  case ARGV[0]
  when "flags"
    puts "--strict-require -I #{REPO} -I \#{root}"
  when "build"
    if File.exist?("slow-build")
      grandchild = Process.spawn(#{RbConfig.ruby.inspect}, "-e", "sleep 60")
      File.write("build-pids.tmp", "\#{Process.pid} \#{grandchild}")
      File.rename("build-pids.tmp", "build-pids")
      sleep 60
    end
    # Not before the driver has seen the CRuby child ready: a binary that
    # came first would take the port from a child never reported ready.
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    until (File.read("log").include?("=> preview: CRuby (") rescue false) ||
          Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.01
    end
    require "fileutils"
    FileUtils.mkdir_p("build/bin")
    File.write("build/bin/app.tmp", "#!#{RbConfig.ruby}\\n" + File.read("bin/app.rb"))
    File.chmod(0o755, "build/bin/app.tmp")
    File.rename("build/bin/app.tmp", "build/bin/app")
    puts "built"
  else
    exit 1
  end
RUBY

# The supervisor's own entry, as exe/cybertrain calls it, with the
# toolchain check stood in for; every exit the runner reports to the
# machine is printed, so a test sees a death the driver should not report.
HARNESS = <<~RUBY
  require "cybertrain/cli/dev_server"
  Cybertrain::CLI::DevServer.define_singleton_method(:ensure_toolchain) { true }
  # HARNESS_GRACE: the stop grace of the children and of gen, and of the
  # start-up probes, cut to a fraction of a second (Processes is loaded
  # with the framework's dev files, after spin flags).
  unless ENV["HARNESS_GRACE"].to_s.empty?
    grace = Float(ENV["HARNESS_GRACE"])
    dev_server = Cybertrain::CLI::DevServer
    dev_server.define_singleton_method(:probe_grace) { grace }
    load_framework = dev_server.method(:load_framework)
    dev_server.define_singleton_method(:load_framework) do |load_path|
      load_framework.call(load_path)
      dev_server::Processes.prepend(Module.new do
        define_method(:initialize) do |**options|
          super(**options)
          self.stop_grace = grace
        end
      end)
    end
  end
  Cybertrain::CLI::DevServer::Machine.prepend(Module.new do
    def on_child_exit(kind, generation, info)
      puts "EVENT on_child_exit \#{kind} \#{generation}"
      $stdout.flush
      super
    end
  end)
  exit Cybertrain::CLI::DevServer.run(ARGV)
RUBY

# A stand-in application for the driver; yields its directory and a
# function that starts the supervisor (its own process group; its output
# in the file "log"), then makes sure nothing that names the directory is
# left running.
def with_driver_app
  Dir.mktmpdir("dev-server-driver") do |root|
    root = File.realpath(root)
    File.write(File.join(root, "spin.toml"), "[package]\nname = \"app\"\nversion = \"0.1.0\"\n")
    FileUtils.mkdir_p(File.join(root, "bin"))
    FileUtils.mkdir_p(File.join(root, "fakebin"))
    File.write(File.join(root, "bin", "app.rb"), CHILD)
    File.write(File.join(root, "bin", "gen.rb"), "exit 0\n")
    File.write(File.join(root, "fakebin", "spin"), SPIN)
    File.chmod(0o755, File.join(root, "fakebin", "spin"))
    File.write(File.join(root, "harness.rb"), HARNESS)
    pids = []
    start = lambda do |*args, env: {}|
      env = env.merge("PATH" => "#{File.join(root, "fakebin")}:#{ENV.fetch("PATH")}")
      pid = Process.spawn(env, RbConfig.ruby, "-E", "UTF-8", "-I", REPO, File.join(root, "harness.rb"), "server", *args,
                          chdir: root, in: File::NULL, [:out, :err] => [File.join(root, "log"), "w"], pgroup: true)
      pids << pid
      pid
    end
    begin
      yield root, start
    ensure
      pids.each do |pid|
        Process.kill(:KILL, -pid)
      rescue Errno::ESRCH, Errno::EPERM
        nil
      end
      pids.each do |pid|
        Process.wait(pid)
      rescue Errno::ECHILD
        nil
      end
      stray = IO.popen(["pgrep", "-f", root], &:read).split.map(&:to_i)
      stray.each do |pid|
        Process.kill(:KILL, pid)
      rescue Errno::ESRCH
        nil
      end
      # Not over a failure already on its way: that one says more.
      assert_equal [], stray if $!.nil?
    end
  end
end

def log_of(root)
  File.read(File.join(root, "log"))
rescue Errno::ENOENT
  ""
end

def listening_port(root)
  log_of(root)[%r{\* Listening on http://127\.0\.0\.1:(\d+)}, 1]&.to_i
end

def get(port)
  sock = TCPSocket.new("127.0.0.1", port)
  sock.write("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n")
  sock.read.split("\r\n\r\n", 2)[1]
ensure
  sock&.close
end

# The supervisor's exit status, within seconds, or nil (then it is killed).
def exit_status(pid, seconds = 5)
  Timeout.timeout(seconds) { Process.wait2(pid)[1] }
rescue Timeout::Error
  nil
end

def dev_files(root)
  Dir.children(File.join(root, "tmp", "cybertrain-dev")).sort
rescue Errno::ENOENT
  []
end

test "the driver starts the CRuby child, hands the port to the binary, and stops on TERM" do
  with_driver_app do |root, start|
    pid = start.call
    assert wait_until(10) { log_of(root).include?("=> preview: CRuby (") }, "the CRuby child became ready:\n#{log_of(root)}"
    port = listening_port(root)
    assert port, "the banner names the port"
    out = log_of(root)
    assert_includes out, "=> Booting cybertrain #{Cybertrain::VERSION}"
    assert_includes out, "=> preview: CRuby #{IO.popen(["ruby", "-e", "print RUBY_VERSION"], &:read)}"
    assert_equal 1, out.scan("=> Booting").size
    assert_equal pid.to_s, File.read(File.join(root, "tmp", "cybertrain-dev", "supervisor.pid"))
    assert wait_until(10) { log_of(root).include?("=> spinel: ready") }, "the binary took the port:\n#{log_of(root)}"
    assert_equal "spinel", get(port)
    Process.kill(:TERM, pid)
    status = exit_status(pid)
    assert status, "the supervisor stopped within 5 s"
    assert_equal 0, status.exitstatus
    assert_equal [], dev_files(root) - ["ffi"]
    assert port_free?(port), "the port is free"
    refute_event(root)
  end
end

def refute_event(root)
  refute log_of(root).include?("EVENT on_child_exit"), "no child's exit was reported:\n#{log_of(root)}"
end

# A closed terminal sends HUP to its process group: the same stop as TERM
# (exit 0), with its cleanup, not death by the default action.
test "HUP stops it like TERM: exit 0, the files removed, the port free" do
  with_driver_app do |root, start|
    File.write(File.join(root, "slow-build"), "")
    pid = start.call
    assert wait_until(10) { log_of(root).include?("=> preview: CRuby (") }, "the CRuby child became ready:\n#{log_of(root)}"
    port = listening_port(root)
    Process.kill(:HUP, pid)
    status = exit_status(pid)
    assert status, "the supervisor stopped within 5 s"
    assert_equal 0, status.exitstatus
    assert_equal [], dev_files(root) - ["ffi"]
    assert port_free?(port), "the port is free"
    refute_event(root)
  end
end

test "INT to the whole process group ends it with 130; the children's deaths are not reported" do
  with_driver_app do |root, start|
    File.write(File.join(root, "slow-build"), "")
    pid = start.call
    assert wait_until(10) { log_of(root).include?("=> preview: CRuby (") }, "the CRuby child became ready:\n#{log_of(root)}"
    port = listening_port(root)
    assert_equal "cruby", get(port)
    # A terminal's Ctrl-C: the supervisor and its children (the build has a
    # group of its own) all get INT; the child dies of it at once.
    Process.kill(:INT, -pid)
    status = exit_status(pid)
    assert status, "the supervisor stopped within 5 s"
    assert_equal 130, status.exitstatus
    assert_equal [], dev_files(root) - ["ffi"]
    assert port_free?(port), "the port is free"
    refute_event(root)
  end
end

# The PIDs the slow stand-in build wrote: its own and its grandchild's.
def build_pids(root)
  assert wait_until(10) { File.exist?(File.join(root, "build-pids")) }, "the build started:\n#{log_of(root)}"
  File.read(File.join(root, "build-pids")).split.map(&:to_i)
end

# The grandchild's command line does not name the directory, so the sweep
# at with_driver_app's end would not see it: it is checked here.
def assert_gone_within(pids, seconds = 2)
  wait_until(seconds) { pids.all? { |pid| gone?(pid) } }
  assert pids.all? { |pid| gone?(pid) }, "gone: #{pids.reject { |pid| gone?(pid) }.inspect} of #{pids.inspect}"
ensure
  pids.each do |pid|
    Process.kill(:KILL, pid)
  rescue Errno::ESRCH
    nil
  end
end

test "TERM while the build runs: the build's group is stopped too" do
  with_driver_app do |root, start|
    File.write(File.join(root, "slow-build"), "")
    pid = start.call
    assert wait_until(10) { log_of(root).include?("=> preview: CRuby (") }, "the CRuby child became ready:\n#{log_of(root)}"
    build = build_pids(root)
    Process.kill(:TERM, pid)
    status = exit_status(pid)
    assert status, "the supervisor stopped within 5 s"
    assert_equal 0, status.exitstatus
    assert_equal [], dev_files(root) - ["ffi"]
    refute_event(root)
    assert_gone_within(build)
  end
end

# A gen that hangs, from its second run on (the first, the start-up
# round's, ends at once): it starts a grandchild in its process group,
# writes both PIDs to "gen-pids" and sleeps; with the file "stubborn" both
# ignore TERM.
ROUND_GEN = <<~RUBY
  runs = File.exist?("gen-runs") ? File.read("gen-runs").to_i : 0
  File.write("gen-runs", (runs + 1).to_s)
  exit 0 if runs.zero?
  stubborn = File.exist?("stubborn")
  trap(:TERM) {} if stubborn
  grandchild = Process.spawn(#{RbConfig.ruby.inspect}, "-e", "trap(:TERM) {} if \#{stubborn}; loop { sleep 1 }")
  File.write("gen-pids.tmp", "\#{Process.pid} \#{grandchild}")
  File.rename("gen-pids.tmp", "gen-pids")
  loop { sleep 1 }
RUBY

# The stop grace the harness is given in the tests of a stop during gen,
# and the margin the supervisor gets on top of it.
GRACE = 0.3
MARGIN = 3.5

def gen_pids(root)
  assert wait_until(10) { File.exist?(File.join(root, "gen-pids")) }, "gen started:\n#{log_of(root)}"
  File.read(File.join(root, "gen-pids")).split.map(&:to_i)
end

# gen runs on the driver's thread, so a TERM while it hangs must reach
# it: the supervisor stops gen's group (TERM, the grace, KILL), starts
# nothing, stops the child it had and exits 0 within the grace and a
# margin, the supervisor's files removed.
test "TERM while a round's gen runs: gen's group and the child are stopped, exit 0, the files removed" do
  [false, true].each do |stubborn|
    with_driver_app do |root, start|
      File.write(File.join(root, "bin", "gen.rb"), ROUND_GEN)
      File.write(File.join(root, "stubborn"), "") if stubborn
      pid = start.call(env: { "HARNESS_GRACE" => GRACE.to_s })
      assert wait_until(10) { log_of(root).include?("=> spinel: ready") }, "the binary took the port:\n#{log_of(root)}"
      port = listening_port(root)
      child = File.read(File.join(root, "tmp", "cybertrain-dev", "child.pid")).to_i
      FileUtils.mkdir_p(File.join(root, "app", "models"))
      File.write(File.join(root, "app", "models", "post.rb"), "# saved\n")
      gen = gen_pids(root)
      Process.kill(:TERM, pid)
      status = exit_status(pid, GRACE + MARGIN)
      assert status, "the supervisor stopped within #{GRACE + MARGIN} s (stubborn: #{stubborn}):\n#{log_of(root)}"
      assert_equal 0, status.exitstatus
      assert_gone_within(gen + [child], 1)
      assert_equal [], dev_files(root) - ["ffi"]
      assert port_free?(port), "the port is free"
      assert log_of(root).index("gen failed").nil?, "a stop is not a failed gen:\n#{log_of(root)}"
      refute_event(root)
    end
  end
end

# The start-up probes run before `serve` traps the signals: a TERM raises
# in them, their group is stopped, and the supervisor ends by TERM, as it
# does during the probe of the children's Ruby. No child was started and
# no file of the supervisor's written.
STARTUP_HANG = <<~RUBY
  stubborn = File.exist?("stubborn")
  trap(:TERM) {} if stubborn
  grandchild = Process.spawn(#{RbConfig.ruby.inspect}, "-e", "trap(:TERM) {} if \#{stubborn}; loop { sleep 1 }")
  File.write("gen-pids.tmp", "\#{Process.pid} \#{grandchild}")
  File.rename("gen-pids.tmp", "gen-pids")
  loop { sleep 1 }
RUBY

test "TERM during the start-up gen or dev-address stops the probe's group; the supervisor ends by TERM" do
  [[:gen, false], [:gen, true], [:address, false], [:address, true]].each do |probe, stubborn|
    with_driver_app do |root, start|
      if probe == :gen
        # dev-address fails until gen has written gen/app.rb; gen hangs.
        File.write(File.join(root, "bin", "app.rb"), "require_relative '../gen/app'\n" + CHILD)
        File.write(File.join(root, "bin", "gen.rb"), STARTUP_HANG)
      else
        File.write(File.join(root, "bin", "app.rb"), "if ARGV[0] == 'dev-address'\n#{STARTUP_HANG}end\n" + CHILD)
      end
      File.write(File.join(root, "stubborn"), "") if stubborn
      pid = start.call(env: { "HARNESS_GRACE" => GRACE.to_s })
      hung = gen_pids(root)
      Process.kill(:TERM, pid)
      status = exit_status(pid, GRACE + MARGIN)
      assert status, "the supervisor stopped within #{GRACE + MARGIN} s (#{probe}, stubborn: #{stubborn}):\n#{log_of(root)}"
      assert_equal Signal.list["TERM"], status.termsig
      assert_gone_within(hung, 1)
      assert_equal [], dev_files(root)
      refute log_of(root).include?("* Listening"), "nothing was served"
    end
  end
end

# Ctrl-C again while a start-up probe that ignores TERM gets its grace: the
# second signal ends the wait, not the stop, and the probe's group is
# KILLed and reaped before the supervisor exits.
test "a second signal during a start-up probe's grace still kills the probe's group" do
  with_driver_app do |root, start|
    File.write(File.join(root, "bin", "app.rb"), "require_relative '../gen/app'\n" + CHILD)
    File.write(File.join(root, "bin", "gen.rb"), STARTUP_HANG)
    File.write(File.join(root, "stubborn"), "")
    # A grace long enough that the INT lands in it.
    pid = start.call(env: { "HARNESS_GRACE" => "5" })
    hung = gen_pids(root)
    Process.kill(:TERM, pid)
    sleep 0.3
    Process.kill(:INT, pid)
    status = exit_status(pid, MARGIN)
    assert status, "the supervisor stopped within #{MARGIN} s:\n#{log_of(root)}"
    assert_gone_within(hung, 1)
    assert_equal [], dev_files(root)
  end
end

# A supervisor killed outright leaves its build running in a group of
# its own; the next one finds it in build.pid and stops the whole group
# before it starts a build of its own.
test "a build left by a killed supervisor is stopped, grandchild included" do
  with_driver_app do |root, start|
    File.write(File.join(root, "slow-build"), "")
    first = start.call
    assert wait_until(10) { log_of(root).include?("=> preview: CRuby (") }, "the CRuby child became ready:\n#{log_of(root)}"
    build = build_pids(root)
    assert_equal build[0].to_s, File.read(File.join(root, "tmp", "cybertrain-dev", "build.pid"))
    launch = File.mtime(File.join(root, "tmp", "cybertrain-dev", "build.pid"))
    Process.kill(:KILL, first)
    Process.wait(first)
    File.delete(File.join(root, "build-pids"))
    # What the orphan build wrote before it was stopped: newer than its
    # launch, and no runner is left to set it back.
    FileUtils.mkdir_p(File.join(root, "build", "bin"))
    binary = File.join(root, "build", "bin", "app")
    File.write(binary, "binary")
    second = start.call
    assert wait_until(10) { log_of(root).include?("=> preview: CRuby (") && File.exist?(File.join(root, "build-pids")) },
           "the second supervisor serves and builds:\n#{log_of(root)}"
    assert_includes log_of(root), "=> stopping a build left by an earlier cybertrain server (pid #{build[0]})"
    assert_gone_within(build, 0.5)
    assert File.mtime(binary) == launch, "the binary is at the orphan build's launch (#{File.mtime(binary).to_r} is not #{launch.to_r})"
    rebuilt = build_pids(root)
    assert_equal rebuilt[0].to_s, File.read(File.join(root, "tmp", "cybertrain-dev", "build.pid"))
    Process.kill(:TERM, second)
    assert_equal 0, exit_status(second)&.exitstatus
    assert_gone_within(rebuilt)
  end
end

# The leftover runs `ruby bin/app.rb leftover`, known for this
# application's child only through /proc.
test "a leftover child holding the port is stopped, and the new supervisor serves on it" do
  next unless PROC

  with_driver_app do |root, start|
    leftover = Process.spawn(RbConfig.ruby, File.join(root, "bin", "app.rb"), "leftover", chdir: root)
    Process.detach(leftover)
    assert wait_until { File.exist?(File.join(root, "port")) }
    port = File.read(File.join(root, "port")).to_i
    FileUtils.mkdir_p(File.join(root, "tmp", "cybertrain-dev"))
    File.write(File.join(root, "tmp", "cybertrain-dev", "child.pid"), leftover.to_s)
    pid = start.call
    assert wait_until(10) { log_of(root).include?("=> preview: CRuby (") }, "the CRuby child became ready:\n#{log_of(root)}"
    assert gone?(leftover), "the leftover is gone"
    assert_equal port, listening_port(root)
    Process.kill(:TERM, pid)
    assert_equal 0, exit_status(pid)&.exitstatus
  end
end

# A runner whose processes are scripted: the first poll receives the INT
# a terminal's Ctrl-C sends (the trap sets the driver's flag), then
# reports the CRuby child dead of it, as a child in the same process group
# would be. Records what the machine asks of it.
class ScriptedRunner
  attr_reader :calls

  def initialize(**_options)
    @calls = []
    @polls = 0
  end

  def watch = nil
  def start_watching = nil
  def wait_for_activity(_timeout) = nil

  def poll(machine)
    @polls += 1
    return unless @polls == 1

    Process.kill(:INT, Process.pid)
    # The trap runs at the next interrupt check, at the latest in a sleep.
    sleep 0.05
    machine.on_child_exit(:cruby, 1, "signal 2 (INT)")
  end

  def close = @calls << [:close]
  def run_gen = [true, ""]
  def start_child(kind, generation) = @calls << [:start_child, kind, generation]
  def stop_child = @calls << [:stop_child]
  def start_build(generation) = @calls << [:start_build, generation]
  def cancel_build = @calls << [:cancel_build]
  def hold(title, _text) = @calls << [:hold, title]
  def release_hold = @calls << [:release_hold]
  def write_state(*) = nil
  def log(_line) = nil
  def build_locked? = false
  def change_pending? = false
  def now = 0.0
end

test "a child that dies of the Ctrl-C that stops the driver is not reported as a death" do
  runner = ScriptedRunner.new
  original = DevServer.method(:new_runner)
  DevServer.define_singleton_method(:new_runner) { |**_options| runner }
  listener = TCPServer.new("127.0.0.1", 0)
  saved = $stdout
  $stdout = StringIO.new
  code = nil
  Dir.mktmpdir("dev-server-gate") do |root|
    code = Timeout.timeout(20) { DevServer.serve(root, "app", [], "127.0.0.1", listener) }
  end
  $stdout = saved
  assert_equal 130, code
  refute runner.calls.any? { |call| call[0] == :hold }, "the death put up no hold page: #{runner.calls.inspect}"
  # The machine's stop, then the build and the child again as steps of
  # their own (no-ops here), then the files.
  assert_equal [[:start_child, :cruby, 1], [:start_build, 1], [:cancel_build], [:stop_child], [:release_hold],
                [:cancel_build], [:stop_child], [:close]],
               runner.calls
  assert listener.closed?, "the socket is closed"
ensure
  $stdout = saved
  DevServer.define_singleton_method(:new_runner, original)
end

# A stop that raises (here the build's cancel) still has the runner cancel
# the build and stop the child once more, each a step of its own, before
# its close removes the files; it closes the socket and restores the signal
# handlers; the error comes out after them.
class RaisingRunner < ScriptedRunner
  def cancel_build
    super
    raise "the cancel failed"
  end
end

test "every cleanup step runs when the machine's stop raises" do
  runner = RaisingRunner.new
  original = DevServer.method(:new_runner)
  DevServer.define_singleton_method(:new_runner) { |**_options| runner }
  listener = TCPServer.new("127.0.0.1", 0)
  saved = $stdout
  $stdout = StringIO.new
  before = trap(:INT, "DEFAULT")
  trap(:INT, before)
  raised = nil
  Dir.mktmpdir("dev-server-cleanup") do |root|
    begin
      Timeout.timeout(20) { DevServer.serve(root, "app", [], "127.0.0.1", listener) }
    rescue RuntimeError => e
      raised = e.message
    end
  end
  $stdout = saved
  assert_equal "the cancel failed", raised
  assert_equal [[:cancel_build], [:cancel_build], [:stop_child], [:close]], runner.calls.last(4)
  assert listener.closed?, "the socket is closed"
  assert_equal before, trap(:INT, before)
ensure
  $stdout = saved
  DevServer.define_singleton_method(:new_runner, original)
end

# The children run the `ruby` on PATH, which a version manager can make
# another CRuby than the supervisor's: the banner names theirs, and the
# fiddle check is theirs.
test "the banner's CRuby version is the one the children run" do
  Dir.mktmpdir("dev-server-ruby") do |dir|
    File.write(File.join(dir, "ruby"), "#!/bin/sh\nprintf '9.8.7 fiddle'\n")
    File.chmod(0o755, File.join(dir, "ruby"))
    saved = ENV["PATH"]
    ENV["PATH"] = "#{dir}:#{saved}"
    begin
      assert_equal ["9.8.7", nil], DevServer.child_ruby
      File.write(File.join(dir, "ruby"), "#!/bin/sh\nprintf '9.8.7'\n")
      assert_equal ["9.8.7", DevServer::NO_FIDDLE], DevServer.child_ruby
      File.write(File.join(dir, "ruby"), "#!/bin/sh\nprintf '9.8.7 fiddle'\nexit 1\n")
      assert_equal ["(unknown version)", DevServer::NO_FIDDLE], DevServer.child_ruby
      File.write(File.join(dir, "ruby"), "#!/bin/sh\nexit 1\n")
      assert_equal ["(unknown version)", DevServer::NO_FIDDLE], DevServer.child_ruby
      ENV["PATH"] = File.join(dir, "nothing-here")
      assert_equal ["(unknown version)", DevServer::NO_RUBY], DevServer.child_ruby
    ensure
      ENV["PATH"] = saved
    end
  end
end

# The rule the driver applies to the runner's events once a stop was asked:
# a child that dies of the same Ctrl-C is part of stopping, not a death.
test "the gate passes events to the machine until a stop is asked" do
  calls = []
  machine = Object.new
  %i[on_change on_child_ready on_child_exit on_build_done].each do |event|
    machine.define_singleton_method(event) { |*args| calls << [event, *args] }
  end
  stopping = false
  gate = DevServer::Gate.new(machine) { stopping }
  gate.on_child_ready(:cruby, 1)
  stopping = true
  gate.on_child_exit(:cruby, 1, "signal 2 (INT)")
  gate.on_build_done(1, true, "")
  gate.on_change(["app/models/a.rb"])
  gate.on_child_ready(:cruby, 1)
  assert_equal [[:on_child_ready, :cruby, 1]], calls
end

Cybertrain::Test.run!
