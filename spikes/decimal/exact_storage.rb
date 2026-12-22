# Issue #449 spike, part 2: where SQLite keeps an exact decimal
# (docs/design.md D187). Four declared types take the same digits; then the
# integer count of the last place: its order, its SUM, what the CHECK of an
# exact_decimal column refuses. A record, not a test.
#
# Run (2026-12-22, Spinel 2026.12.21.20494, SQLite 3.45.1, from spikes/decimal/):
#   spinel $(spin flags) exact_storage.rb -o /tmp/exact_storage && /tmp/exact_storage
# It links SQLite through FFI, so it runs compiled only.
# Output, compiled:
#   SQLite v=3.45.1
#   == 1. the text of a decimal bound to each declared type
#   9999999999.12345678: d_type=real d=9999999999.123457 t_type=text t=9999999999.12345678
#   9999999999.12345679: d_type=real d=9999999999.123457 t_type=text t=9999999999.12345679
#   0.1: d_type=real d=0.1 t_type=text t=0.1
#   5: d_type=integer d=5 t_type=text t=5
#   == 2. TEXT compares as text
#   t=-3 | t=10.25 | t=9.5
#   MAX m=9.5 s=16.75; t > 9: n=1
#   == 3. an integer count of 10**-8
#   declared: type=EXACT_DECIMAL_INT(18,8)
#   ty=integer i=-300000000 | ty=integer i=999999999912345678 | ty=integer i=999999999912345679
#   equal to the second only: n=1
#   SUM ty=integer s=1999999999524691357
#   AVG ty=real s=6.666666665082305e+17
#   a REAL: CHECK constraint failed: i IS NULL OR (typeof(i) = 'integer' AND i BETWEEN -99999999999999
#   a whole REAL: accepted
#   19 digits: CHECK constraint failed: i IS NULL OR (typeof(i) = 'integer' AND i BETWEEN -99999999999999
#   text: CHECK constraint failed: i IS NULL OR (typeof(i) = 'integer' AND i BETWEEN -99999999999999
#   + past the range: CHECK constraint failed: i IS NULL OR (typeof(i) = 'integer' AND i BETWEEN -99999999999999
#   SUM past 64 bits: integer overflow (sql: SELECT SUM(i) AS s FROM a)
#   ADD COLUMN with the CHECK: accepted
#   RENAME: accepted
#   then: CHECK constraint failed: q IS NULL OR (typeof(q) = 'integer' AND q BETWEEN -9999 AND 9999); q q=150
require "bigdecimal"
require "cybertrain/db"

def show(conn, sql, binds = [])
  conn.execute(sql, binds).map { |r| r.map { |k, v| "#{k}=#{v}" }.join(" ") }.join(" | ")
end

def attempt(conn, sql, binds = [])
  conn.execute(sql, binds)
  "accepted"
rescue Cybertrain::DB::Error => e
  e.message[0, 90].to_s
end

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  puts "SQLite #{show(c, "SELECT sqlite_version() AS v")}"
  puts "== 1. the text of a decimal bound to each declared type"
  c.exec_script("CREATE TABLE a (d DECIMAL(18,8), t TEXT, b BLOB, i EXACT_DECIMAL_INT(18,8));")
  ["9999999999.12345678", "9999999999.12345679", "0.1", "5"].each do |text|
    c.execute("DELETE FROM a")
    c.execute("INSERT INTO a (d, t) VALUES (?, ?)", [text, text])
    puts "#{text}: " + show(c, "SELECT typeof(d) AS d_type, d, typeof(t) AS t_type, t FROM a")
  end
  puts "== 2. TEXT compares as text"
  c.execute("DELETE FROM a")
  ["9.5", "10.25", "-3"].each { |text| c.execute("INSERT INTO a (t) VALUES (?)", [text]) }
  puts show(c, "SELECT t FROM a ORDER BY t")
  puts "MAX #{show(c, "SELECT MAX(t) AS m, SUM(t) AS s FROM a")}; t > 9: #{show(c, "SELECT COUNT(*) AS n FROM a WHERE t > ?", ["9"])}"
  puts "== 3. an integer count of 10**-8"
  c.exec_script("DROP TABLE a; CREATE TABLE a (i EXACT_DECIMAL_INT(18,8) " \
                "CHECK (i IS NULL OR (typeof(i) = 'integer' AND i BETWEEN -999999999999999999 AND 999999999999999999)));")
  puts "declared: #{show(c, "SELECT type FROM pragma_table_info('a')")}"
  [999_999_999_912_345_678, 999_999_999_912_345_679, -300_000_000].each { |n| c.execute("INSERT INTO a VALUES (?)", [n]) }
  puts show(c, "SELECT typeof(i) AS ty, i FROM a ORDER BY i")
  puts "equal to the second only: #{show(c, "SELECT COUNT(*) AS n FROM a WHERE i = ?", [999_999_999_912_345_679])}"
  puts "SUM #{show(c, "SELECT typeof(SUM(i)) AS ty, SUM(i) AS s FROM a")}"
  puts "AVG #{show(c, "SELECT typeof(AVG(i)) AS ty, AVG(i) AS s FROM a")}"
  puts "a REAL: #{attempt(c, "INSERT INTO a VALUES (19.99)")}"
  puts "a whole REAL: #{attempt(c, "INSERT INTO a VALUES (19.0)")}"
  puts "19 digits: #{attempt(c, "INSERT INTO a VALUES (1000000000000000000)")}"
  puts "text: #{attempt(c, "INSERT INTO a VALUES ('abc')")}"
  puts "+ past the range: #{attempt(c, "UPDATE a SET i = i + ?", [999_999_999_999_999_999])}"
  c.execute("DELETE FROM a")
  12.times { c.execute("INSERT INTO a VALUES (999999999999999999)") }
  puts "SUM past 64 bits: #{attempt(c, "SELECT SUM(i) AS s FROM a")}"
  c.exec_script("CREATE TABLE b (id INTEGER PRIMARY KEY); INSERT INTO b DEFAULT VALUES;")
  puts "ADD COLUMN with the CHECK: " + attempt(c, "ALTER TABLE b ADD COLUMN p EXACT_DECIMAL_INT(4,2) NOT NULL DEFAULT 150 " \
                                                  "CHECK (p IS NULL OR (typeof(p) = 'integer' AND p BETWEEN -9999 AND 9999))")
  puts "RENAME: " + attempt(c, "ALTER TABLE b RENAME COLUMN p TO q")
  puts "then: " + attempt(c, "UPDATE b SET q = 10000") + "; q #{show(c, "SELECT q FROM b")}"
end
