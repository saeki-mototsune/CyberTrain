require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"

# test/association_saves.rb on MySQL, against the server
# CYBERTRAIN_TEST_MYSQL_URL names (script/test-mysql runs this program): the
# original's tests, with its snapshot, on the checked-in gen/models files of
# test/fixtures/gen_association_saves. test/mysql/models.rb says why the
# fixture-app tests have programs of their own.
#
# What differs from the original is the database: the fixture schema's
# tables as hand-written MySQL DDL in MySQL's column types, dropped first.
# The checked-in models are those gen writes for SQLite: the one statement
# they spell out (the key of a counted row, read inside destroy) quotes
# names with `"`, which this connection is told to take.

# What the callbacks of the fixture's models say.
SAVES = Array.new(0) { "" }

require_relative "../fixtures/gen_association_saves/db/schema"
require_relative "../fixtures/gen_association_saves/gen/models/album"
require_relative "../fixtures/gen_association_saves/gen/models/author"
require_relative "../fixtures/gen_association_saves/gen/models/badge"
require_relative "../fixtures/gen_association_saves/gen/models/card"
require_relative "../fixtures/gen_association_saves/gen/models/comment"
require_relative "../fixtures/gen_association_saves/gen/models/cover"
require_relative "../fixtures/gen_association_saves/gen/models/extra"
require_relative "../fixtures/gen_association_saves/gen/models/item"
require_relative "../fixtures/gen_association_saves/gen/models/label"
require_relative "../fixtures/gen_association_saves/gen/models/memo"
require_relative "../fixtures/gen_association_saves/gen/models/note"
require_relative "../fixtures/gen_association_saves/gen/models/page"
require_relative "../fixtures/gen_association_saves/gen/models/post"
require_relative "../fixtures/gen_association_saves/gen/models/profile"
require_relative "../fixtures/gen_association_saves/gen/models/review"
require_relative "../fixtures/gen_association_saves/gen/models/section"
require_relative "../fixtures/gen_association_saves/gen/models/tag"
require_relative "../fixtures/gen_association_saves/gen/models/tagging"
require_relative "../fixtures/gen_association_saves/gen/models/track"
require_relative "../fixtures/gen_association_saves/gen/models/vote"
require_relative "../fixtures/gen_association_saves/app/models/album"
require_relative "../fixtures/gen_association_saves/app/models/author"
require_relative "../fixtures/gen_association_saves/app/models/badge"
require_relative "../fixtures/gen_association_saves/app/models/card"
require_relative "../fixtures/gen_association_saves/app/models/comment"
require_relative "../fixtures/gen_association_saves/app/models/cover"
require_relative "../fixtures/gen_association_saves/app/models/extra"
require_relative "../fixtures/gen_association_saves/app/models/item"
require_relative "../fixtures/gen_association_saves/app/models/label"
require_relative "../fixtures/gen_association_saves/app/models/memo"
require_relative "../fixtures/gen_association_saves/app/models/note"
require_relative "../fixtures/gen_association_saves/app/models/page"
require_relative "../fixtures/gen_association_saves/app/models/post"
require_relative "../fixtures/gen_association_saves/app/models/profile"
require_relative "../fixtures/gen_association_saves/app/models/review"
require_relative "../fixtures/gen_association_saves/app/models/section"
require_relative "../fixtures/gen_association_saves/app/models/tag"
require_relative "../fixtures/gen_association_saves/app/models/tagging"
require_relative "../fixtures/gen_association_saves/app/models/track"
require_relative "../fixtures/gen_association_saves/app/models/vote"

SAVES_FIXTURE = "test/fixtures/gen_association_saves"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

TABLE_OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
ID = "id BIGINT AUTO_INCREMENT PRIMARY KEY"
CREATE_TABLES_SQL =
  "CREATE TABLE authors (#{ID}, name VARCHAR(255), code VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE profiles (#{ID}, author_id BIGINT, bio VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE cards (#{ID}, author_id BIGINT NOT NULL, num VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE badges (#{ID}, author_code VARCHAR(255), text VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE posts (#{ID}, author_id BIGINT, title VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE comments (#{ID}, post_id BIGINT, body VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE notes (#{ID}, post_id BIGINT NOT NULL, text VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE items (#{ID}, post_id BIGINT, kind VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE tags (#{ID}, name VARCHAR(255), taggings_count BIGINT DEFAULT 0, origin_id BIGINT)#{TABLE_OPTIONS};" \
  "CREATE TABLE taggings (#{ID}, post_id BIGINT NOT NULL, tag_id BIGINT NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE labels (#{ID}, name VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE labels_posts (label_id BIGINT NOT NULL, post_id BIGINT NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE albums (#{ID}, author_id BIGINT, title VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE tracks (#{ID}, album_id BIGINT, name VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE covers (#{ID}, album_id BIGINT, art VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE memos (#{ID}, album_id BIGINT, text VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE extras (#{ID}, album_id BIGINT, text VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE pages (#{ID}, author_id BIGINT, title VARCHAR(255), byline VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE reviews (#{ID}, post_id BIGINT, author_id BIGINT, body VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE votes (#{ID}, post_id BIGINT NOT NULL, author_id BIGINT NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE sections (#{ID}, page_id BIGINT, body VARCHAR(255))#{TABLE_OPTIONS};"
Cybertrain::DB.connect(URL, size: 1)
Cybertrain::DB.with { |c| c.exec_script("SET SESSION sql_mode = CONCAT(@@sql_mode, ',ANSI_QUOTES');") }
# This program's own tables are dropped first, by name, with any table of
# the other test/mysql programs that references one of them
# (test/mysql/support/tables.rb).
OWN_TABLES = %w[authors profiles cards badges posts comments notes items tags taggings labels labels_posts albums
                tracks covers memos extras pages reviews votes sections].freeze
Cybertrain::DB.with { |c| MySQLTestTables.drop(c, OWN_TABLES) }
Cybertrain::DB.with { |c| c.exec_script(CREATE_TABLES_SQL) }

def said
  SAVES.clear
  yield
  SAVES.join(", ")
end

def rolled_back
  Post.transaction do
    yield
    raise Cybertrain::DB::Rollback
  end
end

def undone_to_savepoint
  Post.transaction do
    Post.transaction(requires_new: true) do
      yield
      raise Cybertrain::DB::Rollback
    end
  end
end

def author(name = "ann") = Author.create!(name: name)
def post(title = "p") = Post.create!(title: title)

def comment_on(post, body) = Comment.create!(post_id: post.id, body: body)
def bodies(post) = Comment.where(post_id: post.id).order(:id).to_a.map { |c| c.body.to_s }
def tagged(post) = Tagging.where(post_id: post.id).count
def counted(tag) = Tag.find(tag.id).taggings_count.to_i

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(SAVES_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{SAVES_FIXTURE}/#{path}"), source }
  assert_equal 20, outputs.size
end

test "build_ and the writer of a has_one on a new owner wait for its save" do
  owner = Author.new(name: "a")
  profile = owner.build_profile(bio: "x")
  assert owner.profile.equal?(profile)
  assert profile.author.equal?(owner)
  assert_equal "author a, profile x", said { owner.save }
  assert_equal owner.id, Profile.find(profile.id).author_id

  other = Author.new(name: "b", profile: Profile.new(bio: "y"))
  assert other.save
  assert_equal ["y"], Profile.where(author_id: other.id).pluck(:bio)
end

# Rails saves the owner and loses the invalid profile without a word.
test "a has_one's new record saves with a saved owner, and an invalid one makes it invalid" do
  owner = author
  profile = owner.build_profile(bio: "x")
  assert profile.new_record?
  assert_equal owner.id, profile.author_id
  assert owner.save
  assert profile.persisted?

  owner = Author.new(name: "a")
  owner.build_profile(bio: "")
  before = Author.count
  refute owner.save
  assert_equal ["Profile is invalid"], owner.errors.full_messages
  assert owner.new_record?
  assert_equal before, Author.count
end

test "a has_one writer on a saved owner saves at once, and the old record goes by dependent:" do
  owner = author
  first = Profile.new(bio: "one")
  owner.profile = first
  assert first.persisted?
  second = Profile.new(bio: "two")
  owner.profile = second
  assert_equal ["two"], Profile.where(author_id: owner.id).pluck(:bio)
  assert_nil Profile.find(first.id).author_id
  assert_equal "", said { owner.profile = second }

  owner.card = Card.new(num: "1")
  assert_equal "destroy card 1", said { owner.card = Card.new(num: "2") }
  assert_equal ["2"], Card.where(author_id: owner.id).pluck(:num)
  assert_equal "destroy card 2", said { owner.card = nil }
  assert_nil owner.card
end

test "a has_one writer with an invalid record raises RecordNotSaved and keeps the old one" do
  owner = author
  owner.create_profile(bio: "old")
  bad = Profile.new(bio: "")
  message = assert_raises("Cybertrain::RecordNotSaved") { owner.profile = bad }
  assert_equal "Failed to save the new associated profile.", message
  assert_equal ["old"], Profile.where(author_id: owner.id).pluck(:bio)
end

test "create_ and create_! of a has_one replace, reload_ reads again and reset_ forgets" do
  owner = author
  first = owner.create_profile(bio: "a")
  assert first.persisted?
  owner.create_profile(bio: "b") { |profile| profile.bio = "#{profile.bio}!" }
  assert_equal ["b!"], Profile.where(author_id: owner.id).pluck(:bio)
  assert_raises("Cybertrain::RecordInvalid") { owner.create_profile!(bio: "") }
  assert_raises("Cybertrain::RecordNotSaved") { Author.new(name: "n").create_profile(bio: "x") }

  kept = owner.create_profile!(bio: "c")
  Profile.where(id: kept.id).update_all(bio: "d")
  assert_equal "c", owner.profile.bio
  assert_equal "d", owner.reload_profile.bio
  Profile.where(id: kept.id).update_all(bio: "e")
  assert_nil owner.reset_profile
  assert_equal "e", owner.profile.bio
end

test "a new parent is saved before the record, once for two children" do
  parent = Author.new(name: "p")
  one = Post.new(title: "1", author: parent)
  two = Post.new(title: "2", author: parent)
  assert one.valid?
  assert_equal "author p, before post, after post, commit post", said { one.save }
  assert two.save
  assert_equal parent.id, one.author_id
  assert_equal parent.id, two.author_id
  assert_equal 1, Author.where(name: "p").count
end

test "the errors of a new parent make the record invalid; a changed saved one stays unsaved" do
  child = Card.new(num: "n", author: Author.new)
  before = Author.count
  refute child.save
  assert_equal ["Author is invalid"], child.errors.full_messages
  assert_equal before, Author.count

  parent = author("kept")
  one = Post.create!(title: "1", author: parent)
  parent.name = "changed"
  assert one.update(title: "2")
  assert_equal "kept", Author.find(parent.id).name
end

test "build_, create_ and reload_ of a belongs_to" do
  one = Post.new(title: "1")
  parent = one.build_author(name: "b")
  assert one.author.equal?(parent)
  assert one.save
  assert_equal parent.id, one.author_id

  made = one.create_author(name: "c")
  assert_equal made.id, one.author_id
  refute one.create_author(name: "").persisted?
  assert_nil one.author_id
  assert_raises("Cybertrain::RecordInvalid") { one.create_author!(name: "") }

  one.create_author!(name: "d")
  Author.where(id: one.author_id).update_all(name: "e")
  assert_equal "d", one.author.name
  assert_equal "e", one.reload_author.name
end

test "a new owner lists what is built and added, and saves it after itself" do
  one = Post.new(title: "p")
  assert one.comments.empty?
  built = one.comments.build(body: "x")
  one.comments << Comment.new(body: "y")
  assert_equal 2, one.comments.size
  assert_equal ["x", "y"], one.comments.map { |c| c.body.to_s }
  assert one.comments.any?
  assert built.post.equal?(one)
  names = Array.new(0) { "" }
  one.comments.each { |c| names << c.body.to_s }
  assert_equal ["x", "y"], names

  assert_equal "before post, comment x, comment y, after post, commit post, commit x, commit y", said { one.save }
  assert_equal ["x", "y"], bodies(one)
  assert_equal "before post, commit post", said { one.save }
end

test "comments: in new, and = on a new owner" do
  old = Comment.create!(body: "old")
  one = Post.new(title: "p", comments: [old, Comment.new(body: "new")])
  assert one.save
  assert_equal ["old", "new"], bodies(one)

  two = Post.new(title: "q")
  two.comments.build(body: "a")
  two.comments = [Comment.new(body: "b")]
  assert two.save
  assert_equal ["b"], bodies(two)
end

test "an invalid new child stops the save of its owner" do
  one = Post.new(title: "p")
  one.comments.build(body: "")
  before = Post.count
  refute one.save
  assert_equal ["Comments is invalid"], one.errors.full_messages
  assert_raises("Cybertrain::RecordInvalid") { one.save! }
  assert_equal before, Post.count
  assert one.new_record?
end

test "build on a saved owner is listed after its rows and saved with it" do
  one = post
  comment_on(one, "1")
  built = one.comments.build(body: "2")
  assert_equal 2, one.comments.size
  assert_equal ["1", "2"], one.comments.map { |c| c.body.to_s }
  assert one.comments.any?
  refute one.comments.empty?
  assert_equal ["1", "2"], one.comments.to_a.map { |c| c.body.to_s }
  assert one.save
  assert built.persisted?
  assert_equal ["1", "2"], bodies(one)
  one.comments.build(body: "3")
  one.reload
  assert_equal 2, one.comments.size
end

test "build on an included association is listed too" do
  one = post
  comment_on(one, "1")
  read = Post.includes(:comments).find(one.id)
  read.comments.build(body: "2")
  assert_equal ["1", "2"], read.comments.map { |c| c.body.to_s }
  assert read.save
  assert_equal ["1", "2"], bodies(one)
end

test "the save of a child saves its new owner, each once" do
  one = Post.new(title: "p")
  child = one.comments.build(body: "x")
  assert child.save
  assert one.persisted?
  assert_equal one.id, child.post_id
  assert_equal ["x"], bodies(one)

  two = Post.new(title: "q")
  both = Comment.new(body: "z", post: two)
  two.comments << both
  two.comments << both
  assert_equal 1, two.comments.size
  assert two.save
  assert_equal ["z"], bodies(two)
end

test "after a rollback both sides are new again and save again" do
  one = Post.new(title: "p", author: Author.new(name: "roll"))
  child = one.comments.build(body: "x")
  tag = Tag.create!(name: "t")
  one.tags << tag
  rolled_back { one.save }
  assert one.new_record?
  assert child.new_record?
  assert one.author.new_record?
  assert one.save
  assert_equal ["x"], bodies(one)
  assert_equal 1, tagged(one)
  assert_equal 1, counted(tag)
  assert_equal one.author.id, Post.find(one.id).author_id
end

test "clear, delete_all, delete and destroy_all go by dependent:" do
  one = post
  comment_on(one, "a")
  comment_on(one, "b")
  assert_equal "", said { one.comments.clear }
  assert_equal 2, Comment.where(post_id: nil).where(body: ["a", "b"]).count
  c = comment_on(one, "c")
  assert_equal "destroy c, commit c", said { one.comments.destroy(c) }
  assert c.destroyed?
  comment_on(one, "d")
  assert_equal 1, one.comments.delete_all
  assert_equal 1, Comment.where(body: "d").count
  comment_on(one, "e")
  one.comments.build(body: "new")
  assert_equal "destroy e, commit e", said { one.comments.destroy_all }
  assert_equal 0, one.comments.size

  one.notes.create!(text: "n")
  one.notes.clear
  assert_equal 0, Note.where(post_id: one.id).count
  one.items.create!(kind: "i")
  one.items.clear
  assert_equal 0, Item.where(kind: "i").count
  note = one.notes.create!(text: "keep")
  assert_raises("Cybertrain::RecordNotDestroyed") { one.notes.destroy(note) }
end

test "replace and = remove the others and add the new ones, in one transaction" do
  one = post
  a = comment_on(one, "a")
  b = comment_on(one, "b")
  one.comments = [b, Comment.new(body: "c")]
  assert_equal ["b", "c"], bodies(one)
  assert_nil Comment.find(a.id).post_id
  one.comments.replace([Comment.find(a.id)])
  assert_equal ["a"], bodies(one)
  assert_raises("Cybertrain::RecordNotSaved") { one.comments = [Comment.new(body: "z"), Comment.new(body: "")] }
  assert_equal ["a"], bodies(one)
  one.comment_ids = [b.id]
  assert_equal ["b"], bodies(one)
  assert_raises("Cybertrain::RecordNotFound") { one.comment_ids = [99_999] }
  assert_equal ["b"], bodies(one)
end

test "a scoped association writes only the rows its scope shows" do
  one = post
  Item.create!(post_id: one.id, kind: "bad")
  Item.create!(post_id: one.id, kind: "good")
  one.good_items.clear
  assert_equal ["bad"], Item.where(post_id: one.id).pluck(:kind)
  one.good_items = [Item.new(kind: "good")]
  assert_equal ["bad", "good"], Item.where(post_id: one.id).order(:id).pluck(:kind)
  assert_equal 1, one.good_items.delete_all
  one.good_items.create!
  one.good_items.destroy_all
  assert_equal ["bad"], Item.where(post_id: one.id).pluck(:kind)
end

test "delete_all, destroy_all and clear of a through remove the join rows and count them off" do
  one = post
  a = Tag.create!(name: "a")
  b = Tag.create!(name: "b")
  one.tags << a << b
  assert_equal 1, counted(a)
  one.tags.delete_all
  assert_equal [0, 0, 0], [tagged(one), counted(a), counted(b)]
  one.tags = [a, b]
  assert_equal "", said { one.tags.destroy_all }
  assert_equal [0, 0, 0], [tagged(one), counted(a), counted(b)]
  one.tags = [a, b]
  one.tags.clear
  assert_equal [0, 0, 0], [tagged(one), counted(a), counted(b)]
  one.tag_ids = [a.id, b.id]
  one.tag_ids = [b.id]
  assert_equal [1, 0, 1], [tagged(one), counted(a), counted(b)]
  one.tags.delete(b)
  assert_equal [0, 0], [tagged(one), counted(b)]
  assert_equal 2, Tag.where(id: [a.id, b.id]).count
end

test "those of a has_and_belongs_to_many remove the join rows alone" do
  one = post
  a = Label.create!(name: "a")
  b = Label.create!(name: "b")
  one.labels = [a, b]
  one.labels.destroy_all
  assert_equal 0, one.labels.size
  one.labels = [a, b]
  one.labels.delete_all
  assert_equal 0, one.labels.size
  one.labels = [a, b]
  one.labels.clear
  one.labels << a
  one.labels.destroy(a)
  assert_equal 0, one.labels.size
  assert_equal 2, Label.where(id: [a.id, b.id]).count
end

test "a new owner's tags wait for its save, new and saved ones" do
  saved = Tag.create!(name: "s")
  one = Post.new(title: "p")
  fresh = Tag.new(name: "f")
  one.tags << fresh
  one.tags << saved
  one.tags.build(name: "g")
  one.labels << Label.new(name: "l")
  assert fresh.new_record?
  assert_equal 3, one.tags.size
  assert one.save
  assert fresh.persisted?
  assert_equal ["f", "s", "g"], one.tags.map { |t| t.name.to_s }
  assert_equal [3, 1], [tagged(one), one.labels.size]
  assert_equal 1, counted(saved)
end

test "an update that fails leaves the join rows as they were" do
  one = post
  a = Tag.create!(name: "a")
  b = Tag.create!(name: "b")
  la = Label.create!(name: "a")
  lb = Label.create!(name: "b")
  one.tag_ids = [a.id]
  one.label_ids = [la.id]
  refute one.update(title: "", tag_ids: [b.id], label_ids: [lb.id])
  assert_equal [a.id], Post.find(one.id).tag_ids
  assert_equal [la.id], Post.find(one.id).label_ids
  assert_equal [1, 0], [counted(a), counted(b)]
  assert_raises("Cybertrain::RecordInvalid") { Post.find(one.id).update!(title: "", tag_ids: [b.id]) }
  assert_equal [a.id], Post.find(one.id).tag_ids
  assert one.update(title: "x", tag_ids: [b.id])
  assert_equal [b.id], Post.find(one.id).tag_ids
end

test "an id that no record has raises RecordNotFound" do
  one = post
  assert_raises("Cybertrain::RecordNotFound") { one.tag_ids = [99_999] }
  assert_raises("Cybertrain::RecordNotFound") { one.label_ids = [99_999] }
  assert_raises("Cybertrain::RecordNotFound") { Post.new(title: "n", tag_ids: [99_999]) }
  assert_equal 0, tagged(one)
end

test "autosave: true saves changed records with the owner, and their errors are its own" do
  album = Album.create!(title: "t", author: Author.new(name: "u"))
  album.tracks.create!(name: "a")
  album.create_cover(art: "c")
  album = Album.find(album.id)
  album.tracks.each { |track| track.name = "z" }
  album.cover.art = "d"
  album.author.name = "v"
  assert album.save
  assert_equal ["z"], Track.where(album_id: album.id).pluck(:name)
  assert_equal ["d"], Cover.where(album_id: album.id).pluck(:art)
  assert_equal "v", Author.find(album.author_id).name

  album = Album.find(album.id)
  album.tracks.each { |track| track.name = "" }
  refute album.save
  assert_equal ["Tracks name can't be blank"], album.errors.full_messages
  assert_equal ["can't be blank"], album.errors[:"tracks.name"]
  assert_equal ["z"], Track.where(album_id: album.id).pluck(:name)
end

test "mark_for_destruction with autosave: true destroys the record at the save" do
  album = Album.create!(title: "t")
  album.tracks.create!(name: "a")
  album.tracks.create!(name: "b")
  album.create_cover(art: "c")
  album = Album.find(album.id)
  album.tracks.each { |track| track.mark_for_destruction if track.name == "a" }
  album.cover.mark_for_destruction
  assert album.cover.marked_for_destruction?
  assert_equal 2, album.tracks.size
  assert album.save
  assert_equal ["b"], album.tracks.map { |track| track.name.to_s }
  assert_equal 0, Cover.where(album_id: album.id).count

  fresh = Album.new(title: "n")
  track = fresh.tracks.build(name: "x")
  track.mark_for_destruction
  assert fresh.save
  assert_equal 0, Track.where(album_id: fresh.id).count
end

# Rails saves the owner and leaves the invalid child out without a word.
test "validate: false asks no child before the save, which an invalid one still stops" do
  album = Album.new(title: "t")
  album.memos.build(text: "")
  assert album.valid?
  refute album.save
  assert_equal ["Memos is invalid"], album.errors.full_messages
  assert album.new_record?
end

test "autosave: false saves no new child" do
  album = Album.new(title: "t")
  album.memos.build(text: "m")
  album.extras.build(text: "e")
  assert album.save
  assert_equal ["m"], Memo.where(album_id: album.id).pluck(:text)
  assert_equal 0, Extra.where(album_id: album.id).count
end

# As in Rails: the database refuses the row, which is a fault of the program
# and no 422.
test "autosave: false leaves a new parent unsaved, and a key that takes no NULL raises NotNullViolation" do
  note = Note.new(text: "t", post: Post.new(title: "p"))
  message = assert_raises(Cybertrain::DB::NotNullViolation) { note.save }
  assert_equal "Failed to save the record: its post is not saved (autosave: false)", message
  assert_raises(Cybertrain::DB::NotNullViolation) { note.save! }
  assert note.new_record?
  assert note.post.new_record?
end

test "an owner without the value of primary_key: gives it to the child at the save" do
  owner = author("coded")
  badge = owner.badges.build(text: "b")
  assert badge.author.equal?(owner)
  owner.code = "c1"
  assert owner.save
  assert_equal "c1", Badge.find(badge.id).author_code
end

test "a given id is kept, and the next one is another" do
  one = Post.create!(id: 7_777, title: "p")
  assert_equal 7_777, one.id
  assert_equal "p", Post.find(7_777).title
  two = Post.new(id: 8_888, title: "q")
  assert two.new_record?
  two.comments.build(body: "x")
  assert two.save
  assert_equal ["x"], bodies(two)
  assert post.id > 8_888
  assert_raises("Cybertrain::DB::UniqueViolation") { Post.create!(id: 7_777, title: "r") }
  three = Post.new(id: 9_999, title: "s")
  rolled_back { three.save }
  assert three.new_record?
  assert three.save
  assert_equal 9_999, three.id
end

test "super in a method of the model file reaches the generated reader and writer" do
  page = Page.new
  assert_equal "none", page.title
  page = Page.new(title: " a ")
  assert_equal "a", page.title
  page.update(title: " b ")
  assert_equal "b", Page.find(page.id).title
  assert_equal "nobody", page.author.name
  page.author = Author.new(name: "ann")
  assert_equal "by ann", page.byline
  page.sections.build(body: "z")
  page.build_heading("h")
  assert page.save
  assert_equal ["h", "z"], page.sections.map { |section| section.body.to_s }
  assert_equal "ann", Page.find(page.id).author.name
end

test "the block of build and create" do
  one = post
  one.comments.build { |c| c.body = "b" }
  one.comments.create!(body: "c") { |c| c.body = "#{c.body}!" }
  assert one.save
  assert_equal ["c!", "b"], bodies(one)
end

test "a child that its owner saves still needs its other required parent" do
  owner = post
  review = Review.new(body: "x")
  owner.reviews << review
  refute review.persisted?
  assert_equal ["Author can't be blank"], review.errors.full_messages
  refute owner.save
  assert_equal ["Reviews is invalid"], owner.errors.full_messages
  review.author = author
  assert owner.save
  assert_equal [owner.id, review.author_id], [Review.find(review.id).post_id, Review.find(review.id).author_id]

  [post, Post.new(title: "n")].each do |other|
    other.reviews.build(body: "x")
    refute other.save
    other = other.persisted? ? post : Post.new(title: "n")
    # Its key takes no NULL.
    other.votes.build
    refute other.save
  end
  [post, Post.new(title: "n")].each { |other| refute other.update(votes_attributes: [{ author_id: nil }]) }
  assert_raises(Cybertrain::RecordNotSaved) { post.reviews = [Review.new(body: "y")] }
  assert_raises(Cybertrain::RecordNotSaved) { author.vote = Vote.new }
  assert_equal [1, 0], [Review.count, Vote.count]

  # An unsaved one is a parent: it is saved first.
  assert Post.new(title: "n", votes: [Vote.new(author: Author.new(name: "v"))]).save
  assert_equal ["v"], Vote.all.to_a.map { |vote| vote.author&.name.to_s }
end

test "the save after an update that failed adds what is new in its list and removes no row" do
  owner = post
  comment_on(owner, "1")
  refute owner.update(title: "", comments: [Comment.new(body: "2")])
  assert_equal ["2"], owner.comments.map(&:body)
  owner.comments.create!(body: "by the object")
  Comment.create!(post_id: owner.id, body: "by another")
  Cybertrain::DB.with { |c| c.exec_script("INSERT INTO comments (post_id, body) VALUES (#{owner.id}, 'by SQL')") }
  owner.title = "ok"
  assert_equal "before post, comment 2, commit post, commit 2", said { owner.save }
  assert_equal ["1", "by the object", "by another", "by SQL", "2"], bodies(owner)
  assert_equal 5, owner.comments.size

  a, b, c = %w[a b c].map { |name| Tag.create!(name: name) }
  owner = Post.create!(title: "p", tag_ids: [a.id])
  refute owner.update(title: "", tag_ids: [b.id])
  assert_equal [b.id], owner.tag_ids
  owner.tags << c
  assert_equal ["a", "c", "b"], owner.tags.map(&:name)
  owner.title = "ok"
  assert owner.save
  assert_equal [a.id, c.id, b.id], Tagging.where(post_id: owner.id).order(:id).pluck(:tag_id)

  holder = author
  first = holder.create_profile!(bio: "1")
  refute holder.update(name: "", profile: Profile.new(bio: "2"))
  holder.name = "ok"
  assert holder.save
  assert_equal [first.id], Profile.where(author_id: holder.id, bio: "1").ids
  assert_equal 2, Profile.where(author_id: holder.id).count
end

test "new and update call the model's own writers" do
  assert_equal "sections=", said { Page.new(title: "p", sections: [Section.new(body: "x")]) }
  page = Page.create!(title: "p")
  assert_equal "sections=", said { page.update(sections: [Section.new(body: "x")]) }
  assert_equal ["x"], Section.where(page_id: page.id).pluck(:body)
  assert_equal "votes_attributes=", said { Post.new(title: "p", votes_attributes: [{ author_id: 1 }]) }
end

test "a belongs_to whose inverse_of: names the has_many is held by the parent" do
  owner = Post.new(title: "p")
  review = Review.new(body: "x", author: author, post: owner)
  assert_equal [1, true], [owner.reviews.size, owner.reviews.first.equal?(review)]
  assert owner.save
  assert_equal owner.id, Review.find(review.id).post_id

  other = Review.new(body: "y", post: owner)
  refute owner.valid?
  other.author = author
  assert other.save
  assert_equal [2, 2], [owner.reviews.size, owner.reviews.to_a.size]
  assert owner.save
  assert_equal 2, Review.where(post_id: owner.id).count
end

test "a record that is being saved gets the key of each owner that its save leads to" do
  other = author
  writer = Author.new(name: "w")
  owner = Post.new(title: "p", author: writer)
  review = owner.reviews.build(body: "r", author_id: other.id)
  writer.written << review
  assert review.save
  assert_equal [owner.id, writer.id], [Review.find(review.id).post_id, Review.find(review.id).author_id]

  # From the post, whose row comes after the review's.
  writer = Author.new(name: "w")
  owner = Post.new(title: "p", author: writer)
  review = owner.reviews.build(body: "r", author_id: other.id)
  writer.written << review
  assert owner.save
  assert_equal [owner.id, writer.id], [Review.find(review.id).post_id, Review.find(review.id).author_id]
  assert_equal 1, Review.where(post_id: owner.id).count

  # A key that takes no NULL cannot wait for it.
  writer = Author.new(name: "w")
  owner = Post.new(title: "p", author: writer)
  vote = owner.votes.build(author: writer)
  writer.vote = vote
  error = assert_raises(Cybertrain::DB::NotNullViolation) { owner.save }
  assert_includes error, "post_id takes no NULL; save the Vote first"
  assert vote.save
  assert_equal [owner.id, writer.id], [Vote.find(vote.id).post_id, Vote.find(vote.id).author_id]
end

test "a join row that waits for the row of a record is written once, after a save that was stopped too" do
  owner = Post.new(title: "p")
  tag = Tag.new(name: "stop", origin: owner)
  owner.tags << tag
  refute tag.save
  tag.name = "t"
  assert tag.save
  assert_equal [owner.id, 1, 1], [Tag.find(tag.id).origin_id, tagged(owner), counted(tag)]
end

test "a list read before the owner's save has its key after it" do
  owner = Post.new(title: "p")
  list = owner.comments
  chained = owner.items.where(kind: "good")
  tags = owner.tags
  owner.save
  assert_equal owner.id, list.create!(body: "1").post_id
  list << Comment.new(body: "2")
  assert_equal [2, ["1", "2"], 2], [list.size, list.map(&:body), list.count]
  chained.create!
  assert_equal [1, owner.id], [chained.count, chained.first&.post_id]
  tags << Tag.create!(name: "t")
  assert_equal [1, ["t"]], [tags.count, tags.map(&:name)]
  assert_equal 2, list.delete_all
  assert_equal [], bodies(owner)
  assert_equal 0, Comment.where(post_id: 0).count + Item.where(post_id: 0).count
end

test "a savepoint that is rolled back to makes what was saved in it new again" do
  owner = post
  built = owner.comments.build(body: "1")
  undone_to_savepoint { owner.save }
  assert_equal [true, 0], [built.new_record?, built.id]
  assert owner.save
  assert_equal ["1"], bodies(owner)

  # The owner's row is from before the savepoint, and stays.
  owner = Post.new(title: "p")
  tag = Tag.create!(name: "t")
  Post.transaction do
    owner.save
    owner.tags << tag
    Post.transaction(requires_new: true) do
      owner.comments.create!(body: "a")
      owner.comments << Comment.new(body: "b")
      owner.tags << Tag.new(name: "u")
      raise Cybertrain::DB::Rollback
    end
    assert_equal [0, 1], [bodies(owner).size, tagged(owner)]
  end
  assert owner.persisted?
  assert owner.save
  assert_equal [["a", "b"], 2, 1], [bodies(owner), tagged(owner), counted(tag)]
  assert owner.save
  assert_equal [2, 2], [bodies(owner).size, tagged(owner)]

  # One released goes with the transaction around it.
  owner = Post.new(title: "p")
  owner.comments.build(body: "1")
  rolled_back { Post.transaction(requires_new: true) { owner.save } }
  assert owner.new_record?
  assert owner.save
  assert_equal ["1"], bodies(owner)

  review = Review.new(body: "r", author: author, post: owner)
  assert_equal "rollback r", said { undone_to_savepoint { review.save } }
end

test "a through takes a record as often as the list has it" do
  a, b = %w[a b].map { |name| Tag.create!(name: name) }
  owner = post
  owner.tags = [a, b, b]
  assert_equal [a.id, b.id, b.id], owner.tags.map(&:id)
  owner.tags = [b]
  assert_equal [b.id], Tagging.where(post_id: owner.id).pluck(:tag_id)
  assert_equal [0, 1], [counted(a), counted(b)]
  made = Post.new(title: "n")
  made.tags << a << a
  assert_equal [2, true, 2], [made.tags.size, made.save, tagged(made)]
end

test "a destroyed record cannot be added, nor one without dependent: leave a key that takes no NULL" do
  gone = comment_on(post, "x")
  gone.destroy
  owner = post
  assert_raises(FrozenError) { owner.comments << gone }
  assert_raises(FrozenError) { owner.comments = [gone] }
  assert_raises(FrozenError) { Post.new(title: "n").comments << gone }
  tag = Tag.create!(name: "t")
  owner.tags << tag
  tagging = owner.taggings.first!
  [proc { owner.taggings.clear }, proc { owner.taggings.delete(tagging) }, proc { owner.taggings = [] },
   proc { owner.tagging_ids = [] }, proc { owner.taggings.delete_all(:nullify) }].each do |way|
    error = assert_raises(Cybertrain::DB::Error) { way.call }
    assert_includes error, "write dependent: :destroy or :delete_all"
  end
end

# An item, a page and a label have no callbacks, and are saved here alone.
test "a plain record made in a transaction that was rolled back is new again, whatever takes it then" do
  kept = post
  adds = [
    proc { |item| kept.items << item },
    proc { |item| kept.items = [item] },
    proc { |item| Post.new(title: "n", items: [item]).save! },
    proc { |item| (made = Post.new(title: "n")).items << item; made.save! },
    proc { |item| item.update!(post_id: kept.id) }
  ]
  [false, true].each do |outer|
    adds.each do |add|
      item = Item.new(kind: "plain")
      outer ? rolled_back { item.save } : undone_to_savepoint { item.save }
      assert_equal [true, 0], [item.new_record?, item.id]
      add.call(item)
      assert_equal ["plain"], Item.where(id: item.id).pluck(:kind)
      refute Item.find(item.id).post_id.nil?
    end

    page = Page.new(title: "parent")
    outer ? rolled_back { page.save } : undone_to_savepoint { page.save }
    section = Section.new(body: "s", page: page)
    assert section.save
    assert_equal "parent", Page.find(Section.find(section.id).page_id.to_i).title
    page = Page.new(title: "owner")
    outer ? rolled_back { page.save } : undone_to_savepoint { page.save }
    page.sections.build(body: "s")
    assert page.save
    assert_equal [1, 1], [Page.where(id: page.id).count, Section.where(page_id: page.id).count]

    label = Label.new(name: "l")
    outer ? rolled_back { label.save } : undone_to_savepoint { label.save }
    kept.labels = [label]
    assert_equal [label.id], Label.where(id: label.id).ids
    assert_equal [label.id], kept.labels.ids
  end
end

test "a plain record written again before the rollback is new with all of its values" do
  item = Item.new(kind: "a")
  rolled_back do
    item.save
    item.update(kind: "b")
  end
  assert item.save
  assert_equal "b", Item.find(item.id).kind

  gone = Item.new(kind: "gone")
  undone_to_savepoint do
    gone.save
    gone.destroy
  end
  assert_equal [true, false], [gone.new_record?, gone.destroyed?]

  # What is committed stays, and what follows a savepoint in the same one.
  first = Item.new(kind: "first")
  inner = Item.new(kind: "inner")
  last = Item.new(kind: "last")
  Post.transaction do
    first.save
    Post.transaction(requires_new: true) do
      inner.save
      raise Cybertrain::DB::Rollback
    end
    last.save
  end
  assert_equal [true, false, true], [first, inner, last].map(&:persisted?)
  assert_equal ["first", "last"], Item.where(kind: %w[first inner last]).order(:id).pluck(:kind)
end

test "tag_ids= takes an id as often as it is given" do
  a, b = %w[a b].map { |name| Tag.create!(name: name) }
  owner = post
  owner.tag_ids = [a.id, b.id, a.id.to_s, ""]
  assert_equal [a.id, a.id, b.id], Tagging.where(post_id: owner.id).order(:tag_id).pluck(:tag_id)
  assert_equal [2, 1], [counted(a), counted(b)]
  owner.tag_ids = [a.id]
  assert_equal [a.id], Tagging.where(post_id: owner.id).pluck(:tag_id)
  item = Item.create!(kind: "x")
  owner.item_ids = [item.id, item.id]
  assert_equal [item.id], owner.items.ids
end

test "a nested has_one that takes the place of another goes by dependent:, as the writer does" do
  page = Page.create!(title: "p")
  old = page.create_lead!(body: "1")
  assert Page.find(page.id).update(lead_attributes: { body: "2" })
  assert_equal [["2"], 0], [Section.where(page_id: page.id).pluck(:body), Section.where(id: old.id).count]
end

test "new and update raise for a value that is no record of the association" do
  owner = post
  owner.comments.create!(body: "kept")
  item = Item.create!(kind: "i")
  ["x", 3, { body: "x" }, [{ body: "x" }], ["1"], item, nil].each do |value|
    said = assert_raises("ArgumentError") { owner.update(comments: value) }
    assert_equal true, said.start_with?("comments takes Comment records, new or saved (got ")
    assert_raises("ArgumentError") { Post.new(title: "p", comments: value) }
  end
  [["x"], [{ name: "x" }], [item]].each do |value|
    assert_raises("ArgumentError") { owner.update(tags: value) }
    assert_raises("ArgumentError") { owner.update(labels: value) }
  end
  writer = Author.create!(name: "a")
  writer.create_profile!(bio: "b")
  [{ bio: "x" }, "x", 3, [], item].each do |value|
    assert_equal "profile= takes Profile (or nil); give attributes to build_profile",
                 assert_raises("ArgumentError") { writer.update(profile: value) }
    assert_equal "author= takes Author (or nil); give a key as author_id:",
                 assert_raises("ArgumentError") { owner.update(author: value) }
  end
  assert_equal [["kept"], "b"], [Post.find(owner.id).comments.map(&:body), Author.find(writer.id).profile.bio]
  assert owner.update(author: writer, comments: [Comment.new(body: "new")])
  assert_equal [writer.id, ["new"]], [owner.author_id, Post.find(owner.id).comments.map(&:body)]
  assert owner.update(author: nil, comments: [])
  assert_equal [nil, 0], [owner.author_id, Comment.where(post_id: owner.id).count]
end

test "an id that no record has raises in _ids=, whatever its form, and nothing changes" do
  owner = post
  tag = Tag.create!(name: "t")
  label = Label.create!(name: "l")
  comment = owner.comments.create!(body: "c")
  owner.update(tag_ids: [tag.id], label_ids: [label.id])
  [["abc"], ["0"], [0], "abc", 0, ["-1"], [tag.id, "x"], [true]].each do |ids|
    assert_raises("Cybertrain::RecordNotFound") { owner.update(tag_ids: ids) }
    assert_raises("Cybertrain::RecordNotFound") { owner.update(label_ids: ids) }
    assert_raises("Cybertrain::RecordNotFound") { owner.update(comment_ids: ids) }
    assert_raises("Cybertrain::RecordNotFound") { Post.new(title: "p", tag_ids: ids) }
  end
  held = Post.find(owner.id)
  assert_equal [[tag.id], [label.id], [comment.id]], [held.tag_ids, held.label_ids, held.comment_ids]
  # One id is a list of one.
  other = Tag.create!(name: "u")
  owner.update(tag_ids: other.id.to_s, label_ids: label.id, comment_ids: comment.id.to_s)
  held = Post.find(owner.id)
  assert_equal [[other.id], [label.id], [comment.id]], [held.tag_ids, held.label_ids, held.comment_ids]
  ["", nil, [], ["", nil, " "]].each do |none|
    owner.update(tag_ids: [tag.id], label_ids: [label.id])
    owner.update(tag_ids: none, label_ids: none)
    assert_equal [0, 0], [Tagging.where(post_id: owner.id).count, Post.find(owner.id).label_ids.size]
  end
end

test "a new record given twice to a new owner gets one row between" do
  tag = Tag.new(name: "t")
  label = Label.new(name: "l")
  one = Post.new(title: "one")
  one.tags << tag << tag
  one.labels << label << label
  assert one.save
  assert_equal [1, 1, 1], [one.tag_ids.size, one.label_ids.size, counted(tag)]
  fresh = Tag.new(name: "f")
  two = Post.create!(title: "two", tags: [fresh, tag, fresh, tag])
  assert_equal [fresh.id, tag.id, tag.id].sort, Tagging.where(post_id: two.id).pluck(:tag_id).sort
  assert two.save
  assert_equal 3, Tagging.where(post_id: two.id).count
end

test "a replaced has_one whose child requires its parent says what to write" do
  writer = Author.create!(name: "a")
  first = writer.create_opinion!(body: "1", post: post)
  words = "Failed to remove the existing associated opinion. The record failed to save after its foreign key was set " \
          "to nil (Author can't be blank: write dependent: :destroy on that has_one, or optional: true on the " \
          "belongs_to it needs)."
  assert_equal words, assert_raises("Cybertrain::RecordNotSaved") { writer.opinion = Review.new(body: "2", post: post) }
  held = Author.find(writer.id)
  given = { body: "2", post_id: first.post_id }
  assert_equal words, assert_raises("Cybertrain::RecordNotSaved") { held.update(opinion_attributes: given) }
  assert_equal [[first.id, "1"]], Review.where(author_id: writer.id).map { |review| [review.id, review.body] }
end

Cybertrain::Test.run!
