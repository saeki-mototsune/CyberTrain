# cybertrain-test: bundle test_help -- it requires cybertrain/test_help, whose reset hooks run before every test of the program (D143)
# The bundle's runner and boot (docs/design.md D83):
# Cybertrain::Test::Bundle.run! over a hand-written table in the
# shape gen/tests.rb hands over (two class-form classes and two
# top-level-form files), with its output captured; and Bundle.boot's
# refusal of a database that is not the test one. Application#boot links
# SQLite through FFI, so this runs compiled only (spikes/NOTES.md rule 23).
require "cybertrain"
require "cybertrain/test_help/all"
require "cybertrain/test/bundle"

# One migration, as gen/migrations.rb registers them: boot migrates it
# quietly (no progress lines in the output).
class TestBundleCreateNotes < Cybertrain::Migration::Base
  def change
    create_table "notes" do |t|
      t.string "title"
    end
  end
end
Cybertrain::Migration.register("20261112000000", TestBundleCreateNotes.new)

OLD_RUNS = [0]
ZONES_SEEN = Array.new(0) { "" }

# The classes as gen's rewrite writes them (each method ends in nil).
class ArticleTest < ActiveSupport::TestCase
  def test_title_must_be_present
    begin
      assert true
    end
    nil
  end

  def test_counts
    begin
      assert_equal 1, 0
    end
    nil
  end
end

class FailingSetupTest < ActiveSupport::TestCase
  def setup
    begin
      super
      raise "boom"
    end
    nil
  end

  def test_never_runs
    begin
      flunk("the body ran")
    end
    nil
  end
end

class ZoneTest < ActiveSupport::TestCase
  def test_moves_the_zone
    begin
      Cybertrain::Clock.zone = Cybertrain::TimeZone.find("America/New_York")
    end
    nil
  end

  def test_reads_the_zone
    begin
      ZONES_SEEN << Cybertrain::Clock.zone.zone_name
    end
    nil
  end
end

# gen's Gen::Tests table, run_case and its one method per test, written
# by hand.
FILES = ["test/models/article_test.rb", "test/legacy.rb"].freeze
CASE_FILE = ["test/models/article_test.rb", "test/models/article_test.rb", "test/failing_test.rb", "test/zone_test.rb", "test/zone_test.rb"].freeze
CASE_LINE = [4, 9, 6, 2, 6].freeze
CASE_CLASS = %w[ArticleTest ArticleTest FailingSetupTest ZoneTest ZoneTest].freeze
CASE_NAME = ["title must be present", "counts", "never runs", "moves the zone", "reads the zone"].freeze
CASE_METHOD = %w[test_title_must_be_present test_counts test_never_runs test_moves_the_zone test_reads_the_zone].freeze

def run_bundle_case(i)
  case i
  when 0 then bundle_case_0
  when 1 then bundle_case_1
  when 2 then bundle_case_2
  when 3 then bundle_case_3
  when 4 then bundle_case_4
  end
  nil
end

def bundle_case_0
  t = ArticleTest.new
  if Cybertrain::Test.before_case(t)
    Cybertrain::Test.run_body(t) { t.test_title_must_be_present }
  end
  Cybertrain::Test.after_case(t)
  nil
end

def bundle_case_1
  t = ArticleTest.new
  if Cybertrain::Test.before_case(t)
    Cybertrain::Test.run_body(t) { t.test_counts }
  end
  Cybertrain::Test.after_case(t)
  nil
end

def bundle_case_2
  t = FailingSetupTest.new
  if Cybertrain::Test.before_case(t)
    Cybertrain::Test.run_body(t) { t.test_never_runs }
  end
  Cybertrain::Test.after_case(t)
  nil
end

def bundle_case_3
  t = ZoneTest.new
  if Cybertrain::Test.before_case(t)
    Cybertrain::Test.run_body(t) { t.test_moves_the_zone }
  end
  Cybertrain::Test.after_case(t)
  nil
end

def bundle_case_4
  t = ZoneTest.new
  if Cybertrain::Test.before_case(t)
    Cybertrain::Test.run_body(t) { t.test_reads_the_zone }
  end
  Cybertrain::Test.after_case(t)
  nil
end

def bundle_dispatch = ->(i) { run_bundle_case(i) }

def use_files(files)
  Cybertrain::Test::Bundle.use_table(files, CASE_FILE, CASE_LINE, CASE_CLASS, CASE_NAME, CASE_METHOD)
end

# Bundle.run! over files with argv: its lines, then "exit <status>".
def bundle_lines(files, argv)
  use_files(files)
  Cybertrain::Test::Bundle.capture_output(true)
  status = Cybertrain::Test::Bundle.run!(argv, bundle_dispatch)
  Cybertrain::Test::Bundle.capture_output(false)
  out = Array.new(0) { "" }
  Cybertrain::Test::Bundle.captured_output.each { |line| out << line }
  out << "exit #{status}"
  out
end

def bundle_run(argv)
  bundle_lines(FILES, argv)
end

# ---- boot ----

def bundle_config(env, path)
  c = Cybertrain::Config.new
  c.env = env
  c.database_path = path
  c.secret_key_base = "test-bundle-secret"
  c.views_root = "tmp/test_bundle/views"
  c.public_root = "tmp/test_bundle/public"
  c.log_level = :none
  Cybertrain.config = c
  c
end

def bundle_boot
  Cybertrain::Test::Bundle.boot(Cybertrain::Router.new, ->(name, args, options) { "/" })
end

def boot_refusal
  bundle_boot
  ""
rescue ArgumentError => e
  e.message
end

def make_dir(dir)
  Dir.mkdir(dir) unless File.directory?(dir)
  nil
end

def sqlite_file?(path)
  File.exist?(path) && File.read(path).start_with?("SQLite format 3")
end

test "the output has headings, file:line on failures and pluralised totals" do
  expected = ["test/models/article_test.rb",
              "  ok   ArticleTest: title must be present",
              "  FAIL ArticleTest: counts (test/models/article_test.rb:9)",
              "         Expected: 1",
              "           Actual: 0",
              "test/legacy.rb",
              "  ok   old style",
              "",
              "3 tests, 3 assertions, 1 failure",
              "exit 1"]
  assert_equal expected, bundle_run([])
end

test "-n exact name, method name and /text/ keep only those tests" do
  counts = ["test/models/article_test.rb",
            "  FAIL ArticleTest: counts (test/models/article_test.rb:9)",
            "         Expected: 1",
            "           Actual: 0",
            "",
            "1 test, 1 assertion, 1 failure",
            "exit 1"]
  assert_equal counts, bundle_run(["-n", "counts"])
  assert_equal counts, bundle_run(["-n", "test_counts"])
  assert_equal counts, bundle_run(["-n", "/count/"])
  old = ["test/legacy.rb", "  ok   old style", "", "1 test, 1 assertion, 0 failures", "exit 0"]
  assert_equal old, bundle_run(["-n", "test_old_style"])
  assert_equal old, bundle_run(["-n", "/old_st/"])
  # A later -n replaces an earlier one.
  assert_equal old, bundle_run(["-n", "/t/", "-n", "/old/"])
  assert_equal "3 tests, 3 assertions, 1 failure", bundle_run(["-n", "/t/"])[-2]
end

test "a file filter and -n combine" do
  assert_equal "1 test, 1 assertion, 0 failures", bundle_run(["test/legacy.rb", "-n", "old style"])[-2]
  assert_equal ["no test matched the filter", "", "0 tests, 0 assertions, 0 failures", "exit 0"], bundle_run(["test/legacy.rb", "-n", "counts"])
  assert_equal "2 tests, 2 assertions, 1 failure", bundle_run(["./test/models/article_test.rb"])[-2]
  assert_equal "2 tests, 2 assertions, 1 failure", bundle_run(["test/models"])[-2]
  assert_equal "3 tests, 3 assertions, 1 failure", bundle_run(["test/", "test/legacy.rb"])[-2]
end

test "0 tests is not a failure" do
  # A filter that keeps none says so.
  assert_equal ["no test matched the filter", "", "0 tests, 0 assertions, 0 failures", "exit 0"], bundle_run(["-n", "nothing"])
  assert_equal ["no test matched the filter", "", "0 tests, 0 assertions, 0 failures", "exit 0"], bundle_run(["-n", "/nothing/"])
  assert_equal ["", "0 tests, 0 assertions, 0 failures", "exit 0"], bundle_lines(Array.new(0) { "" }, Array.new(0) { "" })
end

test "bad arguments print the usage and the reason, run nothing and answer 2" do
  before = OLD_RUNS[0]
  usage = Cybertrain::Test::Args::USAGE
  assert_equal [usage, "unknown option --seed", "exit 2"], bundle_run(["--seed", "1"])
  assert_equal [usage, "-n needs a name or /text/", "exit 2"], bundle_run(["-n"])
  assert_equal [usage, "no test file at test/modles", "exit 2"], bundle_run(["test/modles"])
  assert_equal [usage, "-n needs a name or /text/", "exit 2"], bundle_run(["-n", "//"])
  assert_equal [usage, Cybertrain::Test::Args::LINE_FILTER, "exit 2"], bundle_run(["test/legacy.rb:3"])
  assert_equal [usage, Cybertrain::Test::Args.pattern_problem("^count"), "exit 2"], bundle_run(["-n", "/^count/"])
  assert_equal before, OLD_RUNS[0]
end

test "an error outside the body names the step, and a computed name has no line" do
  lines = bundle_lines(["test/failing_test.rb", "test/computed.rb"], [])
  expected = ["test/failing_test.rb",
              "  ERR  FailingSetupTest: never runs (test/failing_test.rb:6)",
              "         in setup: RuntimeError: boom",
              "test/computed.rb",
              "  ERR  computed 2 (test/computed.rb)",
              "         ArgumentError: no line",
              "",
              "2 tests, 0 assertions, 2 failures",
              "exit 1"]
  assert_equal expected, lines
end

test "the arguments are checked before the boot" do
  use_files(FILES)
  assert_nil Cybertrain::Test::Bundle.check_args!(["test/legacy.rb", "-n", "old style"])
end

test "two top-level tests of one name each report their own line" do
  expected = ["test/twice.rb",
              "  ok   same",
              "  FAIL same (test/twice.rb:6)",
              "         second",
              "",
              "2 tests, 1 assertion, 1 failure",
              "exit 1"]
  assert_equal expected, bundle_lines(["test/twice.rb"], [])
end

test "Cybertrain::Test.run! does nothing inside the bundle" do
  before = OLD_RUNS[0]
  refute Cybertrain::Test.bundled?
  Cybertrain::Test.bundled!
  assert Cybertrain::Test.bundled?
  Cybertrain::Test.run!
  # The registered case did not run; the bundle runs it exactly once.
  assert_equal before, OLD_RUNS[0]
  assert_equal "exit 0", bundle_run(["test/legacy.rb"])[-1]
  assert_equal before + 1, OLD_RUNS[0]
  Cybertrain::Test.bundled = false
end

test "boot refuses a database that is not the test one" do
  make_dir("storage")
  path = "storage/development.sqlite3"
  existed = File.exist?(path)
  File.write(path, "keep me") unless existed
  bytes = File.read(path)
  bundle_config("development", path)
  assert_equal "cybertrain test refuses to delete storage/development.sqlite3: it is the development database", boot_refusal
  assert_equal bytes, File.read(path)
  bundle_config("test", path)
  assert_equal "cybertrain test refuses to delete storage/development.sqlite3: it is the development database", boot_refusal
  assert_equal bytes, File.read(path)
  bundle_config("development", "storage/test.sqlite3")
  assert_equal "cybertrain test refuses to delete storage/test.sqlite3: not a test database (env development)", boot_refusal
  File.delete(path) unless existed
  Dir.rmdir("storage") if Dir.children("storage").empty?
  refute Cybertrain::DB.connected?
end

test "CYBERTRAIN_TEST_DATABASE is honoured" do
  make_dir("tmp")
  make_dir("tmp/test_bundle")
  named = "tmp/test_bundle/named.sqlite3"
  other = "tmp/test_bundle/other.sqlite3"
  ENV["CYBERTRAIN_TEST_DATABASE"] = named
  File.delete(named) if File.exist?(named)
  File.write("#{named}-wal", "stale")
  File.write(other, "keep me")
  # Another path than the one named is still refused.
  bundle_config("test", other)
  assert_equal "cybertrain test refuses to delete #{other}: not a test database (env test)", boot_refusal
  assert_equal "keep me", File.read(other)
  c = bundle_config("test", named)
  app = bundle_boot
  assert sqlite_file?(named)
  tables = Cybertrain::DB.with { |conn| conn.execute("SELECT name FROM sqlite_master WHERE name = 'notes'") }
  assert_equal 1, tables.length
  # The mark, as SQLite reads it and as the guard reads it from the header.
  ids = Cybertrain::DB.with { |conn| conn.execute("PRAGMA application_id") }
  assert_equal Cybertrain::Test::Database::TEST_MARKER, ids[0]["application_id"].to_s.to_i
  assert Cybertrain::Test::Database.marked?(named)
  refute File.exist?("#{named}-wal") && File.read("#{named}-wal") == "stale"
  assert app.booted?
  assert Cybertrain::Test.app.booted?
  # Forgery protection is off for the bundle's tests (Rails' test default),
  # and that default does not count as given.
  refute c.csrf
  refute c.csrf_given?
  # Mail has a sender (Rails' from@example.com) unless one was given.
  assert_equal "from@example.com", c.smtp_from
  assert_nil Cybertrain::Test::Bundle.check_database!
  app.shutdown
  Cybertrain::Runtime.reset!
  # ... unless config/app.rb set it.
  c = bundle_config("test", named)
  c.csrf = true
  c.smtp_from = "app@example.com"
  app = bundle_boot
  assert c.csrf
  assert_equal "app@example.com", c.smtp_from
  app.shutdown
  Cybertrain::Runtime.reset!
  ENV.delete("CYBERTRAIN_TEST_DATABASE")
  [named, "#{named}-wal", "#{named}-shm", other].each { |f| File.delete(f) if File.exist?(f) }
end

test "CYBERTRAIN_TEST_DATABASE naming the development or production database is refused and kept" do
  make_dir("tmp")
  make_dir("tmp/test_bundle")
  make_dir("tmp/test_bundle/live")
  # By the file's name.
  named = "tmp/test_bundle/live/production.sqlite3"
  File.write(named, "production data")
  ENV["CYBERTRAIN_TEST_DATABASE"] = named
  bundle_config("test", named)
  assert_equal "cybertrain test refuses to delete #{named}: it is the production database", boot_refusal
  assert_equal "production data", File.read(named)
  # In another letter case, and through a symlink.
  upper = "tmp/test_bundle/live/Development.SQLITE3"
  link = "tmp/test_bundle/live/link.sqlite3"
  File.symlink("production.sqlite3", link)
  paths = [upper, link]
  envs = ["development", "production"]
  i = 0
  while i < paths.length
    ENV["CYBERTRAIN_TEST_DATABASE"] = paths[i]
    bundle_config("test", paths[i])
    assert_equal "cybertrain test refuses to delete #{paths[i]}: it is the #{envs[i]} database", boot_refusal
    i += 1
  end
  # Any other existing file that cybertrain test did not create (whatever
  # config/app.rb or an exported CYBERTRAIN_DATABASE makes it): refused,
  # kept, nothing opened. A SQLite database without the mark, a text file,
  # an empty file beside a write-ahead log with data, a storage-like name.
  live = "tmp/test_bundle/live/blog.sqlite3"
  # The 16-byte SQLite header string, then zeros: application_id 0.
  File.binwrite(live, Cybertrain::Test.binary([83, 81, 76, 105, 116, 101, 32, 102, 111, 114, 109, 97, 116, 32, 51] + Array.new(85) { 0 }))
  text = "tmp/test_bundle/live/notes.sqlite3"
  File.write(text, "keep me")
  empty = "tmp/test_bundle/live/empty.sqlite3"
  File.write(empty, "")
  File.write("#{empty}-wal", "rows not yet checkpointed")
  [live, text, empty].each do |path|
    ENV["CYBERTRAIN_TEST_DATABASE"] = path
    bundle_config("test", path)
    assert_equal "cybertrain test refuses to delete #{path}: not a database cybertrain test created; " \
                 "delete it yourself or name another file", boot_refusal
  end
  assert_equal "keep me", File.read(text)
  assert_equal "rows not yet checkpointed", File.read("#{empty}-wal")
  assert_equal 100, File.size(live)
  # An empty file with no data beside it is all a new database is: taken.
  File.delete("#{empty}-wal")
  assert Cybertrain::Test::Database.deletable?(empty)
  refute Cybertrain::DB.connected?
  ENV.delete("CYBERTRAIN_TEST_DATABASE")
  [link, live, text, empty, named].each { |f| File.delete(f) }
  Dir.rmdir("tmp/test_bundle/live")
end

test "the default exemption is this application's storage/test.sqlite3 in any spelling, not another project's" do
  make_dir("tmp")
  make_dir("tmp/test_bundle")
  make_dir("tmp/test_bundle/other")
  make_dir("tmp/test_bundle/other/storage")
  theirs = "tmp/test_bundle/other/storage/test.sqlite3"
  File.write(theirs, "another project's rows")
  [theirs, File.expand_path(theirs)].each do |path|
    ENV["CYBERTRAIN_TEST_DATABASE"] = path
    bundle_config("test", path)
    assert_equal "cybertrain test refuses to delete #{path}: not a database cybertrain test created; " \
                 "delete it yourself or name another file", boot_refusal
  end
  assert_equal "another project's rows", File.read(theirs)
  ENV.delete("CYBERTRAIN_TEST_DATABASE")
  # The application's own default written another way is still the default.
  [File.expand_path("storage/test.sqlite3"), "storage//test.sqlite3", "./storage/test.sqlite3"].each do |path|
    bundle_config("test", path)
    assert_equal "", Cybertrain::Test::Bundle.refusal
  end
  File.delete(theirs)
  Dir.rmdir("tmp/test_bundle/other/storage")
  Dir.rmdir("tmp/test_bundle/other")
end

test "a symlink found at the path just opened is refused before anything is marked or migrated" do
  make_dir("tmp")
  make_dir("tmp/test_bundle")
  target = "tmp/test_bundle/planted_target.sqlite3"
  link = "tmp/test_bundle/planted.sqlite3"
  File.write(target, "someone's rows")
  File.delete(link) if File.symlink?(link)
  File.symlink("planted_target.sqlite3", link)
  assert_equal "cybertrain test refuses #{link}: it became a symlink while the test database was created " \
               "(nothing was marked or migrated); remove it and run again", Cybertrain::Test::Bundle.opened_problem(link)
  assert_equal "", Cybertrain::Test::Bundle.opened_problem(target)
  assert_equal "", Cybertrain::Test::Bundle.opened_problem("tmp/test_bundle/none.sqlite3")
  File.delete(link)
  File.delete(target)
end

test "storage/test.sqlite3 is taken as it is, unless it is a symlink to another file" do
  make_dir("storage")
  ENV.delete("CYBERTRAIN_TEST_DATABASE")
  bundle_config("test", "storage/test.sqlite3")
  existed = File.exist?("storage/test.sqlite3") || File.symlink?("storage/test.sqlite3")
  unless existed
    # An older, unmarked test database at the default path.
    File.write("storage/test.sqlite3", "an old test database")
    assert_equal "", Cybertrain::Test::Bundle.refusal
    File.delete("storage/test.sqlite3")
    make_dir("tmp/test_bundle")
    File.write("tmp/test_bundle/target.sqlite3", "someone's data")
    File.symlink("../tmp/test_bundle/target.sqlite3", "storage/test.sqlite3")
    assert_equal "cybertrain test refuses to delete storage/test.sqlite3: not a database cybertrain test created; " \
                 "delete it yourself or name another file", Cybertrain::Test::Bundle.refusal
    File.delete("storage/test.sqlite3")
    File.delete("tmp/test_bundle/target.sqlite3")
  end
  Dir.rmdir("storage") if Dir.children("storage").empty?
end

test "CYBERTRAIN_TEST_DATABASE takes a file path only: :memory: and file: URIs are refused before anything opens" do
  ["file:storage/production.sqlite3?mode=rw", "file:tmp/test_bundle/x.sqlite3", ":memory:", "file::memory:?cache=shared"].each do |named|
    ENV["CYBERTRAIN_TEST_DATABASE"] = named
    bundle_config("test", named)
    assert_equal "cybertrain test refuses CYBERTRAIN_TEST_DATABASE #{named.inspect}: name the test database by its file path " \
                 "(not :memory: or a file: URI)", boot_refusal
  end
  ENV.delete("CYBERTRAIN_TEST_DATABASE")
  bundle_config("test", "file:storage/test.sqlite3")
  assert_equal "cybertrain test refuses the database \"file:storage/test.sqlite3\": name the test database by its file path " \
               "(not :memory: or a file: URI)", boot_refusal
  refute Cybertrain::DB.connected?
end

# A configure block runs once, also in the bundle: a production-only
# branch never runs in a test.
CONFIGURE_RUNS = [0]
Cybertrain.configure do |c|
  CONFIGURE_RUNS[0] += 1
  raise "a production-only branch ran under cybertrain test" if c.production?
end

test "config/app.rb's configure blocks run exactly once under cybertrain test" do
  assert_equal 1, CONFIGURE_RUNS[0]
end

test "the shell's mail, SSL, host, log format and telemetry variables do not reach the tests; uploads go to an emptied tmp/test_uploads" do
  make_dir("tmp")
  make_dir("tmp/test_bundle")
  named = "tmp/test_bundle/env.sqlite3"
  ENV["CYBERTRAIN_TEST_DATABASE"] = named
  make_dir("tmp/test_uploads")
  make_dir("tmp/test_uploads/ab")
  File.write("tmp/test_uploads/ab/stale", "from an earlier run")
  ENV["CYBERTRAIN_MAIL_DELIVERY_METHOD"] = "smtp"
  ENV["CYBERTRAIN_FORCE_SSL"] = "1"
  ENV["CYBERTRAIN_HOSTS"] = "blog.example.com"
  ENV["CYBERTRAIN_FILES_ORIGIN"] = "https://files.example.net"
  ENV["CYBERTRAIN_LOG_FORMAT"] = "json"
  ENV["CYBERTRAIN_TELEMETRY_DSN"] = "https://k@collector.example/1"
  c = bundle_config("test", named)
  ENV.delete("CYBERTRAIN_MAIL_DELIVERY_METHOD")
  ENV.delete("CYBERTRAIN_FORCE_SSL")
  ENV.delete("CYBERTRAIN_HOSTS")
  ENV.delete("CYBERTRAIN_FILES_ORIGIN")
  ENV.delete("CYBERTRAIN_LOG_FORMAT")
  ENV.delete("CYBERTRAIN_TELEMETRY_DSN")
  assert_equal :smtp, c.mail_delivery_method
  assert c.force_ssl
  assert c.host_check?
  assert_equal "https://files.example.net", c.files_origin
  assert_equal :json, c.log_format
  assert_equal "https://k@collector.example/1", c.telemetry_dsn
  app = bundle_boot
  assert_equal :test, c.mail_delivery_method
  refute c.force_ssl
  refute c.host_check?
  # Text lines (the generated tests read captured log text) and no report
  # sent to a real collector.
  assert_equal :text, c.log_format
  refute Cybertrain::Logger.json_lines
  assert_equal "", c.telemetry_dsn
  assert_equal [], c.hosts_from_env
  assert_equal "", c.files_origin
  assert_includes c.checked_hosts, "www.example.com"
  # Answered by the (empty) router: neither 403 from the host check nor a
  # redirect to https.
  assert_equal 404, Cybertrain::Test::Client.new(app).get("/nowhere").status
  assert_equal "tmp/test_uploads", c.upload_root
  assert_equal "tmp/test_uploads", Cybertrain::BlobStore.root
  assert File.directory?("tmp/test_uploads")
  assert_equal [], Dir.children("tmp/test_uploads")
  app.shutdown
  Cybertrain::Runtime.reset!
  # A CYBERTRAIN_FORCE_SSL, CYBERTRAIN_LOG_FORMAT or CYBERTRAIN_TELEMETRY_DSN
  # that boot would refuse does not stop the tests.
  ENV["CYBERTRAIN_FORCE_SSL"] = "yes"
  ENV["CYBERTRAIN_LOG_FORMAT"] = "xml"
  ENV["CYBERTRAIN_TELEMETRY_DSN"] = "not a dsn"
  c = bundle_config("test", named)
  ENV.delete("CYBERTRAIN_FORCE_SSL")
  ENV.delete("CYBERTRAIN_LOG_FORMAT")
  ENV.delete("CYBERTRAIN_TELEMETRY_DSN")
  refute c.security_error.empty?
  refute c.log_error.empty?
  refute c.reporting_error.empty?
  app = bundle_boot
  assert app.booted?
  assert_equal "", c.security_error
  assert_equal "", c.log_error
  assert_equal "", c.reporting_error
  app.shutdown
  Cybertrain::Runtime.reset!
  # config/app.rb's own choices stay.
  make_dir("tmp/test_bundle/uploads")
  File.write("tmp/test_bundle/uploads/kept", "mine")
  c = bundle_config("test", named)
  c.mail_delivery_method = :smtp
  c.force_ssl = true
  c.upload_root = "tmp/test_bundle/uploads"
  c.hosts_from_env = ["blog.example.com"]
  c.files_origin = "https://files.example.net"
  c.log_format = :json
  c.telemetry_dsn = "http://k@127.0.0.1:9/7"
  app = bundle_boot
  assert_equal :smtp, c.mail_delivery_method
  assert c.force_ssl
  assert_equal "https://files.example.net", c.files_origin
  assert c.host_check?
  assert_equal :json, c.log_format
  assert Cybertrain::Logger.json_lines
  assert_equal "http://k@127.0.0.1:9/7", c.telemetry_dsn
  assert_equal "tmp/test_bundle/uploads", Cybertrain::BlobStore.root
  assert_equal "mine", File.read("tmp/test_bundle/uploads/kept")
  app.shutdown
  Cybertrain::Runtime.reset!
  ENV.delete("CYBERTRAIN_TEST_DATABASE")
  File.delete("tmp/test_bundle/uploads/kept")
  Dir.rmdir("tmp/test_bundle/uploads")
  [named, "#{named}-wal", "#{named}-shm"].each { |f| File.delete(f) if File.exist?(f) }
end

test "every test starts in the configured time zone" do
  ENV["CYBERTRAIN_TEST_DATABASE"] = "tmp/test_bundle/zone.sqlite3"
  c = bundle_config("test", "tmp/test_bundle/zone.sqlite3")
  c.time_zone = "Asia/Tokyo"
  app = bundle_boot
  ZONES_SEEN.clear
  assert_equal "exit 0", bundle_lines(["test/zone_test.rb"], [])[-1]
  assert_equal ["Asia/Tokyo"], ZONES_SEEN
  app.shutdown
  Cybertrain::Runtime.reset!
  ENV.delete("CYBERTRAIN_TEST_DATABASE")
  zone_db = "tmp/test_bundle/zone.sqlite3"
  [zone_db, "#{zone_db}-wal", "#{zone_db}-shm"].each { |f| File.delete(f) if File.exist?(f) }
end

# The top-level-form files, as gen/tests.rb begins and requires them (the
# cases they register belong to the bundle: run! below leaves them alone).
Cybertrain::Test.begin_file("test/legacy.rb", ["old style"], [3])

test "old style" do
  OLD_RUNS[0] += 1
  assert true
end

Cybertrain::Test.begin_file("test/computed.rb", Array.new(0) { "" }, Array.new(0) { 0 })

test "computed #{1 + 1}" do
  raise ArgumentError, "no line"
end

Cybertrain::Test.begin_file("test/twice.rb", ["same", "same"], [2, 6])

test "same" do
  assert true
end

test "same" do
  flunk("second")
end

Cybertrain::Test.run!
