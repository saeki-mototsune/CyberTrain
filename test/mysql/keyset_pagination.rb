require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/trace_sink"
require_relative "../support/keyset_rows"

# Relation#keyset_page (docs/design.md D196) on MySQL, against the server
# CYBERTRAIN_TEST_MYSQL_URL names (script/test-mysql runs this program): the
# walks of test/keyset_pagination.rb over MySQL's column types, whose values
# come back as MySQL compares them, and what only MySQL refuses. The title
# is under a collation that finds "a" and "A" equal: ties the id breaks.

Cybertrain::DB.connect(ENV["CYBERTRAIN_TEST_MYSQL_URL"].to_s, size: 1)
Cybertrain::DB.with do |c|
  MySQLTestTables.drop(c, ["keyset_rows"])
  c.exec_script("CREATE TABLE keyset_rows (id BIGINT AUTO_INCREMENT PRIMARY KEY, views INT, score DOUBLE, " \
                "price DECIMAL(10,2), live TINYINT(1), at DATETIME(6), day DATE, " \
                "title VARCHAR(255) COLLATE utf8mb4_0900_ai_ci, meta JSON, thumb LONGBLOB, secret TEXT, " \
                "INDEX index_rows_on_at (at)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4")
end

test "every column type, both directions, ties and NULLs: each row once, in order" do
  seed_keyset_rows
  assert_keyset_walk("id", "id")
  assert_keyset_walk("id DESC", "id DESC")
  %w[views score price live at day title].each do |column|
    assert_keyset_walk(column, "#{column} ASC, id ASC")
    assert_keyset_walk("#{column} DESC", "#{column} DESC, id DESC")
  end
end

test "several columns, mixed directions" do
  assert_keyset_walk("views, title DESC", "views ASC, title DESC, id DESC")
  assert_keyset_walk("live DESC, day, at DESC", "live DESC, day ASC, at DESC, id DESC")
  assert_keyset_walk("at DESC, id ASC", "at DESC, id ASC")
end

test "a page seeks by the index on its order" do
  # Enough rows that reading the whole index costs more than the seek.
  Cybertrain::DB.with do |c|
    c.execute("INSERT INTO keyset_rows (at) WITH RECURSIVE n (i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n " \
              "WHERE i < 900) SELECT DATE_ADD('2020-01-01', INTERVAL i HOUR) FROM n")
    c.execute("ANALYZE TABLE keyset_rows")
  end
  plans = keyset_statements("at DESC", 700).map do |sql|
    row = Cybertrain::DB.with { |c| c.execute("EXPLAIN #{sql}", ["2020-01-09 00:00:00"] * 3 + [900]) }[0]
    "#{row["type"]} #{row["key"]}"
  end
  assert_equal ["range index_rows_on_at"], plans
end

test "a forged value MySQL would refuse to compare is a client fault" do
  forge = { "at" => ["s3:abc", "s20:2026-10-05T09:00:00Z", "s26:2026-13-05 09:00:00.000000", "i1:1", "f3:1.5"],
            "day" => ["s3:abc", "s10:2026-02-30", "i1:1"], "score" => ["f8:Infinity", "s1:x"],
            "views" => ["s1:x", "f3:1.5"], "title" => ["i1:1"] }
  forge.each do |column, fields|
    mark = Cybertrain::KeysetCursor.mark("keyset_rows \x01`#{column}` ASC, \x01`id` ASC")
    fields.each do |field|
      after = Base64.urlsafe_encode64("#{mark}#{field}i1:2", padding: false)
      msg = assert_raises("CursorInvalid") { KeysetRow.all.order(column).keyset_page(after: after) }
      assert_equal "after: not a cursor", msg
    end
  end
end

Cybertrain::Test.run!
