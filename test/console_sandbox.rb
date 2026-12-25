require "stringio"
require "tmpdir"
require "cybertrain"
require "cybertrain/console"
require "cybertrain/test"
require_relative "support/file_tree"
require_relative "support/schema_tables"

# `console --sandbox` (docs/design.md D217): DB.begin_sandbox holds one
# transaction open, DB.end_sandbox rolls it back, and nothing in between
# may end it or write around it. The database is a file, read from a second
# connection to see what was committed. The gen_commit fixture's models
# show the transaction callbacks (COMMIT_LOG). test/main_console.rb runs
# the command itself. SQLite is FFI, so the snapshot comes from the compiled
# binary (NOTES rule 23).
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_commit/db/schema"
require_relative "fixtures/gen_commit/gen/models/commit_message"
require_relative "fixtures/gen_commit/gen/models/commit_note"
require_relative "fixtures/gen_commit/app/models/commit_message"
require_relative "fixtures/gen_commit/app/models/commit_note"

DB = Cybertrain::DB
Cybertrain::Job.handle("noop") { |payload| nil }
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain.config.env = "test"

TMP = Dir.mktmpdir("cybertrain-sandbox")
at_exit { FileTree.remove(TMP) }
PATH = "#{TMP}/sandbox.sqlite3"

DB.connect(PATH, size: 1)
DB.with do |c|
  c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current))
  c.exec_script("CREATE UNIQUE INDEX notes_body ON commit_notes (body)")
  c.execute("INSERT INTO commit_notes (id, body) VALUES (1, 'kept')")
end
DB.disconnect

# What another connection sees: only what was committed.
def committed
  other = DB::Connection.new(PATH)
  bodies = other.execute("SELECT body FROM commit_notes ORDER BY id").map { |row| row["body"].to_s }
  other.close
  bodies.join(",")
end

def sandbox
  DB.connect(PATH, size: 1)
  DB.begin_sandbox
  nil
end

def leave
  DB.end_sandbox
  DB.disconnect
  nil
end

def sql(text)
  DB.with { |c| c.execute(text) }
  nil
end

def script(text)
  DB.with { |c| c.exec_script(text) }
  nil
end

# The message of what ran, "ran" when nothing was raised.
def refusal(kind, text)
  begin
    kind == "script" ? script(text) : sql(text)
  rescue DB::Error => e
    return e.message
  end
  "ran"
end

REFUSED = "refused in the console's sandbox: it would end the transaction that is rolled back on exit"

test "writes last until the sandbox ends, and no further" do
  sandbox
  assert_equal true, DB.sandbox?
  CommitNote.create!(body: "one")
  sql("UPDATE commit_notes SET body = 'changed' WHERE id = 1")
  script("CREATE TABLE extra (id INTEGER); INSERT INTO extra VALUES (1)")
  assert_equal 2, CommitNote.count
  assert_equal "changed", CommitNote.find(1).body
  assert_equal "kept", committed
  leave
  assert_equal false, DB.sandbox?
  assert_equal "kept", committed
  DB.connect(PATH, size: 1)
  assert_equal 0, DB.with { |c| c.execute("SELECT name FROM sqlite_master WHERE name = 'extra'") }.size
  CommitNote.create!(body: "after")
  DB.disconnect
  assert_equal "kept,after", committed
end

test "nested transactions are savepoints of it, and the commit callbacks run" do
  sandbox
  COMMIT_LOG.clear
  CommitMessage.create!(body: "hello")
  assert_includes COMMIT_LOG, "commit hello open=false"
  DB.transaction do
    CommitNote.create!(body: "undone")
    raise DB::Rollback
  end
  DB.transaction(immediate: true) do
    CommitNote.create!(body: "two")
    DB.transaction(requires_new: true) do
      CommitNote.create!(body: "three")
      raise DB::Rollback
    end
  end
  assert_equal "kept,after,two", CommitNote.order(:id).to_a.map { |n| n.body }.join(",")
  leave
  assert_equal "kept,after", committed
end

test "a job enqueued in it is gone with it" do
  DB.connect(PATH, size: 1)
  Cybertrain::Job.install!
  DB.disconnect
  sandbox
  Cybertrain::Job.enqueue("noop", "{}")
  assert_equal 1, DB.with { |c| c.execute("SELECT id FROM cybertrain_jobs") }.size
  leave
  DB.connect(PATH, size: 1)
  assert_equal 0, DB.with { |c| c.execute("SELECT id FROM cybertrain_jobs") }.size
  DB.disconnect
end

test "a COMMIT, an END or a ROLLBACK by hand is refused, however it is spelt" do
  sandbox
  sql("INSERT INTO commit_notes (body) VALUES ('hand')")
  ["COMMIT", "end transaction", "/* x */ Commit;", ";COMMIT", "COMMIT TRANSACTION \"x\"", "ROLLBACK",
   "ROLLBACK TRANSACTION x"].each do |text|
    assert_equal "#{REFUSED} (sql: #{text})", refusal("sql", text)
    assert_equal "#{REFUSED} (sql: #{text})", refusal("script", text)
  end
  text = "INSERT INTO commit_notes (body) VALUES ('hand 2'); COMMIT; INSERT INTO commit_notes (body) VALUES ('hand 3')"
  assert_equal "#{REFUSED} (sql: #{text})", refusal("script", text)
  assert_includes refusal("sql", "BEGIN"), "cannot start a transaction within a transaction"
  assert_equal "ran", refusal("sql", "SAVEPOINT mine")
  assert_equal "ran", refusal("sql", "ROLLBACK TO mine")
  assert_equal "ran", refusal("sql", "RELEASE mine")
  # What was written stays there, for the sandbox only.
  assert_equal 4, CommitNote.count
  leave
  assert_equal "kept,after", committed
end

test "Connection#commit! and #rollback! by hand do not end it" do
  sandbox
  CommitNote.create!(body: "level")
  message = assert_raises("Cybertrain::DB::Error") { DB.with { |c| c.commit! } }
  assert_equal REFUSED, message
  DB.with { |c| c.rollback! }
  DB.with do |c|
    c.begin!
    c.commit!
  end
  assert_equal 3, CommitNote.count
  leave
  assert_equal "kept,after", committed
end

test "an error in a line leaves it open; one that rolls it back ends every write" do
  sandbox
  CommitNote.create!(body: "before")
  assert_includes refusal("sql", "INSERT INTO commit_notes (body) VALUES ('kept')"), "UNIQUE constraint failed"
  assert_equal 3, CommitNote.count
  assert_includes refusal("sql", "INSERT OR ROLLBACK INTO commit_notes (body) VALUES ('kept')"), "UNIQUE constraint failed"
  gone = "the sandbox's transaction is gone (SQLite rolled it back after an error): nothing was committed; " \
         "leave the console and start it again"
  ["INSERT INTO commit_notes (body) VALUES ('late')", "COMMIT", "BEGIN"].each do |text|
    assert_equal "#{gone} (not run: #{text})", refusal("sql", text)
    assert_equal "#{gone} (not run: #{text})", refusal("script", text)
  end
  message = assert_raises("Cybertrain::DB::Error") { CommitNote.create!(body: "late too") }
  assert_includes message, gone
  leave
  assert_equal "kept,after", committed
end

test "no other connection writes around it" do
  sandbox
  answer = Thread.new do
    begin
      CommitNote.create!(body: "thread")
      "written"
    rescue DB::Error => e
      e.message
    end
  end.value
  lost = "the console's sandbox has one connection, for the console's own thread; " \
         "if that one was lost, leave the console and start it again"
  assert_equal lost, answer
  message = assert_raises("Cybertrain::DB::Error") { DB.connect(PATH, size: 1) }
  assert_equal "DB.connect is refused in the console's sandbox", message
  message = assert_raises("Cybertrain::DB::Error") { DB.begin_sandbox }
  assert_equal "begin_sandbox: a transaction is already open", message
  assert_equal 2, CommitNote.count
  # A connection that closed under it is not replaced by a fresh one.
  DB.with { |c| c.close }
  message = assert_raises("Cybertrain::DB::Error") { CommitNote.create!(body: "reopened") }
  assert_equal lost, message
  message = assert_raises("Cybertrain::DB::Error") { DB.transaction { CommitNote.create!(body: "reopened") } }
  assert_equal lost, message
  leave
  assert_equal "kept,after", committed
end

test "between its end and the disconnect nothing is written" do
  sandbox
  DB.end_sandbox
  assert_raises("Cybertrain::DB::Error") { CommitNote.create!(body: "drain") }
  DB.disconnect
  assert_equal "kept,after", committed
end

test "the banner and the option" do
  console = Cybertrain::Console
  assert_equal 0, console.sandbox_option([])
  assert_equal 1, console.sandbox_option(["--sandbox"])
  assert_equal 1, console.sandbox_option(["-s"])
  assert_equal(-1, console.sandbox_option(["--sandobx"]))
  assert_equal(-1, console.sandbox_option(["--sandbox", "x"]))
  sandbox
  Cybertrain.config.env = "production"
  assert_equal "Cybertrain console (production, sandbox). Type help for commands, exit to quit.\n" \
               "Any modifications you make will be rolled back on exit.\n",
               console.banner_text(Cybertrain.config)
  Cybertrain.config.env = "test"
  out = StringIO.new
  lines = "sql \"INSERT INTO commit_notes (body) VALUES ('typed')\"\nsql \"COMMIT\"\n" \
          "sql \"SELECT COUNT(*) AS n FROM commit_notes\"\n"
  assert_equal 0, console.run(StringIO.new(lines), out, Cybertrain.config)
  assert_includes out.string, ">> (0 rows)\n>> Cybertrain::DB::Error: #{REFUSED} (sql: COMMIT)\n>> n\n-\n3\n(1 row)\n>> \n"
  leave
  assert_equal "kept,after", committed
  assert_equal "Cybertrain console (test). Type help for commands, exit to quit.\n", console.banner_text(Cybertrain.config)
end

Cybertrain::Test.run!
