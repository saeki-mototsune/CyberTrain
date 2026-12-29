require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/active_record"
require "cybertrain/schema"

# test/association_throughs.rb on MySQL, against the server
# CYBERTRAIN_TEST_MYSQL_URL names (script/test-mysql runs this program): the
# original's tests, with its snapshot, on the checked-in gen/models files of
# test/fixtures/gen_association_scopes. Its statements join a table by
# another name, have conditions and a comment in an ON, and order by a table
# that they select nothing of. test/mysql/models.rb says why the fixture-app
# tests have programs of their own.
#
# What differs from the original is the database: the fixture schema's
# tables as hand-written MySQL DDL in MySQL's column types, dropped first.
require_relative "../fixtures/gen_association_scopes/db/schema"
require_relative "../fixtures/gen_association_scopes/app/models/application_record"
require_relative "../fixtures/gen_association_scopes/gen/models/comment"
require_relative "../fixtures/gen_association_scopes/gen/models/follow"
require_relative "../fixtures/gen_association_scopes/gen/models/like"
require_relative "../fixtures/gen_association_scopes/gen/models/post"
require_relative "../fixtures/gen_association_scopes/gen/models/review"
require_relative "../fixtures/gen_association_scopes/gen/models/tag"
require_relative "../fixtures/gen_association_scopes/gen/models/tagging"
require_relative "../fixtures/gen_association_scopes/gen/models/user"
require_relative "../fixtures/gen_association_scopes/gen/concerns/models/concerns/commented"
require_relative "../fixtures/gen_association_scopes/app/models/comment"
require_relative "../fixtures/gen_association_scopes/app/models/follow"
require_relative "../fixtures/gen_association_scopes/app/models/like"
require_relative "../fixtures/gen_association_scopes/app/models/post"
require_relative "../fixtures/gen_association_scopes/app/models/review"
require_relative "../fixtures/gen_association_scopes/app/models/tag"
require_relative "../fixtures/gen_association_scopes/app/models/tagging"
require_relative "../fixtures/gen_association_scopes/app/models/user"
require_relative "../fixtures/gen_association_scopes/gen/concerns"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

TABLE_OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
CREATE_TABLES_SQL =
  "CREATE TABLE users (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL, active TINYINT(1) NOT NULL DEFAULT 1)#{TABLE_OPTIONS};" \
  "CREATE TABLE posts (id BIGINT AUTO_INCREMENT PRIMARY KEY, title VARCHAR(255) NOT NULL, user_id BIGINT, least BIGINT NOT NULL DEFAULT 0, comments_count BIGINT NOT NULL DEFAULT 0)#{TABLE_OPTIONS};" \
  "CREATE TABLE comments (id BIGINT AUTO_INCREMENT PRIMARY KEY, post_id BIGINT, user_id BIGINT, body VARCHAR(255) NOT NULL DEFAULT '', stars BIGINT NOT NULL DEFAULT 0, status BIGINT NOT NULL DEFAULT 0)#{TABLE_OPTIONS};" \
  "CREATE TABLE tags (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL, hidden TINYINT(1) NOT NULL DEFAULT 0)#{TABLE_OPTIONS};" \
  "CREATE TABLE taggings (id BIGINT AUTO_INCREMENT PRIMARY KEY, post_id BIGINT, tag_id BIGINT, active TINYINT(1) NOT NULL DEFAULT 1, place BIGINT NOT NULL DEFAULT 0)#{TABLE_OPTIONS};" \
  "CREATE TABLE follows (id BIGINT AUTO_INCREMENT PRIMARY KEY, follower_id BIGINT NOT NULL, followed_id BIGINT NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE likes (id BIGINT AUTO_INCREMENT PRIMARY KEY, user_id BIGINT, likeable_type VARCHAR(255), likeable_id BIGINT)#{TABLE_OPTIONS};" \
  "CREATE TABLE reviews (id BIGINT AUTO_INCREMENT PRIMARY KEY, user_id BIGINT, post_id BIGINT, body VARCHAR(255) NOT NULL DEFAULT '')#{TABLE_OPTIONS};"
Cybertrain::DB.connect(URL, size: 1)
# This program's own tables are dropped first, by name, with any table of
# the other test/mysql programs that references one of them
# (test/mysql/support/tables.rb).
OWN_TABLES = %w[users posts comments tags taggings follows likes reviews].freeze
Cybertrain::DB.with { |c| MySQLTestTables.drop(c, OWN_TABLES) }
Cybertrain::DB.with { |c| c.exec_script(CREATE_TABLES_SQL) }

def statements = Cybertrain::DB.with { |c| c.statements_run }

# Ann has the posts a and c, bob b; d is nobody's. The taggings of a: a,
# x twice and, not active, y (which is hidden); of b: y and, not active, w;
# of c: x and, not active, a.
def seed
  [Comment, Tagging, Like, Follow, Tag].each { |model| model.delete_all }
  Post.delete_all
  User.delete_all
  ann = User.create!(name: "ann")
  bob = User.create!(name: "bob", active: false)
  cid = User.create!(name: "cid")
  a = Post.create!(title: "a", user_id: ann.id, least: 2)
  b = Post.create!(title: "b", user_id: bob.id)
  c = Post.create!(title: "c", user_id: ann.id)
  Post.create!(title: "d")
  Comment.create!(post_id: a.id, body: "c1", stars: 5, status: "shown")
  Comment.create!(post_id: a.id, body: "c2", stars: 1, status: "shown")
  Comment.create!(post_id: b.id, body: "c3", stars: 5, status: "shown")
  x = Tag.create!(name: "x")
  y = Tag.create!(name: "y", hidden: true)
  z = Tag.create!(name: "a")
  w = Tag.create!(name: "w")
  tag(a, z, true, 1)
  tag(a, x, true, 3)
  tag(a, y, false, 9)
  tag(a, x, true, 2)
  tag(b, y, true, 1)
  tag(c, z, false, 9)
  tag(c, x, true, 5)
  tag(b, w, false, 9)
  [[ann, bob], [ann, cid], [bob, cid], [cid, ann], [ann, bob]].each do |from, to|
    Follow.create!(follower_id: from.id, followed_id: to.id)
  end
  [[ann, a], [ann, b], [bob, a], [ann, a]].each do |user, post|
    Like.create!(user_id: user.id, likeable_type: "Post", likeable_id: post.id)
  end
  # The id of a post, but of a comment.
  Like.create!(user_id: cid.id, likeable_type: "Comment", likeable_id: a.id)
  a
end

def tag(post, tag, active, place)
  Tagging.create!(post_id: post.id, tag_id: tag.id, active: active, place: place)
end

def names(tags) = tags.to_a.map { |t| t.name }.join(" ")
def sorted(tags) = tags.to_a.map { |t| t.name }.sort.join(" ")
def titles(posts) = posts.to_a.map { |p| p.title }.sort.join(" ")
def bodies(comments) = comments.to_a.map { |c| c.body }.sort.join(" ")
def posts = Post.order(:id).to_a
def titled(posts) = posts.distinct.order(:id).to_a.map { |p| p.title }
def ann = User.find_by!(name: "ann")
def named(name) = Tag.find_by!(name: name)

# The taggings of a post as "tag:place:active".
def taggings_of(post)
  Tagging.where(post_id: post.id).order(:id).to_a.map { |t| "#{Tag.find(t.tag_id).name}:#{t.place}:#{t.active}" }
end

test "the scope of the association between holds, with its order; so do that of the source and its own" do
  seed
  assert_equal ["x x a", "y", "x", ""], posts.map { |p| names(p.active_tags) }
  assert_equal ["a x x", "w", "a x", ""], posts.map { |p| sorted(p.shown_tags) }
  assert_equal ["x x a", "w", "x a", ""], posts.map { |p| names(p.named_tags) }
  assert_equal ["y", "w", "a", ""], posts.map { |p| names(p.placed_tags) }
  assert_equal ["a x y", "w y", "a x", ""], posts.map { |p| sorted(p.once_tags) }
  assert_equal ["x x y", "w y", "a x", ""], posts.map { |p| sorted(p.other_tags) }
  assert_equal [3, 1, 1, 0], posts.map { |p| p.active_tags.count }
  assert_equal [2, 1, 1, 0], posts.map { |p| p.active_tags.distinct.count }
  assert_equal "c1", bodies(ann.best_on)
end

test "includes answers what the readers do, in one statement; one for each record when a scope takes it" do
  seed
  before = statements
  found = Post.order(:id).includes(:active_tags, :shown_tags, :named_tags, :placed_tags, :once_tags).to_a
  assert_equal 6, statements - before
  before = statements
  assert_equal ["x x a", "y", "x", ""], found.map { |p| names(p.active_tags) }
  assert_equal ["a x x", "w", "a x", ""], found.map { |p| sorted(p.shown_tags) }
  assert_equal ["x x a", "w", "x a", ""], found.map { |p| names(p.named_tags) }
  assert_equal ["y", "w", "a", ""], found.map { |p| names(p.placed_tags) }
  assert_equal ["a x y", "w y", "a x", ""], found.map { |p| sorted(p.once_tags) }
  assert_equal [3, 1, 1, 0], found.map { |p| p.active_tags.size }
  assert_equal 0, statements - before
  found = Post.order(:id).includes(:other_tags).to_a
  assert_equal 5, statements - before
  assert_equal ["x x y", "w y", "a x", ""], found.map { |p| sorted(p.other_tags) }
  assert_equal 5, statements - before
end

test "eager_load has each record once, as in Rails" do
  seed
  assert_equal ["a x", "y", "x", ""], Post.eager_load(:active_tags).order(:id).to_a.map { |p| sorted(p.active_tags) }
end

test "joins and where.missing take the scopes; a scope with the record is refused" do
  a = seed
  id = a.id
  assert_equal [id, id, id, id + 1, id + 2], Post.joins(:active_tags).order(:id).ids
  assert_equal [id, id, id, id + 1, id + 2, id + 2], Post.joins(:named_tags).order(:id).ids
  assert_equal [id, id, id + 2], Post.joins(:named_tags).where(tags: { name: "x" }).order(:id).ids
  assert_equal [id, id + 1, id + 2], Post.joins(:placed_tags).order(:id).ids
  assert_equal [id, id + 1, id + 3], Post.where.missing(:shown_tags).order(:id).ids
  assert_equal "joins: the association scope 'other_tags' of Post is instance dependent (the scope block takes an " \
               "argument), and a join has no such record; write the condition in the query",
               assert_raises("ArgumentError") { Post.joins(:other_tags) }
end

test "a through over a through, on either side" do
  seed
  users = User.order(:id)
  assert_equal ["a a x x x y", "w y", ""], users.to_a.map { |u| sorted(u.tags) }
  assert_equal ["x x x a", "y", ""], users.to_a.map { |u| names(u.active_tags) }
  assert_equal ["b b", "", "a c"], users.to_a.map { |u| titles(u.followed_posts) }
  # The way comes through follows and users twice.
  assert_equal ["ann cid cid", "ann", "bob bob cid"], users.to_a.map { |u| sorted(u.followed_further) }
  before = statements
  found = users.includes(:tags, :followed_posts, :followed_further).to_a
  assert_equal 4, statements - before
  assert_equal ["a a x x x y", "w y", ""], found.map { |u| sorted(u.tags) }
  assert_equal ["b b", "", "a c"], found.map { |u| titles(u.followed_posts) }
  assert_equal ["ann cid cid", "ann", "bob bob cid"], found.map { |u| sorted(u.followed_further) }
  assert_equal 4, statements - before
  assert_equal 6, User.joins(:tags).where(name: "ann").count
end

test "source_type: reads one model of a polymorphic source" do
  seed
  users = User.order(:id)
  assert_equal ["a a b", "a", ""], users.to_a.map { |u| titles(u.liked_posts) }
  assert_equal ["a a", "a", ""], users.to_a.map { |u| titles(u.liked_long) }
  assert_equal ["a a b", "a", ""], users.includes(:liked_posts).to_a.map { |u| titles(u.liked_posts) }
  assert_equal ["ann ann bob", "ann", "", ""], posts.map { |p| sorted(p.likers) }
  assert_equal ["ann", "ann", "ann", "bob"], User.joins(:liked_posts).order(:id).pluck_str(:name)
  # The type is asked of the likes: cid's one of a comment leaves him in.
  assert_equal ["cid"], User.where.missing(:liked_posts).pluck_str(:name)
  assert_equal again("likes", "User#liked_posts"), assert_raises("ArgumentError") { User.joins(:liked_posts, :likes) }
end

test "eager_load gives a record of a through once, at any depth and beside includes" do
  a = seed
  assert_equal ["y x x a"], Post.where(id: a.id).preload(:tags).to_a.map { |p| names(p.tags.order(taggings: { place: :desc })) }
  assert_equal [3, 4], [Post.eager_load(:tags).find(a.id).tags.size, Post.includes(:tags).find(a.id).tags.size]
  assert_equal 3, Post.includes(:tags).eager_load(:tags).find(a.id).tags.size
  assert_equal 3, User.eager_load(posts: :tags).order(:id).first!.posts.first!.tags.size
  assert_equal 3, User.eager_load(:posts).includes(posts: :tags).order(:id).first!.posts.first!.tags.size
  assert_equal 4, User.eager_load(:posts).preload(posts: :tags).order(:id).first!.posts.first!.tags.size
  assert_equal 4, User.includes(posts: :tags).order(:id).first!.posts.first!.tags.size
end

# The message for an association of a table that a through brought.
def again(table, through)
  "joins: #{table} is already in the query, on the way of #{through}: leave the join out, conditions may name " \
    "#{table}"
end

test "joins of a through shares no join: the table between has an alias where the query has it" do
  seed
  assert_equal ["a", "b", "c"], titled(Post.joins(:taggings, :tags).where(taggings: { active: false }))
  assert_equal ["a", "b", "c"], titled(Post.joins(:taggings, :shown_tags).where(taggings: { active: false }))
  assert_equal ["a", "c"], titled(Post.joins(:taggings, :tags).where(taggings: { active: false }, tags: { name: "x" }))
  assert_equal [24, 18], [Post.joins(:taggings, :tags).count, Post.joins(:taggings, :shown_tags).count]
  # As in Rails a LEFT OUTER JOIN is shared.
  assert_equal [9, 9], [Post.left_joins(:taggings, :tags).count, Post.left_joins(:tags, :taggings).count]
  assert_equal ["a", "c"], titled(Post.eager_load(:taggings, :tags).where(tags: { name: "x" }))
  assert_equal again("taggings", "Post#tags"), assert_raises("ArgumentError") { Post.joins(:tags, :taggings) }
  # Rails means the first of the two by a name in the scope.
  assert_raises("ArgumentError") { Post.joins(:taggings, :placed_tags) }
  assert_raises("ArgumentError") { Post.joins(:any_tags) }
end

test "a table that a LEFT OUTER JOIN brought is not joined again by a through" do
  a = seed
  # Rails joins the through first, so that its taggings has the name and the
  # left one the alias.
  text = "joins: taggings is already in the query by a LEFT OUTER JOIN, and is on the way of Post#tags, whose join a " \
         "condition on taggings would mean; leave the LEFT OUTER JOIN out"
  assert_equal text, assert_raises("ArgumentError") { Post.left_joins(:taggings).joins(:tags) }
  assert_equal text, assert_raises("ArgumentError") { Post.eager_load(:taggings).joins(:tags) }
  assert_equal text, assert_raises("ArgumentError") { Post.where.missing(:taggings).joins(:tags) }
  assert_equal text.sub("Post#tags", "User#comments_on").gsub("taggings", "posts"),
               assert_raises("ArgumentError") { User.left_joins(:posts).joins(:comments_on) }
  assert_equal ["a"], titled(Post.joins(:taggings).left_joins(:tags).where(taggings: { place: 1 }).where(id: a.id))
end

test "a through and the nested join of the same way: LEFT OUTER JOINs are shared, an INNER JOIN is refused" do
  seed
  nested = { taggings: :tag }
  assert_equal [9, 9], [Post.left_joins(nested).left_joins(:tags).count, Post.left_joins(:tags).left_joins(nested).count]
  assert_equal ["a", "c"], titled(Post.left_joins(nested).left_joins(:tags).where(tags: { name: "x" }))
  assert_equal ["d"], titled(Post.left_joins(nested).where.missing(:tags))
  assert_equal ["d"], titled(Post.where.missing(:tags).left_joins(nested))
  assert_equal ["a", "c"], titled(Post.left_joins(nested).eager_load(:tags).where(tags: { name: "x" }))
  assert_equal ["a", "c"], titled(Post.eager_load(:tags).left_joins(nested).where(tags: { name: "x" }))
  # A through over a through shares its first table alone: a post with n
  # taggings comes n * n times, each user without a post once.
  expected = User.where.missing(:posts).count
  Post.where.not(user_id: nil).to_a.each { |post| expected += [post.taggings.count, 1].max**2 }
  assert_equal expected, User.left_joins(posts: :taggings).left_joins(:tags).count
  # Rails joins both, which repeats the rows of the one.
  assert_equal "joins: comments is already in the query, joined in the same way; leave one of the two out",
               assert_raises("ArgumentError") { User.left_joins(posts: :comments).left_joins(:comments_on) }
  text = "joins: tags is already in the query, joined in the same way; leave one of the two out"
  assert_equal text, assert_raises("ArgumentError") { Post.joins(nested).joins(:tags) }
  assert_equal text, assert_raises("ArgumentError") { Post.joins(nested).where.associated(:tags) }
  # Without the INNER JOIN there would be more rows.
  text = text.sub("one of the two", "the LEFT OUTER JOIN")
  assert_equal text, assert_raises("ArgumentError") { Post.joins(nested).left_joins(:tags) }
  assert_equal text, assert_raises("ArgumentError") { Post.joins(nested).where.missing(:tags) }
  text = text.sub("tags", "taggings")
  assert_equal text, assert_raises("ArgumentError") { Post.left_joins(:tags).joins(nested) }
  assert_equal text, assert_raises("ArgumentError") { Post.eager_load(:tags).joins(:taggings) }
end

test "a scope that unscopes the owner's key, or a condition of the source's scope" do
  a = seed
  assert_equal "a a w x x x y y", sorted(a.every_tag)
  assert_equal "a x x y", sorted(a.any_tags)
  assert_equal "a x x y", sorted(Post.includes(:every_tag).find(a.id).every_tag)
  assert_equal "", sorted(Post.new(title: "n").every_tag)
end

test "includes refuses a scope that unscopes a condition of the association between" do
  a = seed
  assert_equal "a x x y", sorted(a.freed_tags)
  text = "includes: the scope of freed_tags unscopes a condition of the association it goes through, which Rails' " \
         "includes keeps and its reader does not; read freed_tags of each record"
  assert_equal text, assert_raises("ArgumentError") { Post.includes(:freed_tags).to_a }
  assert_equal text, assert_raises("ArgumentError") { Post.eager_load(:freed_tags).to_a }
  assert_equal "x x y", sorted(a.freed_other_tags)
  assert_equal text.gsub("freed_tags", "freed_other_tags"),
               assert_raises("ArgumentError") { Post.includes(:freed_other_tags).to_a }
end

test "a scope on the way that names its table raises where the way has it twice" do
  seed
  ann = User.find_by!(name: "ann")
  assert_equal "bob bob cid", sorted(ann.named_followed)
  text = "through: the way has follows twice, and a scope on it names the table; write its columns alone " \
         "(where(kind: ...), order(weight: :desc))"
  assert_equal text, assert_raises("ArgumentError") { ann.named_further.to_a }
  assert_equal text, assert_raises("ArgumentError") { User.includes(:named_further).to_a }
end

test "the records of a through join no association over the table between again" do
  a = seed
  text = "joins: taggings is already in the query, joined by the through this relation reads: leave the join out, " \
         "conditions and the order may name taggings"
  assert_equal text, assert_raises("ArgumentError") { a.tags.joins(:taggings) }
  assert_equal text, assert_raises("ArgumentError") { a.tags.eager_load(:taggings) }
end

test "the order, the conditions and pluck may name the table between" do
  a = seed
  assert_equal "y x x a", names(a.tags.order(taggings: { place: :desc }))
  assert_equal "y x x a", names(a.tags.order("taggings.place DESC"))
  assert_equal "bob cid bob", names(ann.followed.order(follows: { id: :desc }))
  assert_equal "y", names(a.tags.where(taggings: { active: false }))
  assert_equal "a x x", sorted(a.tags.where.not(taggings: { active: false }))
  assert_equal "x y", sorted(a.tags.where("taggings.place > ?", 2))
  assert_equal [1, 3, 9, 2], a.tags.order("taggings.id").pluck("taggings.place")
  assert_equal "a w", sorted(Tag.where.not(id: a.tags.where(taggings: { place: 2.. })))
  assert_equal 1, a.tags.where(taggings: { place: 9 }).update_all(name: "yy")
  assert_equal ["x", "yy", "a", "w"], Tag.order(:id).pluck_str(:name)
end

test "what is written there gets the values of the scopes, and only their rows are taken away" do
  a = seed
  refute a.named_tags.build(name: "n").hidden
  a.placed_tags.create!(name: "p")
  a.active_tags << named("w")
  assert_equal ["a:1:true", "x:3:true", "y:9:false", "x:2:true", "p:9:false", "w:0:true"], taggings_of(a)
  a.placed_tags.delete(named("w"))
  a.active_tags.delete(named("x"))
  assert_equal ["a:1:true", "y:9:false", "p:9:false", "w:0:true"], taggings_of(a)
  assert_equal [named("y").id, named("p").id], a.placed_tag_ids.sort
  a.placed_tag_ids = [named("y").id, named("x").id]
  a.active_tag_ids = [named("a").id]
  assert_equal ["a:1:true", "y:9:false", "x:9:false"], taggings_of(a)
  # A new post writes its rows when it is saved.
  post = Post.new(title: "e")
  post.placed_tags << named("x")
  post.save!
  assert_equal ["x:9:false"], taggings_of(post)
end

test "a through with source_type: or as: writes the type" do
  seed
  cid = User.find_by!(name: "cid")
  d = Post.find_by!(title: "d")
  cid.liked_posts << d
  d.likers << ann
  assert_equal ["cid", "ann"], names(d.likers.order("likes.id")).split
  cid.liked_post_ids = [Post.find_by!(title: "b").id]
  assert_equal [["Comment", "a"], ["Post", "b"]],
               Like.where(user_id: cid.id).order(:id).to_a.map { |l| [l.likeable_type, Post.find(l.likeable_id).title] }
end

test "a through whose rows between cannot be written is only read: nothing is saved" do
  seed
  user = ann
  nested = "Cannot modify association 'User#tags' because it goes through more than one other association; write " \
           "Post#tags or the rows between"
  many = "Cannot modify association 'User#comments_on' because the source reflection class 'Comment' is associated to " \
         "'Post' via :has_many; write Post#comments or the rows between"
  before = [Tag.count, Comment.count]
  assert_equal nested, assert_raises("ArgumentError") { user.tags.build(name: "n") }
  assert_equal nested, assert_raises("ArgumentError") { user.tags << Tag.new(name: "n") }
  assert_equal nested, assert_raises("ArgumentError") { user.tags.create(name: "n") }
  assert_equal nested, assert_raises("ArgumentError") { user.tags.delete(named("x")) }
  assert_equal many, assert_raises("ArgumentError") { user.comments_on << Comment.new(body: "n") }
  assert_equal many, assert_raises("ArgumentError") { user.comments_on.create!(body: "n") }
  assert_equal many, assert_raises("ArgumentError") { user.comments_on.find_or_create_by(body: "n") }
  assert_equal many, assert_raises("ArgumentError") { user.comments_on.where(body: "c1").delete(Comment.new) }
  assert_equal before, [Tag.count, Comment.count]
  assert_equal "n", user.comments_on.build(body: "n").body
end

Cybertrain::Test.run!
