require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/active_record"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/models_emitter"

# test/habtm.rb on MySQL, against the server CYBERTRAIN_TEST_MYSQL_URL names
# (script/test-mysql runs this program): the original's tests, with its
# snapshot, on the checked-in gen/models files of test/fixtures/gen_habtm,
# whose join tables have no id and are written without a model.
# test/mysql/models.rb says why the fixture-app tests have programs of their
# own.
#
# What differs from the original is the database: the fixture schema's
# tables as hand-written MySQL DDL in MySQL's column types, dropped first.
require_relative "../fixtures/gen_habtm/db/schema"
require_relative "../fixtures/gen_habtm/app/models/application_record"
require_relative "../fixtures/gen_habtm/gen/models/group"
require_relative "../fixtures/gen_habtm/gen/models/post"
require_relative "../fixtures/gen_habtm/gen/models/tag"
require_relative "../fixtures/gen_habtm/gen/models/user"
require_relative "../fixtures/gen_habtm/app/models/group"
require_relative "../fixtures/gen_habtm/app/models/post"
require_relative "../fixtures/gen_habtm/app/models/tag"
require_relative "../fixtures/gen_habtm/app/models/user"

HABTM_FIXTURE = "test/fixtures/gen_habtm"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

TABLE_OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
CREATE_TABLES_SQL =
  "CREATE TABLE users (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE posts (id BIGINT AUTO_INCREMENT PRIMARY KEY, title VARCHAR(255) NOT NULL, user_id BIGINT)#{TABLE_OPTIONS};" \
  "CREATE TABLE tags (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL, hidden TINYINT(1) NOT NULL DEFAULT 0)#{TABLE_OPTIONS};" \
  "CREATE TABLE `groups` (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE posts_tags (post_id BIGINT NOT NULL, tag_id BIGINT NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE friendships (user_id BIGINT NOT NULL, friend_id BIGINT NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE members (user_id BIGINT NOT NULL, group_id BIGINT NOT NULL, level BIGINT NOT NULL DEFAULT 1, created_at DATETIME(6) NOT NULL, updated_at DATETIME(6) NOT NULL)#{TABLE_OPTIONS};"
Cybertrain::DB.connect(URL, size: 1)
# This program's own tables are dropped first, by name, with any table of
# the other test/mysql programs that references one of them
# (test/mysql/support/tables.rb).
OWN_TABLES = %w[users posts tags groups posts_tags friendships members].freeze
Cybertrain::DB.with { |c| MySQLTestTables.drop(c, OWN_TABLES) }
Cybertrain::DB.with { |c| c.exec_script(CREATE_TABLES_SQL) }

def statements = Cybertrain::DB.with { |c| c.statements_run }

def rows(sql) = Cybertrain::DB.with { |c| c.execute(sql) }

# Ann has the posts a (tagged x, y, which is hidden, and a) and b (x twice),
# bob c, which has no tag.
def seed
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM posts_tags; DELETE FROM friendships; DELETE FROM members;") }
  [Post, Tag, Group, User].each { |model| model.delete_all }
  ann = User.create!(name: "ann")
  bob = User.create!(name: "bob")
  User.create!(name: "cid")
  a = Post.create!(title: "a", user_id: ann.id)
  b = Post.create!(title: "b", user_id: ann.id)
  Post.create!(title: "c", user_id: bob.id)
  x = Tag.create!(name: "x")
  a.tags << x
  a.tags << Tag.create!(name: "y", hidden: true)
  a.tags << Tag.new(name: "a")
  b.tags << x
  b.tags << x
  a
end

def names(records) = records.to_a.map { |r| r.name }.join(" ")
def sorted(records) = records.to_a.map { |r| r.name }.sort.join(" ")
def titles(posts) = posts.to_a.map { |p| p.title }.sort.join(" ")
def posts = Post.order(:id).to_a
def users = User.order(:id).to_a
def tagged = posts.map { |p| sorted(p.tags) }
def user(name) = User.find_by!(name: name)
def tag(name) = Tag.find_by!(name: name)

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(HABTM_FIXTURE + "/app/models")
  Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos).each do |path, source|
    next if path == "gen/models/user.rb" || path == "gen/models/post.rb" # their lambdas are lifted first

    Cybertrain::Test.count_assertion
    flunk("fixture stale: #{path}") unless File.read(HABTM_FIXTURE + "/" + path) == source
  end
end

test "the reader joins the join table, from either side" do
  a = seed
  assert_equal "SELECT `tags`.* FROM `tags` INNER JOIN `posts_tags` ON `tags`.`id` = `posts_tags`.`tag_id` " \
               "WHERE `posts_tags`.`post_id` = ?", a.tags.bound_sql__sql
  assert_equal ["a x y", "x x", ""], tagged
  assert_equal ["a b b", "a", "a"], Tag.order(:id).to_a.map { |t| titles(t.posts) }
  assert_equal [3, 2, 0], posts.map { |p| p.tags.count }
  assert_equal [3, 1, 0], posts.map { |p| p.tags.distinct.count }
  assert_equal [tag("x").id, tag("y").id, tag("a").id], a.tag_ids.sort
  assert_equal ["x a", "x x", ""], posts.map { |p| names(p.shown_tags) }
  assert_equal "y", names(a.tags.where(posts_tags: { tag_id: tag("y").id }))
end

test "includes is one more statement and answers the same; joins, missing and eager_load follow it" do
  a = seed
  before = statements
  found = Post.order(:id).includes(:tags, :shown_tags).to_a
  assert_equal 3, statements - before
  assert_equal ["a x y", "x x", ""], found.map { |p| sorted(p.tags) }
  assert_equal ["x a", "x x", ""], found.map { |p| names(p.shown_tags) }
  assert_equal 3, statements - before
  assert_equal ["a", "b", "b"], Post.joins(:tags).where(tags: { name: "x" }).order(:id).pluck_str(:title)
  assert_equal [a.id, a.id, a.id + 1, a.id + 1], Post.joins(:shown_tags).order(:id).ids
  assert_equal ["c"], Post.where.missing(:tags).pluck_str(:title)
  assert_equal ["a x y", "x", ""], Post.eager_load(:tags).order(:id).to_a.map { |p| sorted(p.tags) }
  assert_equal ["ann"] * 5, User.joins(posts: :tags).pluck_str(:name)
end

test "a through goes over it, on either side" do
  seed
  assert_equal ["a x x x y", "", ""], users.map { |u| sorted(u.tags) }
  assert_equal ["a x x x y", "", ""], User.order(:id).includes(:tags).to_a.map { |u| sorted(u.tags) }
  assert_equal ["a a a b b", "a a b b b b", ""], posts.map { |p| titles(p.tagged_posts) }
  assert_equal ["a a a b b", "a a b b b b", ""],
               Post.order(:id).includes(:tagged_posts).to_a.map { |p| titles(p.tagged_posts) }
end

test "a model with itself" do
  seed
  ann = user("ann")
  ann.friends << user("bob")
  ann.friends << user("cid")
  user("bob").friends << ann
  assert_equal ["bob cid", "ann", ""], users.map { |u| sorted(u.friends) }
  assert_equal ["bob cid", "ann", ""], User.order(:id).includes(:friends).to_a.map { |u| sorted(u.friends) }
  assert_equal "joins: users is already in the query (joining a table twice needs aliases, which are not supported; " \
               "use a JOIN clause String)", assert_raises("ArgumentError") { User.joins(:friends) }
end

test "create, delete and tag_ids= write the join table" do
  a = seed
  b = Post.find_by!(title: "b")
  assert_equal "n", b.tags.create!(name: "n").name
  refute b.shown_tags.build(name: "q").hidden
  assert_equal ["a x y", "n x x", ""], tagged
  b.tags.delete(tag("x"))
  assert_equal ["a x y", "n", ""], tagged
  b.tag_ids = [tag("a").id.to_s, "", tag("y").id]
  assert_equal ["a x y", "a y", ""], tagged
  # Those that the scope leaves out stay.
  b.shown_tag_ids = [tag("x").id]
  assert_equal ["a x y", "x y", ""], tagged
  a.tag_ids = []
  assert_equal ["", "x y", ""], tagged
end

test "tag_ids= with an id of no record raises and writes nothing" do
  seed
  b = Post.find_by!(title: "b")
  assert_equal "Couldn't find all Tags with 'id': (0) (found 0 results, but was looking for 1). Couldn't find Tag with " \
               "id 0.", assert_raises("Cybertrain::RecordNotFound") { b.tag_ids = [99_999] }.gsub("99999", "0")
  assert_equal ["a x y", "x x", ""], tagged
end

test "a new record's rows are written when it is saved, and never with the key 0" do
  seed
  post = Post.new(title: "d", tag_ids: [tag("x").id, tag("a").id])
  assert_equal [tag("x").id, tag("a").id], post.tag_ids
  assert_equal 5, rows("SELECT * FROM posts_tags").size
  post.save!
  assert_equal "a x", sorted(post.tags)
  group = User.new
  group.groups << Group.create!(name: "g")
  group.name = "dan"
  group.save!
  assert_equal "g", names(group.groups)
  # A record that is not valid is not saved, and has no row.
  refute group.groups.create(name: "").persisted?
  assert_equal 1, rows("SELECT * FROM members").size
  assert_equal 0, rows("SELECT * FROM posts_tags WHERE post_id = 0 OR tag_id = 0").size
end

test "a scope on the join table: its rows get the value, the table's defaults and the time" do
  seed
  ann = user("ann")
  ann.groups << Group.create!(name: "g")
  ann.led_groups.create!(name: "h")
  assert_equal "h", names(ann.led_groups)
  assert_equal "h g", names(ann.groups.order(members: { level: :desc }))
  found = rows("SELECT * FROM members ORDER BY level")
  assert_equal [1, 9], found.map { |row| Cybertrain::Cast.int(row["level"]) }
  found.each { |row| refute Cybertrain::Cast.str(row["created_at"]) == "" || row["updated_at"].nil? }
  ann.led_groups.delete(Group.find_by!(name: "g"))
  assert_equal "g h", sorted(ann.groups)
  ann.led_groups.delete(Group.find_by!(name: "h"))
  assert_equal "g", sorted(ann.groups)
end

test "destroy deletes the record's own rows first; one that is kept keeps them, and so does delete_all" do
  a = seed
  tag("x").destroy
  assert_equal ["a y", "", ""], tagged
  a.destroy
  assert_equal 0, rows("SELECT * FROM posts_tags").size
  kept = User.create!(name: "kept")
  kept.friends << user("ann")
  user("ann").friends << kept
  refute kept.destroy
  assert_equal "ann", names(kept.friends)
  # The other's row stays, as in Rails: that is another user's friend.
  user("ann").destroy
  assert_equal 1, rows("SELECT * FROM friendships").size
  User.where(name: "kept").delete_all
  assert_equal 1, rows("SELECT * FROM friendships").size
end

test "destroy that fails puts the rows back" do
  a = seed
  assert_raises("RuntimeError") do
    Cybertrain::DB.transaction do |_c|
      a.destroy
      raise "stop"
    end
  end
  assert_equal ["a x y", "x x", ""], tagged
end

# The message gen gives for the fixture with this line in Post.
def refused(line)
  file = "app/models/post.rb"
  infos = Array.new(0) { Cybertrain::Gen::ModelInfo.empty("", "", Array.new(0) { "" }) }
  message = assert_raises("ModelScan::Error") do
    scanned = Cybertrain::Gen::ModelScan.scan_source(file, "class Post\n  #{line}\nend\n")
    infos << scanned unless scanned.nil?
    Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  end
  assert message.start_with?("app/models/post.rb:2: has_and_belongs_to_many ")
  message.sub("app/models/post.rb:2: has_and_belongs_to_many ", "")
end

test "what gen cannot follow is refused with the line and what to write" do
  assert_equal ":things: no table for the model Thing; set class_name:", refused("has_and_belongs_to_many :things")
  assert_equal ":groups: no table groups_posts in db/schema.rb: create it with t.references and id: false, or set " \
               "join_table:", refused("has_and_belongs_to_many :groups")
  assert_equal ":groups: table members has no column post_id; set foreign_key:",
               refused("has_and_belongs_to_many :groups, join_table: :members")
  assert_equal ":marks: table posts_tags has no column label_id; set association_foreign_key:",
               refused("has_and_belongs_to_many :marks, class_name: \"Tag\", association_foreign_key: :label_id")
  assert_equal ":posts: both keys are posts_tags.post_id; set association_foreign_key: to the column of the other Post",
               refused("has_and_belongs_to_many :posts, join_table: :posts_tags")
  assert_equal ":title: the reader title is taken (a column, another association, a Cybertrain::Model method or a Ruby " \
               "keyword); rename the association and set class_name:",
               refused("has_and_belongs_to_many :title, class_name: \"Tag\"")
  assert_equal ":tags: dependent: is not supported: the rows of the join table go with the record; remove it",
               refused("has_and_belongs_to_many :tags, dependent: :destroy")
  assert_equal ":tags: after_add: is not supported: write has_many :tags, through: a model of the join table, with a " \
               "callback there", refused("has_and_belongs_to_many :tags, after_add: :note")
  assert_equal ":tags: unknown option primary_key: (has_and_belongs_to_many takes class_name:, join_table:, " \
               "foreign_key:, association_foreign_key:, autosave:, validate:)", refused("has_and_belongs_to_many :tags, primary_key: :title")
end

test "the default name of the join table is Rails'" do
  names = [["posts", "tags"], ["tags", "posts"], ["music_records", "music_artists"], ["a_b_ones", "a_b_twos"],
           ["users", "user_groups"]]
  assert_equal ["posts_tags", "posts_tags", "music_artists_records", "a_b_ones_twos", "user_groups_users"],
               names.map { |one, other| Cybertrain::Gen::ModelValidation.join_table_name(one, other) }
end

Cybertrain::Test.run!
