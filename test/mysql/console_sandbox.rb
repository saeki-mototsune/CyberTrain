# `console --sandbox` on MySQL (docs/design.md D217), against a real server
# (CYBERTRAIN_TEST_MYSQL_URL, as test/mysql/connection.rb explains): the
# transaction is rolled back at the end, the statements MySQL would commit
# it at are refused, and once it is gone nothing runs. test/console_sandbox.rb
# is the same on SQLite. The table is this program's own (csb_notes).
ENV["SPINEL_WORKERS"] = "1"
# cybertrain-test: standalone -- beside tests of other subsystems, callbacks' tables are created and a warning is logged (D143)

require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/test"

DB = Cybertrain::DB

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

OTHER = DB::Connection.new(URL)
OTHER.exec_script("DROP TABLE IF EXISTS csb_notes; " \
                  "CREATE TABLE csb_notes (id BIGINT AUTO_INCREMENT PRIMARY KEY, body VARCHAR(50) NOT NULL); " \
                  "INSERT INTO csb_notes (id, body) VALUES (1, 'kept')")

def committed
  OTHER.execute("SELECT body FROM csb_notes ORDER BY id").map { |row| row["body"].to_s }.join(",")
end

def sandbox
  DB.connect(URL, size: 1)
  DB.begin_sandbox
  nil
end

def leave
  DB.end_sandbox
  DB.disconnect
  nil
end

def insert(body)
  DB.with { |c| c.execute("INSERT INTO csb_notes (body) VALUES (?)", [body]) }
  nil
end

def rows_here
  DB.with { |c| c.execute("SELECT id FROM csb_notes") }.size
end

# "refused", "gone", "ran", or another error's message.
def outcome(kind, text)
  begin
    DB.with do |c|
      kind == "script" ? c.exec_script(text) : c.execute(text)
      nil
    end
  rescue DB::Error => e
    return "refused" if e.message.start_with?("refused in the console's sandbox")
    return "gone" if e.message.start_with?("the sandbox's transaction is gone")

    return e.message
  end
  "ran"
end

test "writes and nested transactions are rolled back at the end" do
  sandbox
  insert("one")
  DB.transaction do
    insert("undone")
    raise DB::Rollback
  end
  DB.transaction { insert("two") }
  assert_equal 3, rows_here
  assert_equal "kept", committed
  leave
  assert_equal "kept", committed
end

test "what MySQL would commit the transaction at is refused" do
  sandbox
  insert("one")
  ["COMMIT", "commit work", "/* x */ COMMIT", "/*! COMMIT */", "/*!80000 COMMIT */", "ROLLBACK", "ROLLBACK WORK",
   "BEGIN", "START TRANSACTION", "SET autocommit = 1", "CREATE TABLE csb_other (id INT)",
   "ALTER TABLE csb_notes ADD COLUMN n INT", "TRUNCATE TABLE csb_notes", "DROP TABLE csb_notes",
   "LOCK TABLES csb_notes WRITE", "ANALYZE TABLE csb_notes", "CALL something()"].each do |text|
    assert_equal "refused", outcome("sql", text)
    assert_equal "refused", outcome("script", text)
  end
  assert_equal "refused", outcome("script", "INSERT INTO csb_notes (body) VALUES ('a;b'); COMMIT")
  assert_equal 2, rows_here
  ["SAVEPOINT mine", "ROLLBACK TO mine", "RELEASE SAVEPOINT mine", "SHOW TABLES", "EXPLAIN SELECT * FROM csb_notes",
   "(SELECT 1) UNION (SELECT 2)", "UPDATE csb_notes SET body = 'COMMIT; x'"].each do |text|
    assert_equal "ran", outcome("script", text)
  end
  message = assert_raises("Cybertrain::DB::Error") { DB.with { |c| c.commit! } }
  assert_equal "refused in the console's sandbox: it would end the transaction that is rolled back on exit", message
  DB.with { |c| c.rollback! }
  assert_equal 2, rows_here
  leave
  assert_equal "kept", committed
end

test "after the server ended the session nothing is written" do
  sandbox
  insert("one")
  id = DB.with { |c| c.execute("SELECT CONNECTION_ID() AS id") }[0]["id"]
  OTHER.exec_script("KILL #{id}")
  assert_raises("Cybertrain::DB::ConnectionLost") { insert("lost") }
  message = assert_raises("Cybertrain::DB::Error") { insert("reopened") }
  assert_includes message, "leave the console and start it again"
  message = assert_raises("Cybertrain::DB::Error") { DB.transaction { insert("reopened") } }
  assert_includes message, "leave the console and start it again"
  leave
  assert_equal "kept", committed
end

test "after a deadlock rolled it back nothing is written" do
  OTHER.exec_script("INSERT INTO csb_notes (id, body) VALUES (2, 'second')")
  sandbox
  DB.with { |c| c.execute("UPDATE csb_notes SET body = 'mine' WHERE id = 1") }
  # The other session waits for row 1 while holding more rows, so MySQL
  # picks the sandbox, the smaller transaction, as the victim.
  OTHER.begin!
  OTHER.execute("UPDATE csb_notes SET body = 'theirs' WHERE id = 2")
  OTHER.execute("INSERT INTO csb_notes (body) VALUES ('a'), ('b'), ('c'), ('d')")
  waiter = Thread.new do
    OTHER.execute("UPDATE csb_notes SET body = 'theirs' WHERE id = 1")
    nil
  end
  sleep 0.5
  message = outcome("sql", "UPDATE csb_notes SET body = 'mine' WHERE id = 2")
  waiter.join
  OTHER.rollback!
  assert_includes message, "Deadlock"
  assert_equal "gone", outcome("sql", "INSERT INTO csb_notes (body) VALUES ('late')")
  assert_equal "gone", outcome("script", "INSERT INTO csb_notes (body) VALUES ('late')")
  leave
  assert_equal "kept,second", committed
end

at_exit { OTHER.exec_script("DROP TABLE IF EXISTS csb_notes") }

Cybertrain::Test.run!
