require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/encryptor"
require_relative "support/schema_tables"

# The stored and bound text of a datetime is Rails' (docs/design.md D42,
# amended 2026-12-09): `YYYY-MM-DD HH:MM:SS` for a whole second, six
# fraction digits only when the fraction is not zero. SQLite compares a
# DATETIME cell as text, so a bind that spelt a whole second with
# `.000000` was never equal to the row Rails wrote for that instant and
# sorted after it. These tests bind whole-second Times against rows written
# as Rails writes them (raw SQL, the text `quoted_date` produces), through
# the generated model of the fixture app. SQLite is FFI, so the snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_app/db/schema"
require_relative "fixtures/gen_app/gen/models/comment"
require_relative "fixtures/gen_app/gen/models/post"
require_relative "fixtures/gen_app/gen/concerns/models/concerns/visible"
require_relative "fixtures/gen_app/app/models/comment"
require_relative "fixtures/gen_app/app/models/post"

Cybertrain.config.encryption_key = "8f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

TEN = Time.utc(2026, 12, 9, 10, 0, 0)
TWO = Time.utc(2026, 12, 9, 14, 0, 0)

# One row as Rails inserts it: the text is given, not cast.
def rails_row(title, text)
  sql = "INSERT INTO posts (title, created_at, updated_at) VALUES (?, ?, ?)"
  binds = Cybertrain::Cast.binds(title, text, text)
  Cybertrain::DB.with { |c| c.execute(sql, binds) }
  nil
end

# Three rows Rails wrote: 10:00:00 exactly, 10:00:00.5 and 14:00:00 exactly.
def rails_rows
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM comments; DELETE FROM posts;") }
  rails_row("whole", "2026-12-09 10:00:00")
  rails_row("half", "2026-12-09 10:00:00.500000")
  rails_row("later", "2026-12-09 14:00:00")
  nil
end

# The text SQLite holds in posts.created_at for a title.
def stored_created_at(title)
  sql = "SELECT created_at AS v FROM posts WHERE title = ?"
  binds = Cybertrain::Cast.binds(title)
  found = Cybertrain::DB.with { |c| c.execute(sql, binds) }
  found.empty? ? "(no row)" : Cybertrain::Cast.str(found[0]["v"])
end

# The Time a text names (the epoch for text that is none).
def at(text)
  time = Cybertrain::Cast.parse_time(text)
  return Time.utc(1970, 1, 1) if time.nil?

  time
end

def half_past_ten = at("2026-12-09 10:00:00.500000")

test "sql_datetime writes a whole second without a fraction and any other instant with six digits" do
  assert_equal "2026-12-09 10:00:00", Cybertrain::Cast.sql_datetime(TEN)
  assert_equal "2026-12-09 10:00:00.500000", Cybertrain::Cast.sql_datetime(half_past_ten)
  assert_equal "2026-12-09 10:00:00.000001",
               Cybertrain::Cast.sql_datetime(at("2026-12-09 10:00:00.000001"))
  assert_equal "2026-12-09 10:00:00.999999",
               Cybertrain::Cast.sql_datetime(at("2026-12-09 10:00:00.999999"))
  # An offset is applied: the text is UTC.
  assert_equal "2026-12-09 01:00:00", Cybertrain::Cast.sql_datetime(at("2026-12-09T10:00:00+09:00"))
  assert_equal "2026-12-09 10:00:00", Cybertrain::Cast.str(Cybertrain::Cast.to_sql(TEN))
  # Both widths read back as the instant they name.
  assert_equal TEN, at("2026-12-09 10:00:00")
  assert_equal TEN, at("2026-12-09 10:00:00.000000")
end

test "the two widths sort as text in time order" do
  texts = ["2026-12-09 09:59:59.999999", "2026-12-09 10:00:00", "2026-12-09 10:00:00.000001",
           "2026-12-09 10:00:00.500000", "2026-12-09 10:00:00.999999", "2026-12-09 10:00:01",
           "2026-12-09 10:00:01.000001", "2026-12-09 10:00:10", "2026-12-09 10:01:00", "2026-12-10 00:00:00"]
  i = 0
  while i < texts.size
    time = at(texts[i])
    assert_equal texts[i], Cybertrain::Cast.sql_datetime(time)
    if i > 0
      assert time > at(texts[i - 1])
      assert texts[i] > texts[i - 1]
    end
    i += 1
  end
end

test "a whole-second lower bound includes the row Rails wrote for that instant (>=, BETWEEN)" do
  rails_rows
  assert_equal ["whole", "half", "later"], Post.where_between(:created_at, TEN, TWO).order("id").pluck_str(:title)
  assert_equal 3, Post.where_between(:created_at, TEN, TWO).count
  assert_equal ["whole", "half", "later"], Post.where_between(:created_at, TEN, nil).order("id").pluck_str(:title)
  assert_equal ["whole", "half", "later"], Post.where("created_at >= ?", TEN).order("id").pluck_str(:title)
  assert_equal ["whole", "half", "later"],
               Post.where("created_at BETWEEN ? AND ?", TEN, TWO).order("id").pluck_str(:title)
  assert_equal ["half", "later"], Post.where("created_at > ?", TEN).order("id").pluck_str(:title)
  # A bound with a fraction keeps its six digits.
  assert_equal ["half", "later"], Post.where_between(:created_at, half_past_ten, nil).order("id").pluck_str(:title)
end

test "a whole-second upper bound: <= includes the row Rails wrote for that instant, < (exclude_end) does not" do
  rails_rows
  nine = Time.utc(2026, 12, 9, 9, 0, 0)
  assert_equal ["whole"], Post.where_between(:created_at, nine, TEN).order("id").pluck_str(:title)
  assert_equal 0, Post.where_between(:created_at, nine, TEN, exclude_end: true).count
  assert_equal 0, Post.where_between(:created_at, nil, TEN, exclude_end: true).count
  assert_equal ["whole", "half"], Post.where_between(:created_at, TEN, TWO, exclude_end: true).order("id").pluck_str(:title)
  assert_equal 0, Post.where("created_at < ?", TEN).count
  assert_equal ["whole"], Post.where("created_at <= ?", TEN).order("id").pluck_str(:title)
  assert_equal ["whole"], Post.where_between(:created_at, nil, half_past_ten, exclude_end: true).pluck_str(:title)
end

test "a whole-second Time equals the row Rails wrote for that instant (where, find_by, IN)" do
  rails_rows
  assert_equal ["whole"], Post.where(created_at: TEN).pluck_str(:title)
  found = Post.find_by(created_at: TEN)
  refute found.nil?
  assert_equal "whole", found.title
  assert_equal TEN, found.created_at
  assert_equal ["whole", "later"], Post.where(created_at: [TEN, TWO]).order("id").pluck_str(:title)
  assert_equal ["whole"], Post.where("created_at = ?", TEN).pluck_str(:title)
  assert_equal ["half"], Post.where(created_at: half_past_ten).pluck_str(:title)
  assert_equal "half", Post.find_by!(created_at: half_past_ten).title
  assert Post.find_by(created_at: Time.utc(2026, 12, 9, 10, 0, 1)).nil?
end

test "where.not with a whole-second Time leaves out the row Rails wrote for that instant" do
  rails_rows
  assert_equal ["half", "later"], Post.where.not(created_at: TEN).order("id").pluck_str(:title)
  assert_equal ["half"], Post.where.not(created_at: [TEN, TWO]).pluck_str(:title)
  assert_equal ["half", "later"], Post.where("created_at != ?", TEN).order("id").pluck_str(:title)
  assert_equal ["whole", "later"], Post.where.not(created_at: half_past_ten).order("id").pluck_str(:title)
end

test "what CyberTrain writes for a whole second is the text Rails writes" do
  rails_rows
  travel_to(TEN) do
    Post.create!(title: "saved")
  end
  assert_equal "2026-12-09 10:00:00", stored_created_at("saved")
  Post.insert_all([{ title: "inserted", created_at: TEN, updated_at: TEN }])
  assert_equal "2026-12-09 10:00:00", stored_created_at("inserted")
  Post.insert_all([{ title: "from text", created_at: "2026-12-09T10:00:00Z", updated_at: TEN }])
  assert_equal "2026-12-09 10:00:00", stored_created_at("from text")
  assert_equal 1, Post.where(title: "later").update_all(created_at: TEN)
  assert_equal "2026-12-09 10:00:00", stored_created_at("later")
  post = Post.find_by!(title: "half")
  post.created_at = TWO
  assert post.save
  assert_equal "2026-12-09 14:00:00", stored_created_at("half")
  # A fraction is kept, with six digits.
  assert_equal 1, Post.where(title: "half").update_all(created_at: half_past_ten)
  assert_equal "2026-12-09 10:00:00.500000", stored_created_at("half")
  # So the text Rails binds for the instant finds every one of them.
  rows = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM posts WHERE created_at = '2026-12-09 10:00:00'") }
  assert_equal 5, Cybertrain::Cast.int(rows[0]["n"])
  assert_equal 5, Post.where(created_at: TEN).count
end

test "rows of both writers sort together by time" do
  rails_rows
  travel_to(Time.utc(2026, 12, 9, 10, 0, 1)) do
    Post.create!(title: "a second after")
  end
  travel_to(Time.utc(2026, 12, 9, 9, 59, 59)) do
    Post.create!(title: "a second before")
  end
  Post.insert_all([{ title: "a microsecond after", created_at: "2026-12-09 10:00:00.000001", updated_at: TEN }])
  assert_equal ["a second before", "whole", "a microsecond after", "half", "a second after", "later"],
               Post.order(created_at: :asc).pluck_str(:title)
end

Cybertrain::Test.run!
