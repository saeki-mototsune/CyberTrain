require "tmpdir"
require "cybertrain/test"
require "cybertrain/cli"
require_relative "support/file_tree"

# build/bin/gen and build/bin/db reused while what they are compiled from
# is unchanged (Cybertrain::CLI::ToolBinary, docs/design.md D12): how a
# line's require is read, the files a program reaches, when a binary is
# fresh, what a build records, the steps of `cybertrain db`, and the gen
# step of `cybertrain build`, `test` and `server --spinel`. Nothing
# is compiled: a stand-in runner writes the binary. CRuby-portable; the
# freshness tests call `spin flags`, so spin must be on PATH.

REPO = File.expand_path("..", __dir__)
ROOT = Dir.mktmpdir("cybertrain-cli-tool-binary")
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

# A framework stand-in (a package spin resolves by path) and an application
# depending on it, as `cybertrain new` and a scaffold leave one.
write("#{FRAMEWORK}/spin.toml", "[package]\nname = \"cybertrain\"\nversion = \"0.0.1\"\n")
write("#{FRAMEWORK}/cybertrain/core.rb", "require \"json\"\nrequire \"cybertrain/db\"\nmodule Cybertrain\nend\n")
write("#{FRAMEWORK}/cybertrain/db.rb", "module Cybertrain\nend\n")
write("#{FRAMEWORK}/cybertrain/migration.rb", "module Cybertrain\nend\n")
write("#{FRAMEWORK}/cybertrain/generator.rb", "module Cybertrain\nend\n")
write("#{APP}/spin.toml", "[package]\nname = \"shop\"\nversion = \"0.1.0\"\n\n[dependencies]\ncybertrain = { path = \"../framework\" }\n")
write("#{APP}/bin/db.rb", "require \"cybertrain/core\"\nrequire_relative \"../config/app\"\nrequire_relative \"../gen/migrations\"\n")
write("#{APP}/bin/gen.rb", "require \"cybertrain/generator\"\nrequire_relative \"../config/routes\"\nrequire_relative \"../db/schema\"\n")
write("#{APP}/config/app.rb", "# settings\n")
write("#{APP}/config/routes.rb", "# routes\n")
write("#{APP}/db/schema.rb", "# schema 1\n")
write("#{APP}/db/migrate/1_create_articles.rb", "# migration\n")
write("#{APP}/gen/migrations.rb", "require \"cybertrain/migration\"\nrequire_relative \"../db/migrate/1_create_articles\"\n")
write("#{APP}/app/models/article.rb", "class Article\nend\n")

TOOL = Cybertrain::CLI::ToolBinary

# Stands in for spin and the tools: records each step, and the build step
# writes the binary (`built` says whether one was on disk when it began);
# `edit` is a file written while the build runs. `fresh` is "" for the real
# answer, else "yes" or "no".
class CliToolBinaryStubRunner < Cybertrain::CLI::Build::Runner
  attr_reader :steps, :had_binary
  attr_accessor :fail_build, :edit, :fresh, :interpreter, :by_ruby, :db_by_ruby, :asks

  def initialize
    @steps = Array.new(0) { "" }
    @had_binary = false
    @fail_build = false
    @edit = ""
    @fresh = ""
    @interpreter = ""
    @by_ruby = ""
    @db_by_ruby = ""
    @asks = false
  end

  def gen_by_ruby(root) = @by_ruby

  # "" for the compiled db.
  def db_by_ruby(root) = @db_by_ruby

  # "" for the compiled gen; else the command that runs it interpreted.
  def gen_interpreter(root)
    @interpreter
  end

  def run_step(root, command)
    @steps << command
    if @asks && command.start_with?("./build/bin/gen")
      File.write("#{root}/build/gen-asks-ruby", "")
      return false
    end
    ["gen", "db"].each do |tool|
      next unless command == "SPIN_DEBUG=1 spin build #{tool}"

      binary = "#{root}/build/bin/#{tool}"
      @had_binary = File.exist?(binary)
      return false if @fail_build

      unless @edit.empty?
        sleep 0.02
        File.write(@edit, File.read(@edit))
      end
      Cybertrain::CLI::Templates.mkdir_p("#{root}/build/bin")
      File.write(binary, "binary")
    end
    true
  end

  def tool_fresh?(root, tool)
    @steps << "fresh? #{tool}"
    return @fresh == "yes" unless @fresh.empty?

    Cybertrain::CLI::ToolBinary.fresh?(root, tool)
  end
end

# `cybertrain test --compiled`'s runner with the same stand-ins: the steps are recorded
# (a build of gen writes its binary), the test program is never stale and
# its run is a step. The freshness check is the real one.
class StubTestRunner < Cybertrain::CLI::TestCommand::Runner
  attr_reader :steps

  def initialize
    @steps = Array.new(0) { "" }
  end

  def ready?
    true
  end

  def run_step(root, command)
    @steps << command
    if command == "SPIN_DEBUG=1 spin build gen"
      Cybertrain::CLI::Templates.mkdir_p("#{root}/build/bin")
      File.write("#{root}/build/bin/gen", "binary")
    end
    true
  end

  def stale?(root, build)
    false
  end

  def gen_interpreter(root)
    ""
  end

  def run_tests(root, argv)
    @steps << "tests"
    0
  end

  def say(text)
    @steps << "say #{text}"
    nil
  end
end

# Waits past the filesystem's mtime granularity, then writes: the file is
# newer than anything written before.
def touch_later(path)
  sleep 0.02
  File.write(path, File.read(path))
end

def write_later(path, text)
  sleep 0.02
  write(path, text)
end

def build(tool)
  runner = CliToolBinaryStubRunner.new
  assert TOOL.build(APP, tool, runner)
  runner
end

# Each path from its last "/<top>/" on, sorted: the scratch tree's own
# spelling, whatever the temporary directory resolves to.
def under(top, files)
  out = Array.new(0) { "" }
  files.each do |path|
    at = path.rindex("/#{top}/")
    out << (at.nil? ? path : path[at + 1, path.size - at - 1].to_s)
  end
  out.sort
end

test "a require is followed when it is one plain string literal at the start of a line" do
  {
    "require \"cybertrain/core\"" => "Rcybertrain/core",
    "require 'json'" => "Rjson",
    "  require(\"a/b\")  " => "Ra/b",
    "require( 'a' )" => "Ra",
    "require_relative \"../config/app\"" => "L../config/app",
    "\trequire_relative('x.rb') # why\r" => "Lx.rb",
    "require \"a\" # require \"b\"" => "Ra",
    # A modifier is taken as true: one file too many is the safe side.
    "require \"a\" if RUBY_ENGINE == \"ruby\"" => "Ra",
    "require_relative \"a\" unless defined?(A)" => "La"
  }.each do |line, expected|
    assert_equal [line, expected], [line, TOOL.requirement(line)]
  end
end

test "a require that is not a plain literal is not known" do
  [
    "require File.join(__dir__, \"..\", \"app\", \"routes\", \"x\")",
    "require name",
    "require \"cybertrain/\#{name}\"",
    "require \"a\\nb\"",
    "require \"\"",
    "require \"a\" + suffix",
    "require \"a\"; require \"b\"",
    "require \"a\" if x; require \"b\"",
    "require \"a\" and other",
    "require(\"a\"",
    "require \"a",
    "require_relative select sleep",
    "x = 1; require \"b\"",
    "begin require \"b\" rescue nil end",
    "ok = require \"b\"",
    "Kernel.require \"b\"",
    "Kernel::require \"b\"",
    "x ? 1 : require(\"b\")",
    "puts(\"a\") && require_relative(\"b\")",
    # A quote left open with the word inside: not read as Ruby reads it.
    "x = /\"/; require \"b\""
  ].each do |line|
    assert_equal [line, "?"], [line, TOOL.requirement(line)]
  end
end

test "the word where it cannot be Kernel's require is nothing" do
  [
    "",
    "   ",
    "# require \"a\"",
    "x = 1 # require y",
    "puts \"add require \\\"\#{line}\\\" to bin/\#{name}.rb\"",
    "out << \"require \\\"cybertrain/assets\\\"\\n\\n\"",
    "raise Error, 'no inflater (require the gzip support)'",
    "return \"\" unless line.start_with?(\"require\")",
    "`require x`",
    "def require(key)",
    "  def self.require(key)",
    "params.require(:article).permit(:title)",
    "params&.require(:article)",
    "x = { require: true }",
    "require: true,",
    "send(:require, 1)",
    "list = %w[load open require",
    "require",
    "requires \"a\"",
    "required = true",
    "require_relatives x",
    "@require = 1",
    "$require = 1",
    "require? x",
    "undef_require \"a\"",
    "load \"b.rb\""
  ].each do |line|
    assert_equal [line, ""], [line, TOOL.requirement(line)]
  end
end

test "sources are the entry and what its requires reach, in every load path directory" do
  flags = TOOL.spin_flags_in(APP)
  assert_equal ["app", "framework"], TOOL.load_path(APP, flags).map { |dir| File.basename(dir) }.sort
  db = TOOL.sources_of(APP, "db", flags)
  assert db.known?
  assert_equal "", db.problem
  assert_equal "#{APP}/bin/db.rb", db.files[0]
  # json is the toolchain's: no file of a load path directory.
  assert_equal ["app/bin/db.rb", "app/config/app.rb", "app/db/migrate/1_create_articles.rb", "app/gen/migrations.rb"],
               under("app", db.files.select { |path| path.include?("/app/") })
  assert_equal ["framework/cybertrain/core.rb", "framework/cybertrain/db.rb", "framework/cybertrain/migration.rb"],
               under("framework", db.files.select { |path| path.include?("/framework/") })
  # db/schema.rb, which the migrator writes, is compiled into gen and not into db.
  gen = TOOL.sources_of(APP, "gen", flags)
  assert_equal ["app/bin/gen.rb", "app/config/routes.rb", "app/db/schema.rb"],
               under("app", gen.files.select { |path| path.include?("/app/") })
  assert_equal ["framework/cybertrain/generator.rb"], under("framework", gen.files.select { |path| path.include?("/framework/") })

  # A name two directories have counts in both; a file required twice, once.
  write("#{ROOT}/two/a/x.rb", "")
  write("#{ROOT}/two/b/x.rb", "require \"x\"\nrequire_relative \"x\"\n")
  write("#{ROOT}/two/main.rb", "require \"x\"\nrequire \"missing\"\nrequire_relative \"gone\"\n__END__\nrequire name\n")
  found = TOOL.sources("#{ROOT}/two/main.rb", ["#{ROOT}/two/a", "#{ROOT}/two/b"])
  assert found.known?
  assert_equal ["two/a/x.rb", "two/b/x.rb", "two/main.rb"], under("two", found.files)
end

test "sources are not known past a require that cannot be followed, a missing entry or a path outside the load path" do
  write("#{ROOT}/odd/main.rb", "require_relative \"a\"\n")
  write("#{ROOT}/odd/a.rb", "# one\n\nrequire File.join(__dir__, \"b\")\n")
  found = TOOL.sources("#{ROOT}/odd/main.rb", ["#{ROOT}/odd"])
  refute found.known?
  assert_equal "#{ROOT}/odd/a.rb:3: a require this check cannot follow", found.problem
  refute TOOL.sources("#{ROOT}/odd/none.rb", ["#{ROOT}/odd"]).known?
  write("#{ROOT}/odd/abs.rb", "require \"/etc/x\"\n")
  refute TOOL.sources("#{ROOT}/odd/abs.rb", ["#{ROOT}/odd"]).known?
  write("#{ROOT}/odd/dot.rb", "require \"./a\"\n")
  refute TOOL.sources("#{ROOT}/odd/dot.rb", ["#{ROOT}/odd"]).known?
end

test "the framework's gen and db programs are ones whose sources are known" do
  # What `cybertrain new` writes in bin/gen.rb and bin/db.rb, against this
  # checkout: a line of the framework that the check cannot follow would
  # cost every application the reuse.
  write("#{ROOT}/real/bin/gen.rb", "require \"cybertrain/generator\"\n")
  write("#{ROOT}/real/bin/db.rb", "require \"cybertrain\"\n")
  ["gen", "db"].each do |tool|
    found = TOOL.sources("#{ROOT}/real/bin/#{tool}.rb", [REPO])
    assert_equal "", found.problem
    assert found.files.size > 20, "#{tool}: #{found.files.size} files"
  end
end

test "a tool is fresh after its build until a file it is compiled from changes" do
  FileTree.remove("#{APP}/build")
  refute TOOL.fresh?(APP, "db")
  runner = build("db")
  assert_equal ["SPIN_DEBUG=1 spin build db"], runner.steps
  assert File.file?("#{APP}/build/bin/db.inputs")
  refute File.exist?("#{APP}/build/bin/db.inputs.tmp")
  assert TOOL.fresh?(APP, "db")
  refute TOOL.fresh?(APP, "gen")

  # What `cybertrain db migrate` writes after db is built: the schema, the
  # models, the test bundle. None is compiled into db.
  write_later("#{APP}/db/schema.rb", "# schema 2\n")
  write("#{APP}/gen/models/article.rb", "class Article\nend\n")
  write("#{APP}/gen/tests.rb", "# tests\n")
  write("#{APP}/gen/app.rb", "require_relative \"models/article\"\n")
  touch_later("#{APP}/app/models/article.rb")
  touch_later("#{APP}/bin/gen.rb")
  touch_later("#{FRAMEWORK}/cybertrain/generator.rb")
  write("#{APP}/storage/development.sqlite3", "db")
  assert TOOL.fresh?(APP, "db")

  # Each file db is compiled from, the application's and the framework's.
  ["#{APP}/bin/db.rb", "#{APP}/config/app.rb", "#{APP}/gen/migrations.rb", "#{APP}/db/migrate/1_create_articles.rb",
   "#{FRAMEWORK}/cybertrain/core.rb", "#{FRAMEWORK}/cybertrain/db.rb", "#{FRAMEWORK}/cybertrain/migration.rb"].each do |path|
    build("db")
    assert TOOL.fresh?(APP, "db"), path
    touch_later(path)
    refute TOOL.fresh?(APP, "db"), path
  end
  build("db")
  assert TOOL.fresh?(APP, "db")
end

test "gen is stale after a migration changed the schema, not after its own output" do
  build("gen")
  assert TOOL.fresh?(APP, "gen")
  write_later("#{APP}/gen/routes.rb", "# routes\n")
  write("#{APP}/gen/models/article.rb", "class Article\n  # again\nend\n")
  touch_later("#{APP}/bin/db.rb")
  assert TOOL.fresh?(APP, "gen")
  write_later("#{APP}/db/schema.rb", "# schema 3\n")
  refute TOOL.fresh?(APP, "gen")
  build("gen")
  assert TOOL.fresh?(APP, "gen")
  touch_later("#{APP}/config/routes.rb")
  refute TOOL.fresh?(APP, "gen")
end

test "a copy of the application with its times kept runs the tool it was copied with" do
  build("gen")
  copy = "#{ROOT}/copy"
  assert system("cp -a #{APP} #{copy}")
  assert_equal File.read("#{APP}/build/bin/gen.inputs"), TOOL.record_text(copy, "gen")
  assert TOOL.fresh?(copy, "gen")
  # A source that reads where it is ties the binary to its directory.
  write_later("#{APP}/config/routes.rb", "# routes of __dir" + "__\n")
  assert_includes TOOL.record_text(APP, "gen"), "\nroot: #{File.realpath(APP)}\n"
  refute TOOL.record_text(copy, "gen").include?("\nroot: ")
  write_later("#{APP}/config/routes.rb", "# routes\n")
  FileTree.remove(copy)
end

test "a tool is stale when its record is missing or differs from what it would be built from now" do
  build("db")
  record = "#{APP}/build/bin/db.inputs"
  kept = File.read(record)
  assert_equal kept, TOOL.inputs_record(APP, "db", TOOL.spin_flags_in(APP), TOOL.sources_of(APP, "db", TOOL.spin_flags_in(APP)).files)
  assert kept.start_with?("build: SPIN_DEBUG=1 spin build db\nflags: ")
  assert_includes kept, "\nspin.toml:\n[package]\nname = \"shop\"\n"
  assert_includes kept, "\nspin.lock:\n"
  assert_includes kept, "\nsources:\n"
  # The application's own directory is not in it: its sources from it, its
  # -I as ".", the framework's as they are.
  refute kept.include?(APP), "the record names the application's directory"
  assert_includes kept, "\nbin/db.rb\n"
  assert_includes kept.split("\n")[1], " -I ."

  # A new migration: gen/migrations.rb changes, and the list with it.
  write("#{APP}/db/migrate/2_add_body.rb", "# migration\n")
  assert_equal kept, TOOL.record_text(APP, "db")
  assert TOOL.fresh?(APP, "db")
  write_later("#{APP}/gen/migrations.rb", "require \"cybertrain/migration\"\nrequire_relative \"../db/migrate/1_create_articles\"\nrequire_relative \"../db/migrate/2_add_body\"\n")
  refute TOOL.fresh?(APP, "db")
  refute kept == TOOL.record_text(APP, "db")
  assert_includes TOOL.record_text(APP, "db"), "\ndb/migrate/2_add_body.rb\n"
  build("db")
  assert TOOL.fresh?(APP, "db")

  # A file a require names appears: the list differs, whatever its time.
  kept = File.read(record)
  write("#{FRAMEWORK}/json.rb", "# shadows the toolchain's\n")
  refute kept == TOOL.record_text(APP, "db")
  refute TOOL.fresh?(APP, "db")
  File.delete("#{FRAMEWORK}/json.rb")
  assert TOOL.fresh?(APP, "db")

  # spin.toml, as it is: a repointed dependency or another allocator.
  toml = File.read("#{APP}/spin.toml")
  File.write("#{APP}/spin.toml", "#{toml}# allocator = \"jemalloc\"\n")
  refute TOOL.fresh?(APP, "db")
  File.write("#{APP}/spin.toml", toml)
  assert TOOL.fresh?(APP, "db")

  # The record or the binary gone, or a record of another build.
  File.write(record, "build: spin build db\n")
  refute TOOL.fresh?(APP, "db")
  File.delete(record)
  refute TOOL.fresh?(APP, "db")
  build("db")
  File.delete("#{APP}/build/bin/db")
  refute TOOL.fresh?(APP, "db")
  build("db")
  assert TOOL.fresh?(APP, "db")
end

test "a build whose record no longer holds starts without the binary; a first build keeps what spin has" do
  FileTree.remove("#{APP}/build")
  write("#{APP}/build/bin/db", "built by hand")
  # No record: nothing says the binary is wrong, and spin decides.
  runner = build("db")
  assert runner.had_binary
  # A record and a changed source: spin would reuse a binary newer than
  # the edit (one the source was edited under), so the binary goes first.
  touch_later("#{APP}/config/app.rb")
  runner = build("db")
  refute runner.had_binary
  assert TOOL.fresh?(APP, "db")
end

test "a source edited while the tool was built is newer than the record" do
  runner = CliToolBinaryStubRunner.new
  runner.edit = "#{APP}/config/app.rb"
  assert TOOL.build(APP, "db", runner)
  refute TOOL.fresh?(APP, "db")
  build("db")
  assert TOOL.fresh?(APP, "db")
end

test "a failed build leaves no record, and neither does a program whose sources are not known" do
  build("db")
  touch_later("#{APP}/config/app.rb")
  runner = CliToolBinaryStubRunner.new
  runner.fail_build = true
  refute TOOL.build(APP, "db", runner)
  refute File.exist?("#{APP}/build/bin/db.inputs")
  refute File.exist?("#{APP}/build/bin/db.inputs.tmp")
  refute TOOL.fresh?(APP, "db")

  config = File.read("#{APP}/config/app.rb")
  File.write("#{APP}/config/app.rb", "require File.join(__dir__, \"extra\")\n")
  assert_equal "", TOOL.record_text(APP, "db")
  runner = build("db")
  assert_equal ["SPIN_DEBUG=1 spin build db"], runner.steps
  refute File.exist?("#{APP}/build/bin/db.inputs")
  refute File.exist?("#{APP}/build/bin/db.inputs.tmp")
  refute TOOL.fresh?(APP, "db")
  # Every run asks spin, which has the last word, as before the check.
  runner = build("db")
  assert runner.had_binary
  File.write("#{APP}/config/app.rb", config)
  build("db")
  assert TOOL.fresh?(APP, "db")
end

test "db commands generate first, and again after migrate and rollback" do
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["migrate"], runner)
  assert_equal ["fresh? gen", "./build/bin/gen", "fresh? db", "./build/bin/db migrate", "fresh? gen", "./build/bin/gen"], runner.steps
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["rollback", "2"], runner)
  assert_equal ["fresh? gen", "./build/bin/gen", "fresh? db", "./build/bin/db rollback 2", "fresh? gen", "./build/bin/gen"], runner.steps
  ["status", "schema:dump"].each do |command|
    runner = CliToolBinaryStubRunner.new
    runner.fresh = "yes"
    assert_equal 0, Cybertrain::CLI::Build.run_db(APP, [command], runner)
    assert_equal ["fresh? gen", "./build/bin/gen", "fresh? db", "./build/bin/db #{command}"], runner.steps
  end
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["a b", ""], runner)
  assert_equal "./build/bin/db 'a b' ''", runner.steps[3]
end

test "a stale tool is built by spin in debug mode, then run; a failed build stops the command" do
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "no"
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["status"], runner)
  assert_equal ["fresh? gen", "SPIN_DEBUG=1 spin build gen", "./build/bin/gen",
                "fresh? db", "SPIN_DEBUG=1 spin build db", "./build/bin/db status"], runner.steps
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "no"
  runner.fail_build = true
  assert_equal 1, Cybertrain::CLI::Build.run_db(APP, ["migrate"], runner)
  assert_equal ["fresh? gen", "SPIN_DEBUG=1 spin build gen"], runner.steps
end

# D144: with a fluxpinel, a stale gen is run from its sources, not compiled;
# db is still built (only gen is interpreted), and a fresh gen binary runs
# as it is.
test "a stale gen runs with the interpreter when there is one, and is not built" do
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "no"
  runner.interpreter = "'/opt/fluxpinel' -I'/fw' bin/gen.rb"
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["status"], runner)
  assert_equal ["fresh? gen", "'/opt/fluxpinel' -I'/fw' bin/gen.rb",
                "fresh? db", "SPIN_DEBUG=1 spin build db", "./build/bin/db status"], runner.steps
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  runner.interpreter = "'/opt/fluxpinel' -I'/fw' bin/gen.rb"
  assert Cybertrain::CLI::Build.run_tool(APP, "gen", "--embed-views", runner)
  assert_equal ["fresh? gen", "./build/bin/gen --embed-views"], runner.steps
  assert_equal "x bin/gen.rb --embed-views", Cybertrain::CLI::Build.interpreted("x bin/gen.rb", "--embed-views")
  assert_equal "'/opt/fluxpinel' -I'/a b' -I'/c' bin/gen.rb",
               Cybertrain::CLI::Build.interpreter_command("/opt/fluxpinel", ["/a b", "/c"])
  ENV["CYBERTRAIN_GEN"] = "compiled"
  assert_equal "", Cybertrain::CLI::Build.gen_interpreter(APP)
  ENV["CYBERTRAIN_GEN"] = ""
end

# D144: without a fluxpinel the interpreter is the ruby on PATH, and with
# neither (or a ruby that is too old, PROBE's exit 3) gen is compiled.
test "without a fluxpinel the ruby on PATH runs a stale gen" do
  path = ENV["PATH"].to_s
  home = ENV["CYBERTRAIN_HOME"].to_s
  given = ENV["CYBERTRAIN_FLUXPINEL"].to_s
  tools = "#{ROOT}/tools"
  write("#{tools}/spin", "#!/bin/sh\necho -I /fw\n")
  write("#{tools}/ruby", "#!/bin/sh\nexit 0\n")
  File.chmod(0o755, "#{tools}/spin")
  File.chmod(0o755, "#{tools}/ruby")
  ENV["CYBERTRAIN_HOME"] = "#{ROOT}/no-home"
  ENV["CYBERTRAIN_FLUXPINEL"] = ""
  ENV["PATH"] = "#{tools}:/usr/bin:/bin"
  by_ruby = Cybertrain::CLI::Build.gen_interpreter(APP)
  write("#{tools}/ruby", "#!/bin/sh\nexit 3\n")
  too_old = Cybertrain::CLI::Build.gen_interpreter(APP)
  ENV["PATH"] = path
  ENV["CYBERTRAIN_HOME"] = home
  ENV["CYBERTRAIN_FLUXPINEL"] = given
  assert by_ruby.start_with?("ruby "), by_ruby
  assert by_ruby.end_with?(" bin/gen.rb"), by_ruby
  assert_includes by_ruby, "/fw"
  assert_equal "", too_old
end

# D144: db runs by CRuby alone (it needs the FFI), and not a fresh binary's.
test "a stale db runs by CRuby when there is one, and is not built" do
  by_ruby = "ruby -E UTF-8 -I'/fw' -r cybertrain/preview bin/db.rb"
  assert_equal by_ruby, Cybertrain::CLI::CrubyTest.db_command(["/fw"])
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "no"
  runner.interpreter = "ruby bin/gen.rb"
  runner.db_by_ruby = by_ruby
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["rollback", "2"], runner)
  assert_equal ["fresh? gen", "ruby bin/gen.rb", "fresh? db", "#{by_ruby} rollback 2",
                "fresh? gen", "ruby bin/gen.rb"], runner.steps
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  runner.db_by_ruby = by_ruby
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["status"], runner)
  assert_equal ["fresh? gen", "./build/bin/gen", "fresh? db", "./build/bin/db status"], runner.steps
end

test "db is compiled without a ruby that loads fiddle, for a framework without the preview and on request" do
  path = ENV["PATH"].to_s
  tools = "#{ROOT}/db_tools"
  write("#{tools}/spin", "#!/bin/sh\necho -I #{ROOT}/with_preview\n")
  write("#{tools}/ruby", "#!/bin/sh\nexit 0\n")
  File.chmod(0o755, "#{tools}/spin")
  File.chmod(0o755, "#{tools}/ruby")
  ENV["PATH"] = "#{tools}:/usr/bin:/bin"
  without_preview = Cybertrain::CLI::Build.db_by_ruby(APP)
  write("#{ROOT}/with_preview/cybertrain/preview.rb", "# the preview\n")
  by_ruby = Cybertrain::CLI::Build.db_by_ruby(APP)
  ENV["CYBERTRAIN_GEN"] = "compiled"
  compiled = Cybertrain::CLI::Build.db_by_ruby(APP)
  ENV["CYBERTRAIN_GEN"] = ""
  write("#{tools}/ruby", "#!/bin/sh\nexit 4\n")
  without_fiddle = Cybertrain::CLI::Build.db_by_ruby(APP)
  ENV["PATH"] = path
  assert by_ruby.end_with?("/with_preview' -r cybertrain/preview bin/db.rb"), by_ruby
  assert_equal ["", "", ""], [without_preview, compiled, without_fiddle]
end

# D272: a compiled gen has no source of a block to read, so CRuby runs gen
# for such routes, though the binary is fresh.
test "routes with a block of the server's are drawn by CRuby" do
  files = Cybertrain::Gen::RouteFiles
  { "get \"/a\", to: \"b#c\"" => false, "# ->(request) { }" => false, "constraints(Foo.new) do" => false,
    "constraints(->(request) { true }) do" => true, "constraints(Foo.new(1)) do" => true,
    "constraints Foo.method(:open?) do" => true, "get \"/a\", to: redirect(\"/b\")" => false,
    "get \"/a\", to: redirect(status: 302) { |params| params[:id] }" => true, "direct(:home) { \"/x\" }" => false,
    "direct :home do |options|" => true, "resolve(\"Cart\") { |cart, options| cart_path(options) }" => true,
    "x = lambda { |request| request }" => true, "constraints(STRICT) do" => true, "constraints strict do" => true,
    "get \"/a\", constraints: strict" => true, "get \"/a\", :constraints => STRICT" => true,
    "get \"/a\", to: redirect(MOVE)" => true, "constraints(AdminOnly) do" => false, "constraints(Api::V1) do" => false,
    "constraints(Foo.new 3) do" => true, "constraints(Foo[3]) do" => true, "constraints(Foo[low: 3]) do" => true,
    "constraints(Foo::STRICT) do" => true, "constraints(Foo.strict) do" => true, "constraints(Foo.of(\"pro\")) do" => true,
    "constraints((Foo.new 3)) do" => true, "constraints(Foo.new.with(plan: 1)) do" => true, "constraints(@strict) do" => true,
    "constraints($strict) do" => true, "with_options(constraints: Foo::STRICT) do" => true,
    "get \"/a\", to: redirect(Mover[1])" => true, "get \"/a\", to: redirect(Mover::NEWS)" => true,
    "get \"/a\", constraints:\n Foo.new(3)" => true, "get \"/a\", constraints: Foo.new, to: \"b#c\"" => false,
    "constraints(Foo.new do |foo|" => true, "scope constraints: Foo.new do" => false,
    "constraints(Strict) { }; Strict = Foo.new(3)" => true, "constraints(Strict) { }\n Strict = Foo.new(3)" => true,
    "get \"/a\", to:redirect(Mover.new(3))" => true, "get \"/a\", to: :redirect, via: :get" => false,
    "constraints(::Foo.new()) do" => false, "get \"/redirect\", to: \"redirect#show\"" => false,
    "resource :redirect, only: :new" => false, "get \"/a\", to: redirect { \"/x\" }" => false,
    "get \"/a\", to: redirect(Mover.new, status: 302)" => false,
    "constraints subdomain: \"a\" do" => false, "get \"/:a\", constraints: { a: /b/ }" => false }.each do |line, expected|
    write("#{APP}/config/routes.rb", "# routes\n  #{line}\n")
    assert_equal "#{line} #{expected}", "#{line} #{files.blocks?(APP)}"
  end

  write("#{APP}/config/routes/api.rb", "get \"/x\", to: redirect { |params| \"/\" }\n")
  write("#{APP}/config/routes.rb", "draw :api\n")
  assert files.blocks?(APP), "a file of config/routes"
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  runner.interpreter = "ruby -E UTF-8 -I'/fw' bin/gen.rb"
  assert Cybertrain::CLI::Build.run_tool(APP, "gen", "--embed-views", runner)
  assert_equal ["ruby -E UTF-8 -I'/fw' bin/gen.rb --embed-views"], runner.steps
  # Without a Ruby the binary runs, and says what it cannot read.
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  assert Cybertrain::CLI::Build.run_tool(APP, "gen", "", runner)
  assert_equal ["fresh? gen", "./build/bin/gen"], runner.steps
  # And when the compiler stops at the block first, the command says it.
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "no"
  runner.fail_build = true
  assert !Cybertrain::CLI::Build.run_tool(APP, "gen", "", runner), "no gen"
  File.delete("#{APP}/config/routes/api.rb")
  # An object that no line shows: the compiled gen asks for a Ruby.
  write("#{APP}/config/routes.rb", "scope(Shared.options) do\n")
  Cybertrain::CLI::Templates.mkdir_p("#{APP}/build")
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  runner.asks = true
  runner.by_ruby = "ruby -I'/fw' bin/gen.rb"
  assert Cybertrain::CLI::Build.run_tool(APP, "gen", "--embed-views", runner)
  assert_equal ["fresh? gen", "./build/bin/gen --embed-views", "ruby -I'/fw' bin/gen.rb --embed-views"], runner.steps
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "yes"
  runner.asks = true
  assert !Cybertrain::CLI::Build.run_tool(APP, "gen", "", runner), "no Ruby"
  assert_equal ["fresh? gen", "./build/bin/gen"], runner.steps
  assert !File.exist?("#{APP}/build/gen-asks-ruby"), "asked once"
  write("#{APP}/config/routes.rb", "# routes\n")
end

test "db status after db migrate builds nothing when the migration changed only what the tools write" do
  # The whole sequence with the real freshness check: the first command
  # builds both tools; its migration rewrites db/schema.rb (compiled into
  # gen, not into db) and gen then writes gen/**.
  FileTree.remove("#{APP}/build")
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["migrate"], runner)
  assert_equal ["fresh? gen", "SPIN_DEBUG=1 spin build gen", "./build/bin/gen",
                "fresh? db", "SPIN_DEBUG=1 spin build db", "./build/bin/db migrate",
                "fresh? gen", "./build/bin/gen"], runner.steps
  write_later("#{APP}/gen/models/article.rb", "class Article\n  # written by gen\nend\n")
  write("#{APP}/gen/tests.rb", "# tests, again\n")
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["status"], runner)
  assert_equal ["fresh? gen", "./build/bin/gen", "fresh? db", "./build/bin/db status"], runner.steps

  # A migration that changes the schema: gen is built again for the second
  # generation, db is not; the next command builds nothing.
  write_later("#{APP}/db/schema.rb", "# schema 4\n")
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["status"], runner)
  assert_equal ["fresh? gen", "SPIN_DEBUG=1 spin build gen", "./build/bin/gen", "fresh? db", "./build/bin/db status"], runner.steps

  # An edit to what db is compiled from: db is built again, gen is not.
  touch_later("#{APP}/config/app.rb")
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["status"], runner)
  assert_equal ["fresh? gen", "./build/bin/gen", "fresh? db", "SPIN_DEBUG=1 spin build db", "./build/bin/db status"], runner.steps
  refute runner.had_binary
end

# The three commands' steps, each with a runner of its own; build/bin/shop
# stands in for the application's binary, which `cybertrain build` copies;
# it is gone again before the server starts, which therefore always has its
# incremental build to run.
def build_test_server_steps
  write("#{APP}/build/bin/shop", "application")
  out = Array.new(0) { "" }
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run(APP, "shop", runner)
  out << runner.steps.join(", ")
  File.delete("#{APP}/build/bin/shop")
  tests = StubTestRunner.new
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, ["--compiled", "--skip-check"], tests)
  out << tests.steps.join(", ")
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run_server(APP, "shop", "", runner)
  out << runner.steps.join(", ")
  FileTree.remove("#{APP}/dist")
  out
end

test "build, test and server after db migrate run gen as it is, until a file gen is compiled from changes" do
  write("#{APP}/test/models/article_test.rb", "require \"test_helper\"\n")
  FileTree.remove("#{APP}/build")
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run_db(APP, ["migrate"], runner)
  assert_equal "SPIN_DEBUG=1 spin build gen", runner.steps[1]
  # What the migration and the second generation wrote, and what every
  # later gen step writes: all newer than the binary, none compiled into it.
  write_later("#{APP}/gen/models/article.rb", "class Article\n  # written by gen, again\nend\n")
  write("#{APP}/gen/tests.rb", "# tests, a third time\n")
  write("#{APP}/gen/views.rb", "# the embedded views\n")
  # `cybertrain build` embeds and restores with the one binary: the first
  # step wrote gen/views.rb, and the second ran gen all the same.
  build_steps = "fresh? gen, ./build/bin/gen --embed-views --embed-public, spin build shop, fresh? gen, ./build/bin/gen"
  test_steps = "./build/bin/gen, tests, say #{Cybertrain::CLI::TestCommand::RAN}"
  server_steps = "fresh? gen, ./build/bin/gen, spin build shop -- --incremental, spin run shop"
  assert_equal [build_steps, test_steps, server_steps], build_test_server_steps

  # A route added: gen is compiled from config/routes.rb, so the first
  # command to generate builds gen, and the ones after it do not.
  touch_later("#{APP}/config/routes.rb")
  steps = build_test_server_steps
  assert_equal "fresh? gen, SPIN_DEBUG=1 spin build gen, ./build/bin/gen --embed-views --embed-public, spin build shop, fresh? gen, ./build/bin/gen", steps[0]
  assert_equal [test_steps, server_steps], [steps[1], steps[2]]

  touch_later("#{APP}/db/schema.rb")
  tests = StubTestRunner.new
  assert_equal 0, Cybertrain::CLI::TestCommand.run(APP, ["--compiled", "--skip-check"], tests)
  assert_equal ["SPIN_DEBUG=1 spin build gen", "./build/bin/gen", "tests", "say #{Cybertrain::CLI::TestCommand::RAN}"], tests.steps
  touch_later("#{APP}/bin/gen.rb")
  runner = CliToolBinaryStubRunner.new
  assert_equal 0, Cybertrain::CLI::Build.run_server(APP, "shop", "4000", runner)
  assert_equal ["fresh? gen", "SPIN_DEBUG=1 spin build gen", "./build/bin/gen", "spin build shop -- --incremental", "spin run shop -- 4000"], runner.steps
  refute runner.had_binary
  assert_equal [build_steps, test_steps, server_steps], build_test_server_steps
end

# The restore runs whatever happened before it, and the build's result is
# the first failure's.
test "cybertrain build stops at a gen that cannot be built, and still restores the embedded tables" do
  write("#{APP}/build/bin/shop", "application")
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "no"
  runner.fail_build = true
  assert_equal 1, Cybertrain::CLI::Build.run(APP, "shop", runner)
  assert_equal ["fresh? gen", "SPIN_DEBUG=1 spin build gen", "fresh? gen", "SPIN_DEBUG=1 spin build gen"], runner.steps
  refute File.exist?("#{APP}/dist")
  runner = CliToolBinaryStubRunner.new
  runner.fresh = "no"
  runner.fail_build = true
  assert_equal 1, Cybertrain::CLI::Build.run_server(APP, "shop", "", runner)
  assert_equal ["fresh? gen", "SPIN_DEBUG=1 spin build gen"], runner.steps
end

Cybertrain::Test.run!
