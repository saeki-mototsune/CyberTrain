require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/db/normalizer"

# This program links SQLite through FFI, so it cannot run under CRuby: its
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

def normalize_db
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE posts (id INTEGER PRIMARY KEY, created_at DATETIME, note TEXT)")
  cells = ["2026-10-05T09:00:00Z", "2026-10-05 09:00:00.12", "2026-10-05T09:00:00+09:00",
           "2026-10-05 09:00:00.123456", "garbage"]
  cells.each do |cell|
    conn.execute("INSERT INTO posts (created_at, note) VALUES (?, ?)", [cell, "2026-10-05T09:00:00Z"])
  end
  conn.execute("INSERT INTO posts (created_at, note) VALUES (NULL, 'none')")
  conn
end

def created_ats(conn)
  out = Array.new(0) { "" }
  conn.execute("SELECT created_at FROM posts WHERE created_at IS NOT NULL ORDER BY id").each do |r|
    out << r["created_at"].to_s
  end
  out
end

test "normalize rewrites every non-canonical datetime once, leaves canonical rows, and is idempotent" do
  conn = normalize_db
  first = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, first.size
  assert_equal "posts", first[0][0].to_s
  assert_equal "created_at", first[0][1].to_s
  assert_equal 3, first[0][2].to_i
  assert_equal 1, first[0][3].to_i
  assert_equal 0, first[0][4].to_i
  assert_equal ["2026-10-05 09:00:00", "2026-10-05 09:00:00.120000",
                "2026-10-05 00:00:00", "2026-10-05 09:00:00.123456", "garbage"], created_ats(conn)
  notes = conn.execute("SELECT note FROM posts WHERE id = 1")
  assert_equal "2026-10-05T09:00:00Z", notes[0]["note"].to_s
  second = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, second.size
  assert_equal 0, second[0][2].to_i
  assert_equal 1, second[0][3].to_i
  conn.close
end

test "normalized values sort with Rails-format values by time" do
  conn = normalize_db
  Cybertrain::DB::Normalizer.run(conn)
  rows = conn.execute("SELECT created_at FROM posts WHERE created_at LIKE '2026-10-05 09:00:00%' ORDER BY created_at")
  assert_equal 3, rows.size
  assert_equal "2026-10-05 09:00:00", rows[0]["created_at"].to_s
  assert_equal "2026-10-05 09:00:00.120000", rows[1]["created_at"].to_s
  assert_equal "2026-10-05 09:00:00.123456", rows[2]["created_at"].to_s
  conn.close
end

test "a table without an id column is normalized by rowid" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE tags (name TEXT, seen_at DATETIME)")
  conn.execute("INSERT INTO tags VALUES ('a', '2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal "tags", report[0][0].to_s
  assert_equal 1, report[0][2].to_i
  assert_equal "2026-10-05 09:00:00", conn.execute("SELECT seen_at FROM tags")[0]["seen_at"].to_s
  conn.close
end

test "a duplicated id does not make one row overwrite another" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE dup (id INTEGER, at DATETIME)")
  conn.execute("INSERT INTO dup VALUES (1, '2026-10-05T09:00:00Z')")
  conn.execute("INSERT INTO dup VALUES (1, '2026-10-06T10:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 2, report[0][2].to_i
  rows = conn.execute("SELECT at FROM dup ORDER BY rowid")
  assert_equal "2026-10-05 09:00:00", rows[0]["at"].to_s
  assert_equal "2026-10-06 10:00:00", rows[1]["at"].to_s
  conn.close
end

test "WITHOUT ROWID tables and tables declaring _rowid_ are reported and left untouched" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE nr (k TEXT PRIMARY KEY, at DATETIME) WITHOUT ROWID ;")
  conn.exec_script("CREATE TABLE sh (_rowid_ INTEGER, at DATETIME)")
  conn.execute("INSERT INTO nr VALUES ('a', '2026-10-05T09:00:00Z')")
  conn.execute("INSERT INTO sh VALUES (1, '2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 2, report.size
  assert_equal "nr", report[0][0].to_s
  assert_equal(-1, report[0][2].to_i)
  assert_equal Cybertrain::DB::Normalizer::WITHOUT_ROWID, report[0][3].to_i
  assert_equal 1, report[0][4].to_i
  assert_equal "sh", report[1][0].to_s
  assert_equal(-1, report[1][2].to_i)
  assert_equal Cybertrain::DB::Normalizer::DECLARES_ROWID, report[1][3].to_i
  assert_equal 1, report[1][4].to_i
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM nr")[0]["at"].to_s
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM sh")[0]["at"].to_s
  conn.close
end

test "a cell that only looks canonical to LIKE is rewritten and a canonical one is left alone" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE ev (id INTEGER PRIMARY KEY, at DATETIME)")
  conn.execute("INSERT INTO ev (at) VALUES ('2026-10-05 09:00:00.12345Z')")
  conn.execute("INSERT INTO ev (at) VALUES ('2026-10-05 09:00:00.123456')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report[0][2].to_i
  assert_equal 0, report[0][3].to_i
  rows = conn.execute("SELECT at FROM ev ORDER BY id")
  assert_equal "2026-10-05 09:00:00.123450", rows[0]["at"].to_s
  assert_equal "2026-10-05 09:00:00.123456", rows[1]["at"].to_s
  conn.close
end

test "reserved-word and odd table and column names are quoted" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE \"order\" (id INTEGER PRIMARY KEY, \"when\" DATETIME, \"a-b\" DATETIME)")
  conn.execute("INSERT INTO \"order\" (\"when\", \"a-b\") VALUES ('2026-10-05T09:00:00Z', NULL)")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 2, report.size
  assert_equal "2026-10-05 09:00:00", conn.execute("SELECT \"when\" FROM \"order\"")[0]["when"].to_s
  conn.close
end

test "a datetime(6) column is normalized like DATETIME" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE events (id INTEGER PRIMARY KEY, at datetime(6), label varchar)")
  conn.execute("INSERT INTO events (at, label) VALUES ('2026-10-05T09:00:00Z', '2026-10-05T09:00:00Z')")
  conn.execute("INSERT INTO events (at, label) VALUES ('2026-10-05 09:00:00.12', 'x')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal "at", report[0][1].to_s
  assert_equal 2, report[0][2].to_i
  rows = conn.execute("SELECT at, label FROM events ORDER BY id")
  assert_equal "2026-10-05 09:00:00", rows[0]["at"].to_s
  assert_equal "2026-10-05 09:00:00.120000", rows[1]["at"].to_s
  assert_equal "2026-10-05T09:00:00Z", rows[0]["label"].to_s
  conn.close
end

test "a column declared _ROWID_ in upper case is seen as declaring _rowid_" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE up (\"_ROWID_\" TEXT, at DATETIME)")
  conn.execute("INSERT INTO up VALUES ('x', '2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal(-1, report[0][2].to_i)
  assert_equal Cybertrain::DB::Normalizer::DECLARES_ROWID, report[0][3].to_i
  assert_equal 1, report[0][4].to_i
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM up")[0]["at"].to_s
  conn.close
end

test "a generated column named _rowid_ is seen as declaring _rowid_" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE gen (v TEXT, \"_rowid_\" TEXT GENERATED ALWAYS AS (v) VIRTUAL, at DATETIME)")
  conn.execute("INSERT INTO gen (v, at) VALUES ('x', '2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal "at", report[0][1].to_s
  assert_equal(-1, report[0][2].to_i)
  assert_equal Cybertrain::DB::Normalizer::DECLARES_ROWID, report[0][3].to_i
  assert_equal 1, report[0][4].to_i
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM gen")[0]["at"].to_s
  conn.close
end

test "WITHOUT ROWID is seen with extra whitespace between the words" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE w1 (k TEXT PRIMARY KEY, at DATETIME) WITHOUT  ROWID")
  conn.exec_script("CREATE TABLE w2 (k TEXT PRIMARY KEY, at DATETIME) without\n\tRowId ;")
  conn.execute("INSERT INTO w1 VALUES ('a', '2026-10-05T09:00:00Z')")
  conn.execute("INSERT INTO w2 VALUES ('a', '2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 2, report.size
  assert_equal "w1", report[0][0].to_s
  assert_equal "w2", report[1][0].to_s
  report.each do |entry|
    assert_equal(-1, entry[2].to_i)
    assert_equal Cybertrain::DB::Normalizer::WITHOUT_ROWID, entry[3].to_i
    assert_equal 1, entry[4].to_i
  end
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM w1")[0]["at"].to_s
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM w2")[0]["at"].to_s
  conn.close
end

test "WITHOUT ROWID is seen through SQL comments" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE c1 (k TEXT PRIMARY KEY, at DATETIME) WITHOUT /* comment */ ROWID")
  conn.exec_script("CREATE TABLE c2 (k TEXT PRIMARY KEY, at DATETIME) WITHOUT ROWID /* ) */")
  conn.execute("INSERT INTO c1 VALUES ('a', '2026-10-05T09:00:00Z')")
  conn.execute("INSERT INTO c2 VALUES ('a', '2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 2, report.size
  assert_equal "c1", report[0][0].to_s
  assert_equal "c2", report[1][0].to_s
  report.each do |entry|
    assert_equal(-1, entry[2].to_i)
    assert_equal Cybertrain::DB::Normalizer::WITHOUT_ROWID, entry[3].to_i
    assert_equal 1, entry[4].to_i
  end
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM c1")[0]["at"].to_s
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT at FROM c2")[0]["at"].to_s
  conn.close
end

# A STRICT table cannot declare DATETIME (SQLite refuses the type), so it
# never reaches the report: the option orders are asked of the predicate,
# on real tables.
test "WITHOUT ROWID is seen in a table-option list in either order" do
  n = Cybertrain::DB::Normalizer
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE s (k INTEGER PRIMARY KEY, at TEXT) STRICT, WITHOUT ROWID")
  conn.exec_script("CREATE TABLE r (k INTEGER PRIMARY KEY, at TEXT) WITHOUT ROWID, STRICT")
  conn.exec_script("CREATE TABLE p (k INTEGER PRIMARY KEY, at TEXT) STRICT")
  conn.exec_script("CREATE TABLE \"odd \"\"name\" (k TEXT PRIMARY KEY) WITHOUT ROWID")
  assert_equal true, n.without_rowid?(conn, "s")
  assert_equal true, n.without_rowid?(conn, "r")
  assert_equal false, n.without_rowid?(conn, "p")
  assert_equal true, n.without_rowid?(conn, "odd \"name")
  conn.close
end

test "a rowid table whose last column default says without rowid is normalized" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE dn (at DATETIME, note TEXT DEFAULT 'without rowid')")
  conn.execute("INSERT INTO dn (at) VALUES ('2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal 1, report[0][2].to_i
  assert_equal 0, report[0][3].to_i
  assert_equal "2026-10-05 09:00:00", conn.execute("SELECT at FROM dn")[0]["at"].to_s
  conn.close
end

test "a generated DATETIME column is neither reported nor written" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE gd (raw TEXT, at DATETIME, g DATETIME GENERATED ALWAYS AS (raw) VIRTUAL)")
  conn.execute("INSERT INTO gd (raw, at) VALUES ('2026-10-05T09:00:00Z', '2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal "at", report[0][1].to_s
  assert_equal 1, report[0][2].to_i
  assert_equal "2026-10-05T09:00:00Z", conn.execute("SELECT g FROM gd")[0]["g"].to_s
  conn.close
end

test "a skipped table counts the cells that still need normalization" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE pn (k TEXT PRIMARY KEY, at DATETIME) WITHOUT ROWID")
  conn.execute("INSERT INTO pn VALUES ('a', '2026-10-05T09:00:00Z')")
  conn.execute("INSERT INTO pn VALUES ('b', '2026-10-05 09:00:00')")
  conn.execute("INSERT INTO pn VALUES ('c', NULL)")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal(-1, report[0][2].to_i)
  assert_equal 1, report[0][4].to_i
  conn.execute("UPDATE pn SET at = '2026-10-05 09:00:00' WHERE k = 'a'")
  assert_equal 0, Cybertrain::DB::Normalizer.run(conn)[0][4].to_i
  conn.close
end

test "a user table whose name starts with sqlite followed by another character is normalized" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE sqliteData (id INTEGER PRIMARY KEY, at DATETIME)")
  conn.execute("INSERT INTO sqliteData (at) VALUES ('2026-10-05T09:00:00Z')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal "sqliteData", report[0][0].to_s
  assert_equal 1, report[0][2].to_i
  assert_equal "2026-10-05 09:00:00", conn.execute("SELECT at FROM sqliteData")[0]["at"].to_s
  conn.close
end

test "db normalize needs SQLite 3.37.0 or newer for PRAGMA table_list" do
  n = Cybertrain::DB::Normalizer
  assert_equal false, n.sqlite_supported?("3.36.0")
  assert_equal false, n.sqlite_supported?("3.36.9")
  assert_equal false, n.sqlite_supported?("2.99.99")
  assert_equal true, n.sqlite_supported?("3.37.0")
  assert_equal true, n.sqlite_supported?("3.45.1")
  assert_equal true, n.sqlite_supported?("3.100.0")
  assert_equal true, n.sqlite_supported?("4.0.0")
  assert_equal "db normalize needs SQLite 3.37.0 or newer (PRAGMA table_list); this build links 3.36.0",
               n.version_message("3.36.0")
  # The linked SQLite (3.45.1 here) passes the check that run makes.
  conn = Cybertrain::DB::Connection.new(":memory:")
  assert n.sqlite_supported?(conn.execute("SELECT sqlite_version() AS v")[0]["v"].to_s)
  conn.close
end

test "0.5's whole seconds lose their zero fraction; Rails' whole seconds and real fractions are left alone" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE ev (id INTEGER PRIMARY KEY, at DATETIME, label TEXT)")
  cells = ["2026-10-05 09:00:00.000000", "2026-10-05 09:00:00", "2026-10-05 09:00:00.000001",
           "2026-10-05 09:00:00.100000", "2026-10-05 09:00:10.000000", "1999-12-31 23:59:59.000000"]
  cells.each { |cell| conn.execute("INSERT INTO ev (at, label) VALUES (?, ?)", [cell, cell]) }
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 1, report.size
  assert_equal 3, report[0][2].to_i
  assert_equal 0, report[0][3].to_i
  rows = conn.execute("SELECT at, label FROM ev ORDER BY id")
  assert_equal ["2026-10-05 09:00:00", "2026-10-05 09:00:00", "2026-10-05 09:00:00.000001",
                "2026-10-05 09:00:00.100000", "2026-10-05 09:00:10", "1999-12-31 23:59:59"],
               rows.map { |r| r["at"].to_s }
  # A TEXT column is not a datetime: untouched.
  assert_equal "2026-10-05 09:00:00.000000", rows[0]["label"].to_s
  # The one-off SQL of the upgrade notes selects the same cells.
  assert_equal 0, conn.execute("SELECT COUNT(*) AS n FROM ev WHERE at LIKE '%.000000'")[0]["n"].to_i
  again = Cybertrain::DB::Normalizer.run(conn)
  assert_equal 0, again[0][2].to_i
  conn.close
end

test "a skipped table counts 0.5's whole seconds as pending" do
  conn = Cybertrain::DB::Connection.new(":memory:")
  conn.exec_script("CREATE TABLE nr (k TEXT PRIMARY KEY, at DATETIME) WITHOUT ROWID")
  conn.execute("INSERT INTO nr VALUES ('a', '2026-10-05 09:00:00.000000')")
  conn.execute("INSERT INTO nr VALUES ('b', '2026-10-05 09:00:00')")
  conn.execute("INSERT INTO nr VALUES ('c', '2026-10-05 09:00:00.250000')")
  report = Cybertrain::DB::Normalizer.run(conn)
  assert_equal(-1, report[0][2].to_i)
  assert_equal 1, report[0][4].to_i
  assert_equal "2026-10-05 09:00:00.000000", conn.execute("SELECT at FROM nr WHERE k = 'a'")[0]["at"].to_s
  conn.close
end

Cybertrain::Test.run!
