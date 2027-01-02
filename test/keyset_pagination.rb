require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/params"
require "cybertrain/http/query"
require "cybertrain/http/client_error"
require "cybertrain/pagination"
require "cybertrain/trace_sink"

# Relation#keyset_page, KeysetPage and CursorInvalid (docs/design.md D196).
# SQLite is FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
require_relative "support/keyset_rows"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  c.exec_script("CREATE TABLE keyset_rows (id INTEGER PRIMARY KEY AUTOINCREMENT, views INTEGER, score DOUBLE, " \
                "price DECIMAL(10,2), live BOOLEAN, at DATETIME, day DATE, title VARCHAR, meta JSON, thumb BLOB, " \
                "secret TEXT);" \
                "CREATE TABLE keyset_notes (id INTEGER PRIMARY KEY, keyset_row_id INTEGER, id2 INTEGER);" \
                "CREATE INDEX index_rows_on_at ON keyset_rows (at);" \
                "CREATE INDEX index_rows_on_views_and_at ON keyset_rows (views, at)")
end

test "the id alone: the cursor is the id" do
  seed_keyset_rows
  rel = KeysetRow.all
  page = rel.keyset_page(per: 3)
  assert_equal [1, 2, 3], keyset_ids(rel)
  assert page.first?
  assert page.next?
  assert_equal 3, page.per
  assert_equal "3", page.next_cursor
  assert_equal "SELECT * FROM `keyset_rows` WHERE `id` IN (?, ?, ?) ORDER BY `id` ASC LIMIT 3", rel.bound_sql__sql

  rel = KeysetRow.all.limit(1).offset(9)
  page = rel.keyset_page(after: 38, per: 3)
  assert_equal [39, 40], keyset_ids(rel)
  assert !page.first?
  assert !page.next?
  assert_equal "", page.next_cursor

  rel = KeysetRow.all.order("id DESC, views")
  page = rel.keyset_page(after: "4", per: 2)
  assert_equal [3, 2], keyset_ids(rel)
  assert_equal "2", page.next_cursor
  assert_keyset_walk("id", "id")
  assert_keyset_walk("id DESC", "id DESC")
end

test "after nil or empty is the first page; an exactly full last page has no next" do
  rel = KeysetRow.all
  assert rel.keyset_page(after: nil, per: 2).first?
  assert_equal [1, 2], keyset_ids(rel)
  params = Cybertrain::Query.parse("q=x")
  assert KeysetRow.all.keyset_page(after: params[:after], per: 2).first?
  params = Cybertrain::Query.parse("after=5")
  rel = KeysetRow.all
  rel.keyset_page(after: params[:after], per: 2)
  assert_equal [6, 7], keyset_ids(rel)
  assert !KeysetRow.all.keyset_page(after: 38, per: 2).next?
  assert KeysetRow.all.keyset_page(after: 37, per: 2).next?
  empty = KeysetRow.all
  assert !empty.keyset_page(after: 40, per: 2).next?
  assert_equal 0, empty.to_a.size
  none = KeysetRow.all.none
  assert !none.keyset_page(per: 2).next?
  assert_equal 0, none.to_a.size
end

test "every column type, both directions, ties and NULLs: each row once, in order" do
  %w[views score price live at day title].each do |column|
    assert_keyset_walk(column, "#{column} ASC, id ASC")
    assert_keyset_walk("#{column} DESC", "#{column} DESC, id DESC")
  end
end

test "several columns, mixed directions, the id among them" do
  assert_keyset_walk("views, title DESC", "views ASC, title DESC, id DESC")
  assert_keyset_walk("live DESC, day, at DESC", "live DESC, day ASC, at DESC, id DESC")
  assert_keyset_walk("at DESC, id ASC", "at DESC, id ASC")
  assert_keyset_walk({ day: :asc, score: :desc, views: :asc }, "day ASC, score DESC, views ASC, id ASC")
  # A column named twice orders by its first mention.
  assert_keyset_walk("views, views DESC", "views ASC, id ASC")
end

test "a 64-bit Integer value comes back whole" do
  Cybertrain::DB.with do |c|
    c.execute("DELETE FROM keyset_rows")
    c.exec_script("INSERT INTO keyset_rows (id, views) VALUES (1, -9223372036854775808), (2, -9223372036854775808), " \
                  "(3, 9223372036854775806), (4, 9223372036854775807), (5, 9223372036854775807)")
  end
  assert_equal [1, 2, 3, 4, 5], keyset_walk(KeysetRow.all.order("views"), 1)
  assert_equal [5, 4, 3, 2, 1], keyset_walk(KeysetRow.all.order("views DESC"), 1)
  seed_keyset_rows
end

test "rows inserted or deleted between pages neither repeat nor hide another" do
  Cybertrain::DB.with do |c|
    c.execute("DELETE FROM keyset_rows")
    c.exec_script("INSERT INTO keyset_rows (id, views) VALUES (1, 10), (2, 20), (3, 20), (4, 30), (5, 40)")
  end
  first = KeysetRow.all.order("views DESC")
  page = first.keyset_page(per: 3)
  assert_equal [5, 4, 3], keyset_ids(first)
  # Before the cursor, in its tie, and the cursor's own row gone.
  Cybertrain::DB.with do |c|
    c.exec_script("INSERT INTO keyset_rows (id, views) VALUES (6, 50), (7, 20); DELETE FROM keyset_rows WHERE id = 3")
  end
  second = KeysetRow.all.order("views DESC")
  assert !second.keyset_page(after: page.next_cursor, per: 3).next?
  assert_equal [2, 1], keyset_ids(second)
  # A row inserted between the page's own two reads is on neither page
  # before the cursor, and pushes none out.
  rel = KeysetRow.all.order("views DESC")
  page = rel.keyset_page(per: 2)
  Cybertrain::DB.with { |c| c.exec_script("INSERT INTO keyset_rows (id, views) VALUES (8, 60)") }
  assert_equal [6, 5], keyset_ids(rel)
  rest = KeysetRow.all.order("views DESC")
  rest.keyset_page(after: page.next_cursor, per: 9)
  assert_equal [4, 7, 2, 1], keyset_ids(rest)
  seed_keyset_rows
end

test "where, or, distinct and joins keep their conditions" do
  base = KeysetRow.all.where(live: true).where("views > ? OR views IS NULL", 0).order("at DESC")
  expected = base.dup.order_sql("at DESC, id DESC").ids
  assert expected.size > 5
  assert_equal expected, keyset_walk(base, 2)

  either = KeysetRow.all.where(views: 1).or(KeysetRow.all.where(views: 3)).order("title")
  assert_equal either.dup.order_sql("title, id").ids, keyset_walk(either, 4)

  # The joined table has an id too: each column is the relation's own.
  Cybertrain::DB.with do |c|
    c.exec_script("INSERT INTO keyset_notes (id, keyset_row_id) SELECT id, id FROM keyset_rows WHERE id <= 9;" \
                  "INSERT INTO keyset_notes (id, keyset_row_id) SELECT id + 100, id FROM keyset_rows WHERE id <= 4")
  end
  joined = KeysetRow.all.joins("INNER JOIN keyset_notes ON keyset_notes.keyset_row_id = keyset_rows.id").order("views DESC")
  assert_equal [4, 7, 3, 6, 2, 9, 5, 8, 1], keyset_walk(joined.dup.distinct, 2)
  rel = joined.dup.distinct
  rel.keyset_page(per: 2)
  assert_equal "SELECT DISTINCT `keyset_rows`.* FROM `keyset_rows` INNER JOIN keyset_notes ON " \
               "keyset_notes.keyset_row_id = keyset_rows.id WHERE `keyset_rows`.`id` IN (?, ?) " \
               "ORDER BY `keyset_rows`.`views` DESC, `keyset_rows`.`id` DESC LIMIT 2", rel.bound_sql__sql
end

# How SQLite runs each statement of the page after row `skip` of `order`.
def keyset_plans(order, skip)
  keyset_statements(order, skip).map do |sql|
    binds = Array.new(sql.count("?")) { 1 }
    rows = Cybertrain::DB.with { |c| c.execute("EXPLAIN QUERY PLAN #{sql}", binds) }
    rows.map { |r| r["detail"].to_s }.join("; ")
  end
end

test "a page seeks by the index on its order; the last one asks for the NULLs too" do
  assert_equal ["SEARCH keyset_rows USING INTEGER PRIMARY KEY (rowid>?)"], keyset_plans("id", 9)
  by_at = "SEARCH keyset_rows USING COVERING INDEX index_rows_on_at"
  assert_equal ["#{by_at} (at<?)"], keyset_plans("at DESC", 9)
  assert_equal ["#{by_at} (at>?)"], keyset_plans("at", 9)
  # After a NULL: the rest of the NULLs, then the values.
  assert_equal ["#{by_at} (at=? AND rowid>?)", "#{by_at} (at>?)"], keyset_plans("at", 2)
  # The cursor at the last value, four NULLs to come.
  assert_equal ["#{by_at} (at<?)", "#{by_at} (at=?)"], keyset_plans("at DESC", 35)
  assert_equal ["SEARCH keyset_rows USING COVERING INDEX index_rows_on_views_and_at (views<?)"],
               keyset_plans("views DESC, at DESC", 9)
end

def keyset_fault(rel, after)
  assert_raises("CursorInvalid") { rel.keyset_page(after: after, per: 2) }
end

test "a cursor that is not one of the order's is a client fault" do
  bad = "after: not a cursor"
  assert_equal bad, keyset_fault(KeysetRow.all, "abc")
  assert_equal bad, keyset_fault(KeysetRow.all, "1 OR 1=1")
  assert_equal bad, keyset_fault(KeysetRow.all, "-")
  assert_equal bad, keyset_fault(KeysetRow.all, "9223372036854775808")
  assert_equal bad, keyset_fault(KeysetRow.all, "99999999999999999999999")
  assert_equal bad, keyset_fault(KeysetRow.all.order("views"), "3")
  assert_equal bad, keyset_fault(KeysetRow.all.order("views"), "%%%%")
  assert_equal bad, keyset_fault(KeysetRow.all.order("views"), "é")
  assert_equal bad, keyset_fault(KeysetRow.all.order("views"), "____________")

  by_views = KeysetRow.all.order("views").keyset_page(per: 2).next_cursor
  other = "after: the cursor is not one of this list's order"
  assert_equal other, keyset_fault(KeysetRow.all.order("views DESC"), by_views)
  assert_equal other, keyset_fault(KeysetRow.all.order("title"), by_views)
  assert_equal bad, keyset_fault(KeysetRow.all, by_views)
  # Cut short, or with something after it.
  assert_equal bad, keyset_fault(KeysetRow.all.order("views"), by_views[0, by_views.size - 4].to_s)
  assert_equal bad, keyset_fault(KeysetRow.all.order("views"), "#{by_views}AAAA")

  order = "keyset_rows #{KeysetRow.all.order("views").bound_sql__sql.split("BY ")[1]} ASC, `id` ASC"
  mark = Cybertrain::KeysetCursor.mark(order.gsub("`views`", "\x01`views`").gsub("`id`", "\x01`id`"))
  forged = ["i1:1", "i1:1i1:2i1:3", "i1:1s1:2", "i1:1n0:", "x1:1i1:2", "i9:1i1:2", "i:1i1:2", "f3:abci1:2",
            "i20:99999999999999999999i1:2", "s1:éi1:2"]
  forged.each do |fields|
    assert_equal bad, keyset_fault(KeysetRow.all.order("views"), Base64.urlsafe_encode64(mark + fields, padding: false))
  end
  # Well formed, whatever it says: only ever a bound value.
  text = "'; DROP TABLE keyset_rows; --"
  rel = KeysetRow.all.order("views")
  rel.keyset_page(after: Base64.urlsafe_encode64("#{mark}s#{text.bytesize}:#{text}i1:2", padding: false), per: 2)
  assert_equal 0, rel.to_a.size
  assert_equal 40, KeysetRow.all.count

  e = nil
  begin
    KeysetRow.all.keyset_page(after: "x")
  rescue Cybertrain::CursorInvalid => found
    assert_equal 400, Cybertrain::ClientError.status_for(found)
    e = found.message
  end
  assert_equal bad, e
end

test "what a programmer gets wrong is an ArgumentError" do
  own = "keyset_page: the order must be the table's own columns (order(\"created_at DESC\")), not SQL"
  assert_equal own, assert_raises("ArgumentError") { KeysetRow.all.order_sql("lower(title)").keyset_page }
  assert_equal own, assert_raises("ArgumentError") { KeysetRow.all.order_sql("title DESC").keyset_page }
  assert_equal "keyset_page: order by on a json column (meta) is not supported",
               assert_raises("ArgumentError") { KeysetRow.all.order("meta").keyset_page }
  assert_equal "keyset_page: order by on a binary column (thumb) is not supported",
               assert_raises("ArgumentError") { KeysetRow.all.order("views, thumb").keyset_page }
  assert_equal "keyset_page: order by on an encrypted column (secret) is not supported",
               assert_raises("ArgumentError") { KeysetRow.all.order("secret").keyset_page }
  assert_equal "keyset_page: per must be from 1 to 1000 (got 0)",
               assert_raises("ArgumentError") { KeysetRow.all.keyset_page(per: 0) }
  assert_equal "keyset_page: per must be from 1 to 1000 (got 1001)",
               assert_raises("ArgumentError") { KeysetRow.all.keyset_page(per: 1001) }
  rel = KeysetRow.all
  rel.keyset_page(per: 2)
  again = "keyset_page: the relation is one page already; call it on a new relation, or on a dup taken before"
  assert_equal again, assert_raises("ArgumentError") { rel.keyset_page(after: 2, per: 2) }
  assert_equal again, assert_raises("ArgumentError") { rel.dup.keyset_page(after: 2, per: 2) }
  assert_equal "having applies to the calculations of group(...) and to the grouped readers (count_by, sum_int_by, average_by, ...)",
               assert_raises("ArgumentError") { KeysetRow.all.having_sql("COUNT(*) > 1").keyset_page }
end

Cybertrain::Test.run!
