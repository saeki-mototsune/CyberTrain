require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# Partial updates (docs/design.md D161, Rails' partial_updates): `save` of a
# persisted record UPDATEs only the columns that changed, and nothing at
# all when none did. Uses the gen_dirty fixture (D138): its Post has a
# column of each kind dirty tracking treats apart, and a trigger here
# counts the UPDATEs that reach the table. SQLite is FFI, so the snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_dirty/db/schema"
require_relative "fixtures/gen_dirty/gen/models/post"
require_relative "fixtures/gen_dirty/app/models/post"

OLD_STAMP = "2000-01-01 00:00:00"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current))
  c.exec_script("CREATE TABLE update_log (n INTEGER); " \
                "CREATE TRIGGER posts_updated AFTER UPDATE ON posts BEGIN INSERT INTO update_log VALUES (1); END;")
end

def updates_run
  Cybertrain::DB.with { |c| Cybertrain::Cast.int(c.execute("SELECT COUNT(*) AS n FROM update_log", [])[0]["n"]) }
end

# A saved post whose row holds OLD_STAMP as updated_at, loaded afresh, with
# the update log empty.
def stale_post(title)
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM posts; DELETE FROM sqlite_sequence;") }
  post = Post.new(title: title)
  post.save!
  post.update_columns(updated_at: OLD_STAMP)
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM update_log;") }
  SAVE_LOG.clear
  Post.find(post.id)
end

def stored(id, column)
  Cybertrain::DB.with { |c| c.execute("SELECT #{column} AS v FROM posts WHERE id = ?", [id])[0]["v"] }
end

test "partial updates are on by default" do
  assert Cybertrain::Model.partial_updates
end

test "a save with no change runs the callbacks but no UPDATE, and updated_at stays" do
  post = stale_post("same")
  assert post.save
  assert_equal 0, updates_run
  assert_equal OLD_STAMP, stored(post.id, "updated_at").to_s
  assert_equal ["after_save changed?=false title=false views=false"], SAVE_LOG
end

test "assigning a column its own value is no change either" do
  post = stale_post("same")
  post.title = "same"
  post.views = 0
  post.save!
  assert_equal 0, updates_run
end

test "a change writes that column and updated_at only" do
  post = stale_post("one")
  other = Post.find(post.id)
  # Another copy changes the note in the meantime: the first save must not
  # write its stale note back.
  other.note = "theirs"
  other.save!
  post.views = 5
  post.save!
  assert_equal 2, updates_run
  assert_equal 5, Cybertrain::Cast.int(stored(post.id, "views"))
  assert_equal "theirs", stored(post.id, "note").to_s
  assert stored(post.id, "updated_at").to_s != OLD_STAMP
end

test "a before_save change is written with the rest" do
  post = stale_post("one")
  post.title = "two"
  post.save!
  assert_equal "title was one", stored(post.id, "note").to_s
end

test "a change only to a column select left out moves nothing" do
  post = stale_post("sel")
  partial = Post.select(:id, :title).where(id: post.id).first
  partial.note = "unseen"
  # Validation would read the decimal column select left out.
  partial.save(validate: false)
  assert_equal 0, updates_run
  assert_equal OLD_STAMP, stored(post.id, "updated_at").to_s
end

test "an updated_at the record set itself is kept" do
  post = stale_post("one")
  post.updated_at = Time.utc(2010, 5, 6, 7, 8, 9)
  post.save!
  assert_equal 1, updates_run
  assert_equal "2010-05-06 07:08:09", stored(post.id, "updated_at").to_s
end

test "an unread json column is not written back; a Hash changed in place is" do
  post = stale_post("json")
  Cybertrain::DB.with { |c| c.execute("UPDATE posts SET meta = ? WHERE id = ?", ["[1,2]", post.id]) }
  fresh = Post.find(post.id)
  # Changed by another writer after the load: a save that wrote the unread
  # column back would put "[1,2]" there again.
  Cybertrain::DB.with { |c| c.execute("UPDATE posts SET meta = ? WHERE id = ?", ["[3]", post.id]) }
  fresh.views = 1
  fresh.save!
  assert_equal "[3]", stored(post.id, "meta").to_s

  hashed = stale_post("json2")
  hashed.meta = { "a" => 1 }
  hashed.save!
  again = Post.find(hashed.id)
  again.meta["b"] = 2
  again.save!
  assert_equal({ "a" => 1, "b" => 2 }, Post.find(hashed.id).meta)
end

test "a String changed in place is not seen, so not written (assign instead)" do
  post = stale_post("abc")
  post.title << "def"
  post.save!
  assert_equal 0, updates_run
  assert_equal "abc", stored(post.id, "title").to_s
end

test "partial_updates = false sets updated_at to now even when the record assigned it, as 0.5 did" do
  Cybertrain::Model.partial_updates = false
  post = stale_post("legacy")
  post.updated_at = Time.utc(2010, 5, 6, 7, 8, 9)
  post.save!
  assert stored(post.id, "updated_at").to_s != "2010-05-06 07:08:09"
  Cybertrain::Model.partial_updates = true
end

test "partial_updates = false writes every column on each save, as before 0.6" do
  Cybertrain::Model.partial_updates = false
  post = stale_post("all")
  other = Post.find(post.id)
  other.note = "theirs"
  other.save!
  post.save!
  assert_equal 2, updates_run
  assert_equal post.note.to_s, stored(post.id, "note").to_s
  assert post.note.to_s != "theirs"
  assert stored(post.id, "updated_at").to_s != OLD_STAMP
  Cybertrain::Model.partial_updates = true
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_dirty fixture models (Post), which gen_app defines differently (D143)
