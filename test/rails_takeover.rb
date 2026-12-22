require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/db/cli"
require "cybertrain/db/sqlite/cli"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/file_tree"

# The takeover of a database Rails created (docs/design.md D50, D94, D223),
# on a file Rails 8.1.4.1 wrote: script/rails-takeover-fixture made
# test/fixtures/rails_takeover/storage/development.sqlite3 with the
# migrations, models and seeds under rails/ there. `db schema` runs on a copy
# of it, and the rows are read through the models the generator writes from
# that schema (gen/models, checked for freshness by
# test/rails_takeover_gen.rb). SQLite is FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/rails_takeover/gen/models/comment"
require_relative "fixtures/rails_takeover/gen/models/photo"
require_relative "fixtures/rails_takeover/gen/models/post"
require_relative "fixtures/rails_takeover/gen/models/shop"
require_relative "fixtures/rails_takeover/gen/models/tag"
require_relative "fixtures/rails_takeover/app/models/comment"
require_relative "fixtures/rails_takeover/app/models/photo"
require_relative "fixtures/rails_takeover/app/models/post"
require_relative "fixtures/rails_takeover/app/models/shop"

TAKEOVER_FIXTURE = "test/fixtures/rails_takeover"
TAKEOVER_ROOT = "tmp/rails_takeover_test"
TAKEOVER_DB = "#{TAKEOVER_ROOT}/storage/development.sqlite3"
ENV.delete("CYBERTRAIN_DATABASE")
ENV.delete("DATABASE_URL")
ENV["CYBERTRAIN_ENV"] = "development"

# The file is committed and Rails left it in WAL mode, which SQLite cannot
# even read without writing beside it: every test works on the copy.
FileTree.remove(TAKEOVER_ROOT)
FileTree.make_dirs("#{TAKEOVER_ROOT}/storage")
FileTree.make_dirs("#{TAKEOVER_ROOT}/db")
File.binwrite(TAKEOVER_DB, File.binread("#{TAKEOVER_FIXTURE}/storage/development.sqlite3"))

# A cell as the database holds it: its storage class and its SQL literal.
def takeover_cell(table, column, id)
  row = Cybertrain::DB.with do |c|
    c.execute("SELECT typeof(#{column}) AS t, quote(#{column}) AS q FROM #{table} WHERE id = ?", [id])
  end
  "#{row[0]["t"]} #{row[0]["q"]}"
end

def takeover_parent(record)
  case record
  when nil then "nil"
  when Post then "Post #{record.title}"
  when Photo then "Photo #{record.url}"
  else "other"
  end
end

test "db schema writes the schema the models were generated from" do
  assert_equal 0, Cybertrain::DB::CLI.run(["schema"], TAKEOVER_ROOT)
  written = File.read("#{TAKEOVER_ROOT}/db/schema.rb")
  assert_equal File.read("#{TAKEOVER_FIXTURE}/db/schema.rb"), written
  # Rails tags the statements it sends in development, and SQLite keeps an
  # index's statement as sent: the tag is not part of the predicate.
  assert_includes written, "where: \"archived_at IS NULL\"\n"
  refute written.include?("application=")
end

test "the migrator finds nothing to apply in Rails' schema_migrations" do
  Cybertrain::Migration.reset!
  assert_equal 0, Cybertrain::DB::CLI.run(["migrate"], TAKEOVER_ROOT)
  assert_equal 0, Cybertrain::DB::CLI.run(["status"], TAKEOVER_ROOT)
  assert_equal File.read("#{TAKEOVER_FIXTURE}/db/schema.rb"), File.read("#{TAKEOVER_ROOT}/db/schema.rb")
end

Cybertrain::DB.connect(TAKEOVER_DB, size: 1)

test "text, numbers, booleans and dates Rails saved read back" do
  shop = Shop.find_by!(code: "tokyo")
  assert_equal "Café 東京 🍣", shop.name
  assert_equal "naïve", shop.nickname
  assert_equal "line one\nline 'two' \"quoted\"\n", shop.notes
  assert_equal(-1234567.12345678, shop.balance)
  assert_equal 1.01, shop.fee
  assert_equal 0.1, shop.ratio
  assert_equal 4.5, shop.rating
  assert_equal 9_007_199_254_740_993, shop.visits
  assert_equal true, shop.active
  assert_equal false, shop.verified
  assert_equal "2020-02-29", shop.opened_on.to_s
  assert_equal [0, 1, 255, 80, 78, 71], shop.badge.to_s.bytes
  assert_nil shop.archived_at
end

# Rails binds a decimal as a Float itself: 12345678901234567890.0123456789
# was already rounded when it reached the file.
test "a decimal past 15 digits was a Float before CyberTrain read it" do
  # Not the literal: how many digits quote() writes depends on SQLite's version.
  assert takeover_cell("shops", "reserve", 1).start_with?("real ")
  assert_equal 1.2345678901234567e+19, Shop.find(1).reserve
end

test "a whole decimal is an INTEGER cell and reads as a Float" do
  shop = Shop.find_by!(code: "whole")
  assert_equal "integer 250", takeover_cell("shops", "balance", shop.id)
  assert_equal 250.0, shop.balance
  assert_equal(-3.0, shop.fee)
  assert_equal 7.0, shop.ratio
  assert_equal 1.0e+19, shop.reserve
  assert_equal "250.0", shop.balance.to_s
  assert_equal "1969-07-20", shop.opened_on.to_s
  assert_equal 7, shop.visits
  assert_equal "", shop.notes
end

test "NULLs read as nil and the columns' defaults as Rails wrote them" do
  shop = Shop.find_by!(name: "Nulls")
  assert_nil shop.code
  assert_nil shop.notes
  assert_nil shop.balance
  assert_nil shop.reserve
  assert_nil shop.rating
  assert_nil shop.extra
  assert_nil shop.verified
  assert_nil shop.opened_on
  assert_nil shop.opens_at
  assert_nil shop.last_sale_at
  assert_nil shop.badge
  assert_equal "", shop.nickname
  assert_equal 0.0, shop.fee
  assert_equal 0, shop.visits
  assert_equal true, shop.active
  assert_equal 0, shop.settings.size
  # A new record starts at Rails' DEFAULT TRUE.
  assert_equal true, Shop.new.active
end

test "rows insert_all wrote as SQL literals read back" do
  bulk = Shop.find_by!(code: "bulk")
  assert_equal 0.00000001, bulk.balance
  assert_equal 99_999_999.99, bulk.fee
  assert_equal(-0.0000000001, bulk.reserve)
  assert_equal false, bulk.active
  assert_equal true, bulk.verified
  assert_equal "2026-12-31", bulk.opened_on.to_s
  assert_equal "2026-03-01 12:00:00.000001", Cybertrain::Cast.sql_datetime(bulk.last_sale_at)
  old = Shop.find_by!(code: "old")
  assert_equal(-0.1, old.balance)
  assert_equal "1969-12-31 23:59:59.500000", Cybertrain::Cast.sql_datetime(old.last_sale_at)
end

test "json Rails wrote reads as a Hash, or as its text when the root is not an object" do
  shop = Shop.find_by!(code: "tokyo")
  assert_equal "<b>dark</b> & 夜", Cybertrain::Cast.str(shop.settings["theme"])
  limits = Cybertrain::Cast.hash(shop.settings["limits"])
  assert_equal 3, Cybertrain::Cast.int(limits["max"])
  assert_equal 0.25, Cybertrain::Cast.float(limits["ratio"])
  tags = Cybertrain::Cast.array(shop.settings["tags"])
  assert_equal 3, tags.size
  assert tags[1].nil?
  assert_equal "[1,\"two\",null]", shop.extra_before_type_cast
  assert_equal 2, Cybertrain::Cast.array(Cybertrain::Cast.json_value(shop.extra_before_type_cast)).count { |v| !v.nil? }
  extra = shop.extra
  assert_equal 0, extra.nil? ? -1 : extra.size
  assert_equal "\"text\"", Shop.find_by!(code: "whole").extra_before_type_cast
end

test "datetimes compare as instants: where, where_between and order" do
  noon = Time.utc(2026, 3, 1, 12, 0, 0)
  assert_equal ["whole"], Shop.where(last_sale_at: noon).pluck_str(:code)
  between = Shop.where_between(:last_sale_at, noon, Time.utc(2026, 3, 1, 12, 34, 56, 789_012))
  assert_equal ["whole", "bulk", "tokyo"], between.order(last_sale_at: :asc).pluck_str(:code)
  open_end = Shop.where_between(:last_sale_at, noon, Time.utc(2026, 3, 1, 12, 34, 56, 789_012), exclude_end: true)
  assert_equal ["whole", "bulk"], open_end.order(last_sale_at: :asc).pluck_str(:code)
  assert_equal ["bulk", "tokyo"],
               Shop.where_between(:last_sale_at, Time.utc(2026, 3, 1, 12, 0, 0, 1), nil).order(last_sale_at: :asc).pluck_str(:code)
  assert_equal ["old"], Shop.where_between(:last_sale_at, nil, Time.utc(1970, 1, 1)).pluck_str(:code)
  assert_equal ["whole"], Shop.where(archived_at: Time.utc(2026, 3, 2, 8)).pluck_str(:code)
  assert_equal [2, 3], Shop.where(created_at: Time.utc(2026, 3, 1, 9, 0, 0, 250_000)).order(id: :asc).ids
  assert_equal ["tokyo"], Shop.where_between(:opened_on, Date.new(2020, 1, 1), Date.new(2020, 12, 31)).pluck_str(:code)
  assert_equal ["bulk", "tokyo"], Shop.where_between(:balance, -2_000_000.0, 1.0).where.not(code: "old").order(code: :asc).pluck_str(:code)
end

# Rails fills in the timestamps insert_all is not given in SQL,
# STRFTIME('%Y-%m-%d %H:%M:%f', 'NOW'): three fraction digits, which no
# bound Time is (Rails' own quoted_date writes six).
test "an insert_all timestamp has three fraction digits until db normalize" do
  stored = Cybertrain::DB.with { |c| c.execute("SELECT created_at AS at FROM shops WHERE id = 4") }[0]["at"].to_s
  assert_equal 23, stored.bytesize
  at = Shop.find(4).created_at
  refute at.nil?
  assert_equal stored, at.nil? ? "" : at.strftime("%Y-%m-%d %H:%M:%S.%L")
  assert_equal 0, Shop.where(created_at: at).count
  Cybertrain::DB.disconnect
  assert_equal 0, Cybertrain::DB::CLI.run(["normalize"], TAKEOVER_ROOT)
  Cybertrain::DB.connect(TAKEOVER_DB, size: 1)
  assert_equal [4, 5], Shop.where(created_at: at).order(id: :asc).ids
end

test "a time column is text, the date Rails gives it included" do
  assert_equal "2000-01-01 09:30:00", Shop.find(1).opens_at
end

test "polymorphic rows Rails wrote read, preload and filter" do
  comments = Comment.order(id: :asc).to_a
  assert_equal ["Post Première", "Photo a.png", "Photo a.png"], comments.map { |c| takeover_parent(c.commentable) }
  assert_equal ["Photo a.png", "nil", "nil"], comments.map { |c| takeover_parent(c.subject) }
  assert_equal ["二つ目"], [comments[2].body]
  loaded = Comment.includes(:commentable, :subject).order(id: :asc).to_a
  assert_equal ["Post Première", "Photo a.png", "Photo a.png"], loaded.map { |c| takeover_parent(c.commentable) }
  photo = Photo.find_by!(url: "a.png")
  assert_equal ["on the photo", "二つ目"], photo.comments.order(id: :asc).pluck_str(:body)
  assert_equal ["on the post"], photo.mentions.pluck_str(:body)
  assert_equal ["on the post"], Post.find_by!(title: "Première").comments.pluck_str(:body)
  assert_equal ["Première"], Shop.find(1).posts.pluck_str(:title)
end

test "a join table has no model and is read through DB.with" do
  rows = Cybertrain::DB.with { |c| c.execute("SELECT post_id, tag_id FROM posts_tags") }
  assert_equal 1, rows.size
  assert_equal "news", Tag.find(Cybertrain::Cast.int(rows[0]["tag_id"])).name
end

test "a record CyberTrain writes from the same values stores the cells Rails stored" do
  source = Shop.find(1)
  copy = Shop.new(name: source.name, code: "copy", nickname: source.nickname, notes: source.notes,
                  balance: source.balance, fee: 1.005, reserve: source.reserve, ratio: source.ratio,
                  rating: source.rating, visits: source.visits, settings: source.settings, active: true,
                  verified: false, opened_on: source.opened_on, opens_at: source.opens_at,
                  last_sale_at: source.last_sale_at, badge: source.badge)
  assert copy.save
  ["name", "nickname", "notes", "balance", "fee", "reserve", "ratio", "rating", "visits", "settings", "active",
   "verified", "opened_on", "opens_at", "last_sale_at", "archived_at", "badge"].each do |column|
    assert_equal "#{column}: " + takeover_cell("shops", column, 1), "#{column}: " + takeover_cell("shops", column, copy.id)
  end
  whole = Shop.create(name: "Whole again", balance: 250.0, last_sale_at: Time.utc(2026, 3, 1, 12, 0, 0))
  assert_equal takeover_cell("shops", "balance", 2), takeover_cell("shops", "balance", whole.id)
  assert_equal takeover_cell("shops", "last_sale_at", 2), takeover_cell("shops", "last_sale_at", whole.id)
  note = Comment.create(body: "from CyberTrain", commentable: Photo.find(1))
  assert_equal takeover_cell("comments", "commentable_type", 2), takeover_cell("comments", "commentable_type", note.id)
end

test "a row Rails wrote is updated in place" do
  bulk = Shop.find_by!(code: "bulk")
  assert bulk.update(extra: { "from" => "サイバー" }, balance: -2.5, archived_at: Time.utc(2026, 4, 1, 0, 0, 0, 5))
  assert_equal "text '{\"from\":\"サイバー\"}'", takeover_cell("shops", "extra", bulk.id)
  assert_equal "real -2.5", takeover_cell("shops", "balance", bulk.id)
  assert_equal "text '2026-04-01 00:00:00.000005'", takeover_cell("shops", "archived_at", bulk.id)
end

test "the partial unique index Rails made still binds" do
  # "whole" is archived, outside the index's predicate, so its code is free.
  assert Shop.create(name: "Reopened", code: "whole").persisted?
  assert_raises("Cybertrain::DB::UniqueViolation") { Shop.create(name: "Twice", code: "tokyo") }
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- it connects to a file of its own and loads a fixture app whose Post, Comment and Tag other tests define too (D143)
