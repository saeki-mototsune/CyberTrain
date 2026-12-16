require "tmpdir"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/main"
require "cybertrain/db/sqlite/cli"
require_relative "support/log_capture"
require_relative "support/file_tree"

# Cybertrain::Tasks: an application's lib/tasks on its binary. The tasks
# below are defined at top level with Tasks.define, as gen/tasks/*.rb (the
# rewritten .rake files, Gen::TaskScan) does before bin/<name>.rb calls
# Main.run. Each command runs against Cybertrain.config's database,
# here a file in a fresh temp directory (the program chdirs there, as
# test/main.rb does, so `migrate` finds no db/ to dump a schema into). It
# links SQLite through FFI, so its snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
TMP = Dir.mktmpdir("cybertrain-main-tasks")
Dir.chdir(TMP)

# Test.run! exits the process, so the temp tree is removed at exit.
at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

def resolver = ->(name, args, options) { "/#{name}" }

def run(argv)
  Cybertrain::Main.run("blog", argv, router: Cybertrain::Router.new, url_resolver: resolver, views: Cybertrain::Application.no_views)
end

# What the blocks saw, read back by the tests (a constant: NOTES rule 64).
# Each run of "user" appends three lines.
SEEN = Array.new(0) { "" }

Cybertrain.config.database_path = "commands.sqlite3"

Cybertrain::Tasks.define("user", "create a user: EMAIL", ["email"], []) do |_task, args|
  given = Array.new(0) { "" }
  args.to_a.each { |v| given << v }
  args.extras.each { |v| given << v }
  SEEN << "args=#{given.join(",")}"
  SEEN << "connected=#{Cybertrain::DB.connected?} size=#{Cybertrain::DB.pool.size}"
  Cybertrain::DB.with do |c|
    c.execute("CREATE TABLE IF NOT EXISTS users (email TEXT)")
    c.execute("INSERT INTO users (email) VALUES (?)", [args[:email].to_s])
  end
  rows = Cybertrain::DB.with { |c| c.execute("SELECT email FROM users") }
  SEEN << "users=#{rows.size}"
end

# Rake's way to fail with a status: exit (and abort, which prints its
# message and exits 1).
Cybertrain::Tasks.define("status", "exit with CODE as the status", ["code"], []) do |_task, args|
  code = args.fetch(:code, "0").to_i
  exit(code) unless code.zero?
end

Cybertrain::Tasks.define("aborts", "", [], []) do |_task, _args|
  abort("aborts: nothing to do")
end

Cybertrain::Tasks.define("broken", "run SQL that fails", [], []) do |_task, _args|
  Cybertrain::DB.with { |c| c.execute("SELECT * FROM no_such_table") }
end

Cybertrain::Tasks.define("backup", "raise a DB::Error itself", ["path"], []) do |_task, args|
  raise Cybertrain::DB::Error, "nothing to back up" if args[:path].nil?
end

Cybertrain::Tasks.define("raises", "", [], []) do |_task, _args|
  raise ArgumentError, "a plain exception"
end

# Prerequisites: each runs once, before the task, whatever the order.
Cybertrain::Tasks.define("report:one", "", [], []) do |t, _args|
  SEEN << "ran #{t.name}"
end

Cybertrain::Tasks.define("report:two", "the second report", [], ["report:one"]) do |t, _args|
  SEEN << "ran #{t.name}"
end

Cybertrain::Tasks.define("report:all", "every report", ["format"], ["report:one", "report:two"]) do |t, args|
  SEEN << "ran #{t.name} as #{args.fetch(:format, "text")}: #{t.comment}"
end

Cybertrain::Tasks.define("report:failing", "", [], ["raises", "report:one"]) do |t, _args|
  SEEN << "ran #{t.name}"
end

# A prerequisite gets the values of the names it shares with its task.
Cybertrain::Tasks.define("report:header", "", ["format", "title"], []) do |_t, args|
  SEEN << "header #{args.fetch(:format, "-")} #{args.fetch(:title, "-")} #{args.to_a.size}"
end

Cybertrain::Tasks.define("report:titled", "", ["title", "format"], ["report:header"]) do |_t, args|
  SEEN << "titled #{args.fetch(:title)}"
end

# fetch without a default raises KeyError for a missing argument.
Cybertrain::Tasks.define("needs", "", ["what"], []) do |_t, args|
  SEEN << "needs #{args.fetch(:what)}"
end

# A cycle gen refuses (Gen::TaskScan); defined by hand, it fails when run.
Cybertrain::Tasks.define("loop:a", "", [], ["loop:b"]) { |_t, _a| nil }
Cybertrain::Tasks.define("loop:b", "", [], ["loop:a"]) { |_t, _a| nil }

# A partial under the development views root (app/views beside the
# program's working directory), rendered by a command as a mail body or a
# broadcast would be.
Dir.mkdir("app")
Dir.mkdir("app/views")
File.write("app/views/_greeting.html.erb", "<%# locals: (name:) %>Hi <%= name %>, <%= home_path %>")

Cybertrain::Tasks.define("greet", "render a partial", ["name"], []) do |_task, args|
  SEEN << Cybertrain::Views.render_partial("greeting", name: args[:name].to_s).to_s
end

# Production: the embedded templates, parsed when a command renders them.
# Saved and restored in a plain method, whatever the command does.
def run_embedded(argv, sources)
  saved = Cybertrain.config.env
  Cybertrain.config.env = "production"
  Cybertrain::Main.run("blog", argv, router: Cybertrain::Router.new, url_resolver: resolver, views: sources)
ensure
  Cybertrain.config.env = saved.to_s
end

EMBEDDED = {
  "_hello.html.erb" => "<%# locals: (name:) %>Hello <%= name %>, <%= home_path %>",
  "_broken.html.erb" => "<% if %>"
}

Cybertrain::Tasks.define("embedded_greet", "render an embedded partial", ["name"], []) do |_task, args|
  SEEN << Cybertrain::Views.render_partial("hello", name: args[:name].to_s).to_s
end

Cybertrain::Tasks.define("embedded_broken", "render a partial that does not parse", [], []) do |_task, _args|
  SEEN << Cybertrain::Views.render_partial("broken").to_s
end

# The zone and the date a command sees (Time.zone and Date.current), as a
# command that stamps "today's" report would.
Cybertrain::Tasks.define("today", "record Time.zone and Date.current", [], []) do |_task, _args|
  d = Date.current
  SEEN << "zone=#{Time.zone.zone_name} today=#{d.year}-#{d.month}-#{d.day}"
end

# A command that logs one line, as a report command would.
Cybertrain::Tasks.define("log_line", "log one line", [], []) do |_task, _args|
  Cybertrain.logger.info("from a command")
end

# What CommandSubscriber received: it is slower than a command, so the
# report a command makes reaches it before the command returns only when
# the command waits for the reporter (ErrorReporter#drain_reports).
COMMAND_REPORTED = Array.new(0) { "" }

class CommandSubscriber < Cybertrain::ErrorSubscriber
  def report(event)
    text = event.error_message
    return nil unless text.start_with?("from a command")

    sleep 0.3
    COMMAND_REPORTED << text
    nil
  end
end

Cybertrain.error.subscribe(CommandSubscriber.new)

# Raises and reports what it rescued, as a command's own rescue would.
def command_report(message)
  raise message
rescue RuntimeError => e
  Cybertrain.error.report(e)
end

Cybertrain::Tasks.define("report", "report an error it rescued", [], []) do |_task, _args|
  command_report("from a command report")
end

# Sets a telemetry DSN for this case only (this program does not link the
# sender).
def dsn_for_this_case
  Cybertrain.config.telemetry_dsn = "https://key@collector.example/1"
  Cybertrain::Test.after_this_case(-> { Cybertrain.config.telemetry_dsn = "" })
  nil
end

# Runs `argv` with config.log_format = :json, then puts the text format
# back (a plain method's ensure).
def run_in_json(argv)
  Cybertrain.config.log_format = :json
  run(argv)
ensure
  Cybertrain.config.log_format = :text
  Cybertrain::Logger.json_lines = false
end

def refusal(word)
  Cybertrain::Tasks.define(word, "never defined", [], []) { |_task, _args| nil }
  "defined"
rescue ArgumentError => e
  e.message
end

test "a task runs with the arguments after its name" do
  base = SEEN.size
  assert_equal 0, run(["user", "a@example.com"])
  assert_equal "args=a@example.com", SEEN[base]
  assert_equal 0, run(["user", "b@example.com", "extra"])
  assert_equal "args=b@example.com,extra", SEEN[base + 3]
end

test "the database is connected with a pool of one, then disconnected" do
  base = SEEN.size
  assert_equal 0, run(["user", "c@example.com"])
  assert_equal "connected=true size=1", SEEN[base + 1]
  assert_equal "users=3", SEEN[base + 2]
  refute Cybertrain::DB.connected?
end

test "exit and abort in a task give the exit status" do
  assert_equal 0, run(["status", "0"])
  assert_equal 3, run(["status", "3"])
  assert_equal 1, run(["aborts"])
  refute Cybertrain::DB.connected?
end

test "an exception becomes an error line and exit 1" do
  assert_equal 1, run(["broken"])
  assert_equal 1, run(["backup"])
  assert_equal 0, run(["backup", "out.sqlite3"])
  assert_equal 1, run(["raises"])
  refute Cybertrain::DB.connected?
end

test "Rake's name[a,b] gives the arguments too" do
  base = SEEN.size
  assert_equal 0, run(["user[e@example.com]"])
  assert_equal "args=e@example.com", SEEN[base]
  assert_equal 0, run(["user[f@example.com,x]", "y"])
  assert_equal "args=f@example.com,x,y", SEEN[base + 3]
  assert_equal 0, run(["user[]", "g@example.com"])
  assert_equal "args=g@example.com", SEEN[base + 6]
end

test "prerequisites run first, each once" do
  base = SEEN.size
  assert_equal 0, run(["report:all", "csv"])
  assert_equal ["ran report:one", "ran report:two", "ran report:all as csv: every report"], SEEN[base, 3]
  assert_equal base + 3, SEEN.size
end

test "a prerequisite gets the arguments it shares by name" do
  base = SEEN.size
  assert_equal 0, run(["report:titled", "Weekly", "csv"])
  assert_equal ["header csv Weekly 2", "titled Weekly"], SEEN[base, 2]
  assert_equal 0, run(["report:titled", "Daily"])
  assert_equal ["header - Daily 0", "titled Daily"], SEEN[base + 2, 2]
end

test "fetch without a default raises KeyError for a missing argument" do
  base = SEEN.size
  assert_equal 0, run(["needs", "coffee"])
  assert_equal "needs coffee", SEEN[base]
  assert_equal 1, run(["needs"])
  assert_equal base + 1, SEEN.size
end

test "a cycle of prerequisites is an error" do
  assert_equal 1, run(["loop:a"])
end

test "a failing prerequisite stops the task" do
  base = SEEN.size
  assert_equal 1, run(["report:failing"])
  assert_equal base, SEEN.size
end

test "Tasks.invoke runs a task in this process, with the database already connected" do
  base = SEEN.size
  Cybertrain::DB.connect(Cybertrain.config.database_path, size: 1)
  assert_equal 0, Cybertrain::Tasks.invoke("report:two")
  assert_equal 3, Cybertrain::Tasks.invoke("status", ["3"])
  assert_equal 1, Cybertrain::Tasks.invoke("aborts")
  assert_equal 1, Cybertrain::Tasks.invoke("no:such")
  assert_equal 0, Cybertrain::Tasks.invoke("user", ["h@example.com"])
  Cybertrain::DB.disconnect
  assert_equal ["ran report:one", "ran report:two", "args=h@example.com"], SEEN[base, 3]
end

test "a database that cannot be opened is a DB::Error too" do
  Cybertrain.config.database_path = "no/such/dir/x.sqlite3"
  assert_equal 1, run(["user", "d@example.com"])
  Cybertrain.config.database_path = "commands.sqlite3"
end

test "a task can render a partial, path helpers included" do
  base = SEEN.size
  assert_equal 0, run(["greet", "Ann"])
  assert_equal "Hi Ann, /home_path", SEEN[base]
end

test "in production a task parses embedded templates only when it renders them" do
  base = SEEN.size
  # A template that does not parse stops a server at boot, not a command
  # that renders nothing, nor one that renders another template.
  assert_equal 3, run_embedded(["status", "3"], EMBEDDED)
  assert_equal 0, run_embedded(["embedded_greet", "Bo"], EMBEDDED)
  assert_equal "Hello Bo, /home_path", SEEN[base]
  # One that renders it fails as any task that raises does.
  assert_equal 1, run_embedded(["embedded_broken"], EMBEDDED)
  refute Cybertrain::DB.connected?
end

test "a task runs in the configured time zone" do
  base = SEEN.size
  Cybertrain.config.time_zone = "Asia/Tokyo"
  # 23:30 UTC on 1 January is 08:30 on 2 January in Tokyo.
  travel_to(Time.utc(2026, 1, 1, 23, 30)) { assert_equal 0, run(["today"]) }
  Cybertrain.config.time_zone = "UTC"
  assert_equal "zone=Asia/Tokyo today=2026-1-2", SEEN[base]
  travel_to(Time.utc(2026, 1, 1, 23, 30)) { assert_equal 0, run(["today"]) }
  assert_equal "zone=UTC today=2026-1-1", SEEN[base + 1]
end

# `jobs` applies the zone too: test/main_jobs.rb (it needs cybertrain/jobs,
# which this program, on the core's Main, does not load).
test "an unknown time zone is refused before a task or console runs" do
  base = SEEN.size
  Cybertrain.config.time_zone = "Mars/Olympus_Mons"
  assert_equal 1, run(["user", "z@example.com"])
  assert_equal 1, run(["console"])
  Cybertrain.config.time_zone = "UTC"
  assert_equal base, SEEN.size
  assert_equal "UTC", Time.zone.zone_name
  refute Cybertrain::DB.connected?
end

test "a task logs in the configured format" do
  status = -1
  log = capture_log { travel_to(Time.utc(2026, 11, 11, 12)) { status = run_in_json(["log_line"]) } }
  assert_equal 0, status
  assert_equal %({"time":"2026-11-11T12:00:00.000Z","level":"INFO","tags":[],"message":"from a command"}\n), log
  refute Cybertrain::Logger.json_lines
  text = capture_log { travel_to(Time.utc(2026, 11, 11, 12)) { status = run(["log_line"]) } }
  assert_equal "2026-11-11T12:00:00.000Z INFO from a command\n", text
end

# Puts the log level and format back to :info and :text once this case
# ends, also when an assertion fails first: an unknown level left set
# would make every later run answer 1.
def restore_logging_after_case
  Cybertrain::Test.after_this_case(lambda do
    Cybertrain.config.log_level = :info
    Cybertrain.config.log_format = :text
    Cybertrain::Logger.json_lines = false
    nil
  end)
  nil
end

test "a task logs at the configured level" do
  restore_logging_after_case
  Cybertrain.config.log_level = :warn
  quiet = capture_log { run(["log_line"]) }
  Cybertrain.config.log_level = :info
  assert_equal "", quiet
  assert_logged capture_log { run(["log_line"]) }, "INFO", "from a command"
end

# `jobs` is refused too: test/main_jobs.rb.
test "an unknown log level or format is refused before a task or console runs" do
  restore_logging_after_case
  base = SEEN.size
  Cybertrain.config.log_level = :verbose
  assert_equal 1, run(["user", "y@example.com"])
  assert_equal 1, run(["console"])
  Cybertrain.config.log_level = :info
  Cybertrain.config.log_format = :xml
  assert_equal 1, run(["user", "y@example.com"])
  Cybertrain.config.log_format = :text
  assert_equal base, SEEN.size
  refute Cybertrain::Logger.json_lines
  refute Cybertrain::DB.connected?
end

test "a task waits for the error reports it made before it returns" do
  assert_equal 0, run(["report"])
  assert_equal ["from a command report"], COMMAND_REPORTED
  refute Cybertrain::DB.connected?
end

test "a telemetry DSN this program cannot send is refused before a task or console runs" do
  base = SEEN.size
  dsn_for_this_case
  assert_equal 1, run(["user", "w@example.com"])
  assert_equal 1, run(["console"])
  assert_equal base, SEEN.size
  refute Cybertrain::DB.connected?
end

test "server? is false for a task's name" do
  refute Cybertrain::Main.server?(["user"])
  refute Cybertrain::Main.server?(["report:all[csv]"])
  refute Cybertrain::Main.server?(["status", "3000"])
  assert Cybertrain::Main.server?([])
  assert Cybertrain::Main.server?(["3000"])
  assert Cybertrain::Main.server?(["server", "3000"])
end

test "help and -T list the tasks that have a desc, sorted" do
  assert_equal 0, run(["help"])
  assert_equal 0, run(["-T"])
  text = Cybertrain::Main.usage("blog")
  assert text.index("./blog db COMMAND").to_i < text.index("./blog user[email]").to_i
  assert text.index("./blog backup[path]").to_i < text.index("./blog help").to_i
  assert_nil text.index("./blog aborts")
  assert_nil text.index("./blog report:one")
  listed = Cybertrain::Tasks.usage_lines("blog")
  assert listed.index("  ./blog report:all[format] every report\n").to_i >= 0
  assert listed.index("./blog report:all").to_i < listed.index("./blog report:two").to_i
end

test "built-in, numeric, empty and taken names are refused" do
  assert_equal "task \"db\": db is a built-in command", refusal("db")
  assert_equal "task \"help\": help is a built-in command", refusal("help")
  assert_equal "task \"-T\": -T is a built-in command", refusal("-T")
  assert_equal "task \"8080\": a number is the server's port argument", refusal("8080")
  assert_equal "task \"\": the name is empty", refusal("")
  assert_equal "task \"user\": already defined", refusal("user")
end

test "the built-ins still work next to the tasks" do
  assert_equal 0, run(["migrate"])
  assert_equal 0, run(["db", "status"])
  assert_equal 1, run(["frobnicate"])
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- checks a program without the telemetry sender and the help text, but other tests link the sender and add commands (D143)
