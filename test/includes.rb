require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/encryptor"
require_relative "support/schema_tables"

# includes / preload (docs/design.md D47) on the compiled fixture models, loaded
# as test/gen_models_compiles.rb loads them: Post has_many :comments,
# Comment belongs_to :post. Every claim about queries is a delta of
# Connection#statements_run. test/associations.rb covers has_one and a
# nullable belongs_to in the generated shape. SQLite is FFI, so the snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_app/db/schema"
require_relative "fixtures/gen_app/gen/models/comment"
require_relative "fixtures/gen_app/gen/models/post"
require_relative "fixtures/gen_app/gen/concerns/models/concerns/visible"
require_relative "fixtures/gen_app/app/models/comment"
require_relative "fixtures/gen_app/app/models/post"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def statements = Cybertrain::DB.with { |c| c.statements_run }

def comment_on(post, body)
  Comment.create(post_id: post.id, seen_on: "2026-10-05", commenter: "ann", body: body)
end

# Three posts: "A" with comments a1 and a2, "B" with b1, "C" with none.
def seed_posts
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM comments; DELETE FROM posts;") }
  a = Post.create(title: "A")
  b = Post.create(title: "B")
  Post.create(title: "C")
  comment_on(a, "a1")
  comment_on(a, "a2")
  comment_on(b, "b1")
  nil
end

test "statements_run counts every statement the connection runs" do
  before = statements
  Post.count
  Post.where(id: 1).to_a
  assert_equal 2, statements - before
end

test "Post.includes(:comments).to_a is two statements; size, first, last, each and to_a then run none" do
  seed_posts
  before = statements
  posts = Post.order(id: :asc).includes(:comments).to_a
  assert_equal 2, statements - before
  assert_equal ["A", "B", "C"], posts.map { |p| p.title }
  sizes = posts.map { |p| p.comments.size }
  firsts = posts.map { |p| p.comments.first.nil? ? "-" : p.comments.first.body }
  lasts = posts.map { |p| p.comments.last.nil? ? "-" : p.comments.last.body }
  bodies = Array.new(0) { "" }
  posts[0].comments.each { |c| bodies << c.body }
  empties = posts.map { |p| p.comments.empty? }
  arrays = posts.map { |p| p.comments.to_a.size }
  assert_equal 2, statements - before
  assert_equal [2, 1, 0], sizes
  assert_equal ["a1", "b1", "-"], firsts
  assert_equal ["a2", "b1", "-"], lasts
  assert_equal ["a1", "a2"], bodies
  assert_equal [false, false, true], empties
  assert_equal [2, 1, 0], arrays
end

test "preload is includes under another name; the class and relation both answer it" do
  seed_posts
  before = statements
  posts = Post.preload(:comments).to_a
  assert_equal 2, statements - before
  assert_equal 3, posts.map { |p| p.comments.size }.sum
  assert_equal 2, statements - before
  posts = Post.where(title: "A").preload(:comments).to_a
  assert_equal [2], posts.map { |p| p.comments.size }
  assert_equal 4, statements - before
end

test "count on a preloaded association runs SQL" do
  seed_posts
  post = Post.where(title: "A").includes(:comments).to_a[0]
  before = statements
  assert_equal 2, post.comments.count
  assert_equal 1, statements - before
  assert post.comments.exists?
  assert_equal 2, statements - before
end

test "a chain method on a preloaded association drops the preload and queries" do
  seed_posts
  post = Post.where(title: "A").includes(:comments).to_a[0]
  before = statements
  assert_equal ["a2"], post.comments.where(body: "a2").to_a.map { |c| c.body }
  assert_equal 1, statements - before
  assert_equal ["a2", "a1"], post.comments.order(id: :desc).to_a.map { |c| c.body }
  assert_equal 2, statements - before
  assert_equal 1, post.comments.limit(1).size
  assert_equal 3, statements - before
  # The record's own cache stays: the next plain read is from memory.
  assert_equal 2, post.comments.size
  assert_equal 3, statements - before
end

test "Comment.includes(:post) fills each comment's parent; a missing post answers nil without a query" do
  seed_posts
  orphan_post = Post.create(title: "Gone")
  orphan = comment_on(orphan_post, "orphan")
  pid = orphan_post.id
  Cybertrain::DB.with do |c|
    c.exec_script("PRAGMA foreign_keys=OFF")
    c.execute("DELETE FROM posts WHERE id = ?", [pid])
    c.exec_script("PRAGMA foreign_keys=ON")
  end
  before = statements
  comments = Comment.order(id: :asc).includes(:post).to_a
  assert_equal 2, statements - before
  titles = comments.map { |c| c.post.nil? ? "nil" : c.post.title }
  assert_equal ["A", "A", "B", "nil"], titles
  assert_equal 2, statements - before
  assert_equal orphan.id, comments[3].id
  # A reassigned key is not answered from the preload.
  comments[0].post_id = comments[2].post_id
  assert_equal "B", comments[0].post.title
  assert_equal 3, statements - before
end

test "includes of an unknown association raises ArgumentError" do
  assert_equal "unknown association nothing for Post", assert_raises("ArgumentError") { Post.includes(:nothing) }
  assert_equal "unknown association comments for Comment",
               assert_raises("ArgumentError") { Comment.where(id: 1).preload(:comments) }
end

test "includes with no names, or a name twice, changes nothing" do
  seed_posts
  before = statements
  assert_equal 3, Post.includes.to_a.size
  assert_equal 1, statements - before
  posts = Post.includes(:comments, :comments).to_a
  assert_equal 3, statements - before
  assert_equal 3, posts.map { |p| p.comments.size }.sum
  assert_equal 3, statements - before
end

test "an empty result runs only its own statement" do
  seed_posts
  before = statements
  assert_equal 0, Post.where(id: -1).includes(:comments).to_a.size
  assert_equal 1, statements - before
end

test "includes leaves the other readers alone" do
  seed_posts
  before = statements
  assert_equal 3, Post.includes(:comments).count
  assert_equal ["A"], Post.includes(:comments).where(title: "A").pluck_str(:title)
  assert_equal 2, statements - before
end

# Each loads its record and the comments in two statements; reading the
# comments then runs none.
test "first, last, find, find_by and find_by! preload for the record they load" do
  seed_posts
  id = Post.where(title: "A").first.id
  before = statements
  first = Post.includes(:comments).order(id: :asc).first
  assert_equal 2, statements - before
  last = Post.includes(:comments).last
  assert_equal 4, statements - before
  windowed = Post.includes(:comments).order(id: :asc).limit(2).last
  assert_equal 6, statements - before
  found = Post.includes(:comments).find(id)
  assert_equal 8, statements - before
  by = Post.preload(:comments).find_by(title: "B")
  assert_equal 10, statements - before
  by_bang = Post.includes(:comments).find_by!(title: "A")
  assert_equal 12, statements - before
  comment = Comment.includes(:post).find_by(body: "a2")
  assert_equal 14, statements - before
  assert_equal [2, 0, 1, 2, 1, 2], [first, last, windowed, found, by, by_bang].map { |post| post.comments.size }
  assert_equal ["a1", "a2"], found.comments.to_a.map { |c| c.body }
  assert_equal "A", comment.post.title
  assert_equal 14, statements - before
end

test "a reader that finds no record, or has no includes, runs its own statement alone" do
  seed_posts
  before = statements
  assert Post.includes(:comments).find_by(title: "none").nil?
  assert Post.includes(:comments).where(title: "none").last.nil?
  assert_raises("Cybertrain::RecordNotFound") { Post.includes(:comments).find(-1) }
  assert_equal 3, statements - before
  assert_equal "A", Post.order(id: :asc).first.title
  assert_equal 4, statements - before
end

test "find_or_create_by and find_or_initialize_by preload for the record they find" do
  seed_posts
  before = statements
  found = Post.includes(:comments).find_or_create_by(title: "A")
  other = Post.includes(:comments).find_or_initialize_by(title: "B")
  assert_equal 4, statements - before
  assert_equal [2, 1], [found.comments.size, other.comments.size]
  assert_equal 4, statements - before
end

test "find_each preloads batch by batch" do
  seed_posts
  sizes = Array.new(0) { 0 }
  before = statements
  Post.includes(:comments).find_each(batch: 2) { |post| sizes << post.comments.size }
  assert_equal [2, 1, 0], sizes
  assert_equal 4, statements - before
end

test "first and last of a preloaded association run nothing more" do
  seed_posts
  post = Post.where(title: "A").includes(:comments).first
  before = statements
  assert_equal "a1", post.comments.first.body
  assert_equal "a2", post.comments.last.body
  assert_equal 0, statements - before
end

test "read_association(:comments) on a preloaded post answers the Array without a statement" do
  seed_posts
  post = Post.where(title: "A").includes(:comments).to_a[0]
  before = statements
  found = post.read_association(:comments)
  assert_equal 0, statements - before
  assert_equal ["a1", "a2"], found.map { |c| c.body }
end

test "reload drops the preloaded comments" do
  seed_posts
  post = Post.where(title: "A").includes(:comments).to_a[0]
  comment_on(post, "a3")
  assert_equal 2, post.comments.size
  post.reload
  before = statements
  assert_equal 3, post.comments.size
  assert_equal 1, statements - before
end

test "the Array to_a hands out from a preload is a copy: mutating it leaves the association alone" do
  seed_posts
  post = Post.where(title: "A").includes(:comments).to_a[0]
  before = statements
  list = post.comments.to_a
  list.reverse!
  list << list[0]
  list.delete_if { |c| c.body == "a1" }
  assert_equal 2, post.comments.size
  assert_equal ["a1", "a2"], post.comments.to_a.map { |c| c.body }
  assert_equal 0, statements - before
end

test "preloaded first and last are the queried ones: children come in id order" do
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM comments; DELETE FROM posts;") }
  post = Post.create(title: "Ordered")
  pid = post.id
  # Ids inserted out of order, and an index under which SQLite would hand
  # the rows back by commenter descending (ids 3, 2, 1) rather than by id.
  Cybertrain::DB.with do |c|
    c.exec_script("CREATE INDEX IF NOT EXISTS comments_post_commenter ON comments (post_id, commenter DESC)")
    c.execute("INSERT INTO comments (id, post_id, commenter, body, extras, seen_on, due_on, created_at, updated_at) " \
              "VALUES (3, ?, 'z', 'three', '{}', '2026-10-05', '2026-10-05', '2026-10-05 09:00:00', '2026-10-05 09:00:00')", [pid])
    c.execute("INSERT INTO comments (id, post_id, commenter, body, extras, seen_on, due_on, created_at, updated_at) " \
              "VALUES (1, ?, 'x', 'one', '{}', '2026-10-05', '2026-10-05', '2026-10-05 09:00:00', '2026-10-05 09:00:00')", [pid])
    c.execute("INSERT INTO comments (id, post_id, commenter, body, extras, seen_on, due_on, created_at, updated_at) " \
              "VALUES (2, ?, 'y', 'two', '{}', '2026-10-05', '2026-10-05', '2026-10-05 09:00:00', '2026-10-05 09:00:00')", [pid])
  end
  queried = Post.find(pid)
  preloaded = Post.where(id: pid).includes(:comments).to_a[0]
  assert_equal queried.comments.first.body, preloaded.comments.first.body
  assert_equal queried.comments.last.body, preloaded.comments.last.body
  assert_equal ["one", "two", "three"], preloaded.comments.to_a.map { |c| c.body }
  Cybertrain::DB.with { |c| c.exec_script("DROP INDEX comments_post_commenter") }
end

Cybertrain::Test.run!
