# cybertrain-test: bundle test_help -- it requires cybertrain/test_help, whose reset hooks run before every test of the program (D143)
require "stringio"
require "cybertrain"
require "cybertrain/test_help/all"
require_relative "support/schema_tables"

# Transactional tests (docs/design.md D165): with
# Test.use_transactional_tests on, the bundle's fixture step loads the
# fixtures once, and each test runs in a transaction rolled back after it.
# A DB.transaction the application opens inside is a SAVEPOINT that acts
# as an outermost transaction: its Rollback undoes only its writes, and
# its end runs after_commit. The gen_commit fixture's models
# (CommitMessage logs every transaction callback to COMMIT_LOG). Driven
# through Test.before_each_bundled, as gen/tests.rb registers the step.
# SQLite is FFI, so the snapshot comes from the compiled binary (NOTES
# rule 23).
require_relative "fixtures/gen_commit/db/schema"
require_relative "fixtures/gen_commit/gen/models/commit_message"
require_relative "fixtures/gen_commit/gen/models/commit_note"
require_relative "fixtures/gen_commit/app/models/commit_message"
require_relative "fixtures/gen_commit/app/models/commit_note"

DB = Cybertrain::DB
Database = Cybertrain::Test::Database

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain.config.env = "test"

DB.connect(":memory:", size: 1)
DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

TABLES = ["commit_messages", "commit_notes"].freeze
FIXTURES = ["INSERT INTO commit_notes (id, body) VALUES (1, 'fixture')"].freeze
Cybertrain::Test.use_transactional_tests = true
Cybertrain::Test.before_each_bundled(lambda do
  Database.clear_and_load_fixtures!(TABLES, FIXTURES, [0], [0], Array.new(0) { "" }, Array.new(0) { "" })
  nil
end)

def note_bodies
  CommitNote.order(:id).to_a.map { |n| n.body }
end

test "a test's writes are rolled back after it" do
  CommitNote.create!(body: "mine")
  assert_equal ["fixture", "mine"], note_bodies
  refute DB.in_transaction?
end

test "the next test sees the fixtures alone, without a second load" do
  assert_equal ["fixture"], note_bodies
  assert_equal 1, Database.loads
end

test "a save runs after_commit at its own end, as outside a test" do
  COMMIT_LOG.clear
  CommitMessage.create!(body: "hello")
  assert_includes COMMIT_LOG, "commit hello open=false"
  assert_includes COMMIT_LOG, "create_commit hello id>0=true saved=true"
end

test "the application's transaction is a savepoint: a Rollback undoes its writes only" do
  CommitNote.create!(body: "kept")
  value = DB.transaction do
    CommitNote.create!(body: "undone")
    raise Cybertrain::DB::Rollback
  end
  assert_nil value
  assert_equal ["fixture", "kept"], note_bodies
  message = assert_raises("ArgumentError") do
    DB.transaction do
      CommitNote.create!(body: "also undone")
      raise ArgumentError, "boom"
    end
  end
  assert_equal "boom", message
  assert_equal ["fixture", "kept"], note_bodies
  assert_equal 7, DB.transaction { |_c| DB.transaction { |_d| 7 } }
end

test "after_rollback runs when the application's transaction rolls back" do
  COMMIT_LOG.clear
  DB.transaction do
    CommitMessage.create!(body: "gone")
    raise Cybertrain::DB::Rollback
  end
  assert_includes COMMIT_LOG, "rollback gone id>0=true open=false"
  refute COMMIT_LOG.include?("commit gone open=false")
  Cybertrain::Test.use_transactional_tests = false
end

test "a test that is not transactional changes the database for good" do
  refute Cybertrain::Test.transactional_case?
  CommitNote.create!(body: "stays")
  Cybertrain::Test.use_transactional_tests = true
end

test "so the next transactional test clears and loads again" do
  assert_equal ["fixture"], note_bodies
  # The test before loaded, being not transactional, and so did this one.
  assert_equal 3, Database.loads
end

test "a COMMIT during the test leaves the writes, and the next test loads again" do
  CommitNote.create!(body: "committed")
  DB.with { |c| c.exec_script("COMMIT") }
end

test "loaded again after the COMMIT" do
  assert_equal ["fixture"], note_bodies
  assert_equal 4, Database.loads
end

test "begin_test_transaction refuses a second one" do
  message = assert_raises("Cybertrain::DB::Error") { DB.begin_test_transaction }
  assert_equal "begin_test_transaction: a test transaction is already open", message
end

test "a DB.connect during the test closes the test's transaction" do
  DB.connect(":memory:", size: 1)
  DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
  CommitNote.create!(body: "new pool")
  refute DB.in_transaction?
end

test "so the next test loads again, on the new pool" do
  assert_equal ["fixture"], note_bodies
  assert_equal 5, Database.loads
end

Cybertrain::Test.run!
