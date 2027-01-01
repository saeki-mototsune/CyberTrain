require "cybertrain/db"
require "cybertrain/test"

# The constraint failures of the SQLite connection raise subclasses of
# DB::Error, told apart by SQLite's extended result code; the message is
# SQLite's own, as before. This program links SQLite through FFI, so it
# cannot run under CRuby: its snapshot comes from the compiled binary.

DB = Cybertrain::DB

def items_db
  conn = DB::Connection.new(":memory:")
  conn.exec_script(
    "CREATE TABLE items (id INTEGER PRIMARY KEY, slug TEXT NOT NULL); " \
    "CREATE UNIQUE INDEX index_items_on_slug ON items (slug); " \
    "CREATE TABLE notes (id INTEGER PRIMARY KEY, item_id INTEGER, " \
    "FOREIGN KEY(item_id) REFERENCES items(id)); " \
    "CREATE TABLE prices (id INTEGER PRIMARY KEY, cents INTEGER CHECK (cents > 0));"
  )
  conn
end

test "the subclasses of DB::Error exist" do
  assert DB::UniqueViolation.new("x").is_a?(DB::Error)
  assert DB::ForeignKeyViolation.new("x").is_a?(DB::Error)
  assert DB::Deadlock.new("x").is_a?(DB::Error)
  assert DB::LockTimeout.new("x").is_a?(DB::Error)
  assert DB::ConnectionLost.new("x").is_a?(DB::Error)
  assert DB::NotConnected.new("x").is_a?(DB::ConnectionLost)
  refute DB::Rollback.new("x").is_a?(DB::Error)
  assert DB::Rollback.new("x").is_a?(Cybertrain::RecordError)
end

# The parents of ActiveRecord's classes, whose place these have: what a rescue
# of each takes.
test "a rescue of a parent takes what Rails' takes" do
  taken = [DB::Error.new("e"), DB::UniqueViolation.new("u"), DB::ForeignKeyViolation.new("f"),
           DB::NotNullViolation.new("n"), DB::Rollback.new("r")].map do |error|
    begin
      raise error
    rescue Cybertrain::DB::UniqueViolation
      "unique"
    rescue Cybertrain::DB::KeyViolation
      "key"
    rescue Cybertrain::DB::Error
      "database"
    rescue Cybertrain::RecordError
      "record"
    end
  end
  assert_equal %w[database unique key database record], taken
end

test "a unique index violation is a UniqueViolation with SQLite's message" do
  conn = items_db
  conn.execute("INSERT INTO items (slug) VALUES (?)", ["a"])
  caught = nil
  begin
    conn.execute("INSERT INTO items (slug) VALUES (?)", ["a"])
  rescue DB::Error => e
    caught = e
  end
  assert !caught.nil?
  assert caught.is_a?(DB::UniqueViolation)
  refute caught.is_a?(DB::ForeignKeyViolation)
  assert_equal "UNIQUE constraint failed: items.slug (sql: INSERT INTO items (slug) VALUES (?))", caught.message
  conn.close
end

test "a primary key violation is a UniqueViolation" do
  conn = items_db
  conn.execute("INSERT INTO items (id, slug) VALUES (?, ?)", [1, "a"])
  caught = nil
  begin
    conn.execute("INSERT INTO items (id, slug) VALUES (?, ?)", [1, "b"])
  rescue DB::Error => e
    caught = e
  end
  assert !caught.nil?
  assert caught.is_a?(DB::UniqueViolation)
  assert_equal "UNIQUE constraint failed: items.id (sql: INSERT INTO items (id, slug) VALUES (?, ?))", caught.message
  conn.close
end

# The class and the message of what the statement raises.
def failure_of(conn, sql, binds)
  conn.execute(sql, binds)
  "nothing"
rescue Cybertrain::DB::Error => e
  "#{e.class.name}: #{e.message}"
end

test "a rowid given twice in a table without a primary key is a UniqueViolation" do
  conn = items_db
  conn.exec_script("CREATE TABLE plain (n TEXT)")
  conn.execute("INSERT INTO plain (rowid, n) VALUES (?, ?)", [1, "a"])
  assert_includes failure_of(conn, "INSERT INTO plain (rowid, n) VALUES (?, ?)", [1, "b"]),
                  "Cybertrain::DB::UniqueViolation: UNIQUE constraint failed: plain.rowid"
  conn.close
end

test "a foreign key violation is a ForeignKeyViolation with SQLite's message" do
  conn = items_db
  conn.exec_script("PRAGMA foreign_keys = ON")
  caught = nil
  begin
    conn.execute("INSERT INTO notes (item_id) VALUES (?)", [99])
  rescue DB::Error => e
    caught = e
  end
  assert !caught.nil?
  assert caught.is_a?(DB::ForeignKeyViolation)
  refute caught.is_a?(DB::UniqueViolation)
  assert_equal "FOREIGN KEY constraint failed (sql: INSERT INTO notes (item_id) VALUES (?))", caught.message
  conn.close
end

test "a script's constraint failure is classified too" do
  conn = items_db
  caught = nil
  begin
    conn.exec_script("INSERT INTO items (slug) VALUES ('s'); INSERT INTO items (slug) VALUES ('s');")
  rescue DB::Error => e
    caught = e
  end
  assert !caught.nil?
  assert caught.is_a?(DB::UniqueViolation)
  conn.close
end

test "NOT NULL and CHECK have a class each, with SQLite's message" do
  conn = items_db
  assert_equal "Cybertrain::DB::NotNullViolation: NOT NULL constraint failed: items.slug " \
               "(sql: INSERT INTO items (slug) VALUES (?))", failure_of(conn, "INSERT INTO items (slug) VALUES (?)", [nil])
  assert_includes failure_of(conn, "INSERT INTO prices (cents) VALUES (?)", [0]),
                  "Cybertrain::DB::CheckViolation: CHECK constraint failed"
  conn.close
end

test "other failures stay plain DB::Error" do
  conn = items_db
  assert_includes failure_of(conn, "SELECT nowhere FROM items", []), "Cybertrain::DB::Error: no such column: nowhere"
  conn.close
end

test "without a connection the error is a NotConnected" do
  conn = items_db
  conn.close
  assert_equal "Cybertrain::DB::NotConnected: connection closed (sql: SELECT 1)", failure_of(conn, "SELECT 1", [])
  assert_raises(Cybertrain::DB::NotConnected) { DB::Connection.new("/nowhere/at/all.sqlite3") }
  assert_raises(Cybertrain::DB::ConnectionLost) { DB.with { |c| c.execute("SELECT 1") } }
end

Cybertrain::Test.run!
