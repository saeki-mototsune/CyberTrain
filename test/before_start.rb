require "tmpdir"
require "cybertrain"
require "cybertrain/websocket"
require "cybertrain/test"
require_relative "support/file_tree"

# Config#before_start (docs/design.md D250, issue #545): the application's
# lambdas run once each, in order, with the role's name, once the database is
# connected and before anything of the role starts; one that raises stops the
# boot with `error: ...`, exit status 1 and no pool left; no command and no
# booted Application outside a role calls them.
#
# cybertrain-test: standalone -- it runs itself again as a child: the server's banner holds the version, and a refused start exits (D143)
#
# Boot connects SQLite (FFI), so the snapshot comes from the compiled
# binary (spikes/NOTES.md rule 23). The program's path and the load path
# are read before the chdir below.
SELF_PATH = File.expand_path($0)
LOAD_ROOT = File.expand_path("..", __dir__)
CHILD_FLAG = "CT_BEFORE_START_CHILD"
FAIL_FLAG = "CT_BEFORE_START_FAIL"
IN_CHILD = !ENV[CHILD_FLAG].to_s.empty?
TMP = IN_CHILD ? Dir.pwd : Dir.mktmpdir("cybertrain-before-start")
Dir.chdir(TMP)
ENV["CYBERTRAIN_ENV"] = "test"
ENV["CYBERTRAIN_DATABASE"] = "before_start.sqlite3"
ENV.delete("CYBERTRAIN_WORKER")
ENV.delete("CYBERTRAIN_JOB_THREADS")

unless IN_CHILD
  at_exit do
    Dir.chdir("/")
    FileTree.remove(TMP)
  end
end

# What happened, in order (a constant: NOTES rule 64).
EVENTS = Array.new(0) { "" }

# The application's code, as MyApp::Boot in the guide. The three methods
# answer different types on purpose: a hook's answer is not used.
module BootWork
  # Reads the database, so it raises unless boot has connected it.
  def self.prepare(role)
    rows = Cybertrain::DB.with { |c| c.execute("SELECT 40 + 2 AS answer") }
    EVENTS << "prepare #{role} answer=#{Cybertrain::Cast.int(rows[0]["answer"])} running=#{running}"
    nil
  end

  # Asks the worker and feeds roles to stop once they have started: the
  # flag is kept from before their start (Roles.reset_stop runs before boot).
  def self.stop_soon(role)
    EVENTS << "second #{role.upcase} claimed=#{Cybertrain::Runtime.role}"
    Cybertrain::Application.request_stop_roles unless role == "server"
    EVENTS.size
  end

  def self.refuse(role)
    raise ArgumentError, "no lookup table for #{role}" if ENV[FAIL_FLAG] == "1"

    "fine"
  end

  def self.running
    Cybertrain::Scheduler.running? || Cybertrain::Job.running? || Cybertrain::WebSocket.running?
  end
end

# Records when the server role starts what comes before and after its
# listener, and ends the role once it serves.
class BeforeStartProbe < Cybertrain::Feature
  def feature_name
    "before_start_probe"
  end

  def start_feature_early(config)
    EVENTS << "early start"
    nil
  end

  def start_feature(config)
    EVENTS << "start"
    BootWork.running
    spawn_term
    nil
  end

  private

  def spawn_term
    Thread.new { term_soon }
  end

  # The role traps TERM right after the starts.
  def term_soon
    sleep 0.5
    Process.kill("TERM", Process.pid)
    nil
  end
end

Cybertrain::Features.register_feature(BeforeStartProbe.new)

def add_hooks
  Cybertrain.configure do |c|
    c.log_level = :none
    c.before_start << ->(role) { BootWork.prepare(role) }
    c.before_start << ->(role) { BootWork.refuse(role) }
    c.before_start << ->(role) { BootWork.stop_soon(role) }
  end
  nil
end

def resolver = ->(name, args, options) { "/" }

def run(argv)
  Cybertrain::Main.run("blog", argv, router: Cybertrain::Router.new, url_resolver: resolver, views: Cybertrain::Application.no_views)
end

# This program again, running `argv` with the hooks added; [status, output].
def run_child(argv, failing)
  out_path = "#{TMP}/child.log"
  ENV[CHILD_FLAG] = argv
  ENV[FAIL_FLAG] = failing ? "1" : "0"
  pid = 0
  if RUBY_ENGINE == "ruby"
    pid = Process.spawn("ruby", "-I", LOAD_ROOT, SELF_PATH, in: "/dev/null", out: out_path, err: out_path)
  else
    pid = Process.spawn(SELF_PATH, in: "/dev/null", out: out_path, err: out_path)
  end
  ENV.delete(CHILD_FLAG)
  ENV.delete(FAIL_FLAG)
  status = Process.waitpid2(pid)[1].exitstatus.to_i
  [status.to_s, File.read(out_path)]
end

if IN_CHILD
  # Also after a refused start, which exits.
  at_exit do
    puts "events: #{EVENTS.join(" | ")}"
    puts "pool: #{Cybertrain::DB.connected?} role: #{Cybertrain::Runtime.role.inspect}"
    STDOUT.flush
  end
  Cybertrain.config.port = 0
  Cybertrain::Tasks.define("noop", "does nothing", [], []) { |_t, _a| nil }
  # A subscription, or the feeds role has nothing to run.
  Cybertrain::WebSocket.subscribe("trades", "ws://127.0.0.1:1/", allow_private: true).on_message { |conn, text| EVENTS << text }
  add_hooks
  exit(run(ENV[CHILD_FLAG].to_s.split(" ")))
end

test "before_start is empty by default" do
  assert_equal 0, Cybertrain::Config.new.before_start.size
end

test "server: the lambdas run in order, with the database, before the listener and every start" do
  result = run_child("server", false)
  assert_equal "0", result[0]
  assert_includes result[1], "events: prepare server answer=42 running=false | second SERVER claimed=server | early start | start\n"
  assert_includes result[1], "* Listening on"
end

test "worker and feeds: the lambdas run once with the role's name, before its threads" do
  worker = run_child("worker", false)
  assert_equal "0", worker[0]
  assert_includes worker[1], "events: prepare worker answer=42 running=false | second WORKER claimed=worker\n"
  feeds = run_child("feeds trades", false)
  assert_equal "0", feeds[0]
  assert_includes feeds[1], "events: prepare feeds answer=42 running=false | second FEEDS claimed=feeds\n"
end

test "a lambda that raises stops every role: error, status 1, no banner, no later lambda, no pool" do
  ["server", "worker", "feeds"].each do |role|
    result = run_child(role, true)
    assert_equal "1", result[0]
    assert_equal "error: before_start raised ArgumentError: no lookup table for #{role}\n" \
                 "events: prepare #{role} answer=42 running=false\n" \
                 "pool: false role: \"\"\n", result[1]
  end
end

test "commands, a task, the console and feeds status do not call them" do
  ["migrate", "db status", "jobs list", "feeds status", "noop", "console", "help"].each do |argv|
    result = run_child(argv, true)
    assert_equal "#{argv}: 0", "#{argv}: #{result[0]}"
    assert_includes result[1], "events: \n"
  end
end

test "a refused role never gets to them" do
  result = run_child("feeds nosuch", true)
  assert_equal "1", result[0]
  assert_includes result[1], "error: unknown feed \"nosuch\" (registered: trades)\n"
  assert_includes result[1], "events: \n"
end

test "booting an Application and serving a request in-process does not call them" do
  add_hooks
  app = Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: resolver)
  app.boot
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/nothing", { "host" => "localhost" }, ""))
  app.call(ctx)
  assert_equal 404, ctx.response.status
  assert_equal 0, EVENTS.size
  app.shutdown
end

Cybertrain::Test.run!
