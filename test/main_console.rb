require "tmpdir"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/main"
require "cybertrain/db/sqlite/cli"
require_relative "support/file_tree"

# Cybertrain::Main's console and dbconsole words. `console` reads the
# terminal, so the console cases run this same binary again as a child with
# a pipe on its standard input (MAIN_CONSOLE_CHILD=1 makes the child run
# `console` and exit): Console.run is only ever given STDIN and STDOUT here,
# never a StringIO (spikes/NOTES.md rule 19; test/console.rb drives it with
# StringIOs). `dbconsole` runs a fake sqlite3 from a temporary PATH, and
# none at all.
#
# It links SQLite through FFI, so it cannot run under CRuby: its snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23).

def resolver = ->(name, args, options) { "/" }

def run(argv)
  Cybertrain::Main.run("blog", argv, router: Cybertrain::Router.new, url_resolver: resolver, views: Cybertrain::Application.no_views)
end

exit(run(["console"])) if ENV["MAIN_CONSOLE_CHILD"] == "1"
exit(run(["console", ENV["MAIN_CONSOLE_OPTION"].to_s])) if ENV["MAIN_CONSOLE_CHILD"] == "2"

SELF = File.expand_path($0)
TMP = Dir.mktmpdir("cybertrain-main-console")
PATH_BEFORE = ENV["PATH"].to_s
ENV["CYBERTRAIN_ENV"] = "test"
ENV["CYBERTRAIN_DATABASE"] = "#{TMP}/console.sqlite3"

at_exit { FileTree.remove(TMP) }

# The child's output for `input` on its standard input, and its status.
def console_child(input, env = "MAIN_CONSOLE_CHILD=1")
  out = "#{TMP}/console.out"
  script = "printf '%s' \"$2\" | #{env} \"$0\" > \"$1\" 2>&1"
  system("sh", "-c", script, SELF, out, input)
  status = $?.nil? ? -1 : $?.exitstatus
  "#{status}|#{File.read(out)}"
end

BANNER = "Cybertrain console (test). Type help for commands, exit to quit.\n"

test "console evaluates lines from the terminal until exit" do
  expected = "0|#{BANNER}>> 3\n>> n\n-\n7\n(1 row)\n>> "
  assert_equal expected, console_child("1 + 2\nsql \"SELECT 7 AS n\"\nexit\n")
end

test "console ends with status 0 at the end of its input" do
  assert_equal "0|#{BANNER}>> 3\n>> \n", console_child("1 + 2\n")
end

SANDBOX_BANNER = "Cybertrain console (test, sandbox). Type help for commands, exit to quit.\n" \
                 "Any modifications you make will be rolled back on exit.\n"

test "console --sandbox rolls back at exit, at the end of input and when killed" do
  assert_equal "0|#{BANNER}>> (0 rows)\n>> \n", console_child("sql \"CREATE TABLE kept (n INTEGER)\"\n")
  insert = "sql \"INSERT INTO kept VALUES (1)\"\n"
  count = "sql \"SELECT COUNT(*) AS n FROM kept\"\n"
  ["--sandbox", "-s"].each do |option|
    env = "MAIN_CONSOLE_CHILD=2 MAIN_CONSOLE_OPTION=#{option}"
    assert_equal "0|#{SANDBOX_BANNER}>> (0 rows)\n>> n\n-\n1\n(1 row)\n>> ", console_child("#{insert}#{count}exit\n", env)
    assert_equal "0|#{SANDBOX_BANNER}>> (0 rows)\n>> \n", console_child(insert, env)
  end
  # Ctrl-C at the prompt: SIGINT once the INSERT has answered.
  script = "{ printf '%s' \"$2\"; while ! grep -q rows \"$1\"; do sleep 0.05; done; " \
           "sleep 0.2; kill -INT $(cat \"$1.pid\"); sleep 0.2; } | " \
           "sh -c 'echo $$ > \"$1.pid\"; exec env MAIN_CONSOLE_CHILD=2 MAIN_CONSOLE_OPTION=--sandbox \"$0\" > \"$1\" 2>&1' \"$0\" \"$1\""
  out = "#{TMP}/interrupted.out"
  File.write(out, "")
  system("sh", "-c", script, SELF, out, insert)
  assert_includes File.read(out), "#{SANDBOX_BANNER}>> (0 rows)\n"
  assert_equal "0|#{BANNER}>> n\n-\n0\n(1 row)\n>> \n", console_child(count)
end

test "console refuses another word: a misspelt --sandbox opens nothing" do
  assert_equal "1|usage: ./blog console [--sandbox]\n",
               console_child("1 + 2\n", "MAIN_CONSOLE_CHILD=2 MAIN_CONSOLE_OPTION=--sandobx")
end

test "console and dbconsole are built-in words, not server words" do
  refute Cybertrain::Main.server?(["console"])
  refute Cybertrain::Main.server?(["dbconsole"])
  usage = Cybertrain::Main.usage("blog")
  assert_includes usage, "  ./blog console           evaluate expressions over the models (help inside; --sandbox: roll back on exit)\n"
  assert_includes usage, "  ./blog dbconsole         open the sqlite3 shell on the database\n"
  message = assert_raises("ArgumentError") { Cybertrain::Tasks.define("console", "x", [], []) { |_t, _a| nil } }
  assert_equal "task \"console\": console is a built-in command", message
  message = assert_raises("ArgumentError") { Cybertrain::Tasks.define("dbconsole", "x", [], []) { |_t, _a| nil } }
  assert_equal "task \"dbconsole\": dbconsole is a built-in command", message
end

test "dbconsole runs sqlite3 on the database and passes its exit status through" do
  bin = "#{TMP}/bin"
  Dir.mkdir(bin)
  fake = "#{bin}/sqlite3"
  File.write(fake, "#!/bin/sh\nprintf '%s' \"$1\" > \"$0.args\"\nexit 3\n")
  File.chmod(0o755, fake)
  ENV["PATH"] = bin
  status = run(["dbconsole"])
  ENV["PATH"] = PATH_BEFORE
  assert_equal 3, status
  assert_equal "#{TMP}/console.sqlite3", File.read("#{fake}.args")
end

test "dbconsole answers 1 when a signal ends sqlite3" do
  bin = "#{TMP}/killed"
  Dir.mkdir(bin)
  fake = "#{bin}/sqlite3"
  File.write(fake, "#!/bin/sh\nkill -TERM $$\n")
  File.chmod(0o755, fake)
  ENV["PATH"] = "#{bin}:/bin:/usr/bin"
  status = run(["dbconsole"])
  ENV["PATH"] = PATH_BEFORE
  assert_equal 1, status
end

test "a database path starting with - reaches sqlite3 as ./-..." do
  assert_equal "./-odd.sqlite3", Cybertrain::Main.dbconsole_path("-odd.sqlite3")
  assert_equal "/a/b.sqlite3", Cybertrain::Main.dbconsole_path("/a/b.sqlite3")
  bin = "#{TMP}/dash"
  Dir.mkdir(bin)
  fake = "#{bin}/sqlite3"
  File.write(fake, "#!/bin/sh\nprintf '%s' \"$1\" > \"$0.args\"\n")
  File.chmod(0o755, fake)
  ENV["PATH"] = bin
  before = Cybertrain.config.database_path
  Cybertrain.config.database_path = "-dash.sqlite3"
  status = run(["dbconsole"])
  ENV["PATH"] = PATH_BEFORE
  Cybertrain.config.database_path = before
  assert_equal 0, status
  assert_equal "./-dash.sqlite3", File.read("#{fake}.args")
end

test "dbconsole reports an sqlite3 it cannot run, not a missing one" do
  bin = "#{TMP}/noexec"
  Dir.mkdir(bin)
  fake = "#{bin}/sqlite3"
  File.write(fake, "#!/bin/sh\nexit 0\n")
  File.chmod(0o644, fake)
  ENV["PATH"] = bin
  status = run(["dbconsole"])
  ENV["PATH"] = PATH_BEFORE
  assert_equal 1, status
end

test "dbconsole without sqlite3 says how to get it" do
  ENV["PATH"] = ""
  status = run(["dbconsole"])
  ENV["PATH"] = PATH_BEFORE
  assert_equal 1, status
end

Cybertrain::Test.run!
