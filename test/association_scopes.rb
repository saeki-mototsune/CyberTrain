require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/active_record"
require "cybertrain/schema"
require_relative "support/schema_tables"

# The scope of an association (`has_many :latest, -> { order(id: :desc) }`)
# in each place that reads or writes it. A reader that dropped it would show
# rows that must stay hidden. The answers are Rails 8.0.2's on the same
# models (test/fixtures/gen_association_scopes), but for what a test says
# otherwise. SQLite is FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- it loads gen_association_scopes, whose classes other tests define too (D143)
require_relative "fixtures/gen_association_scopes/db/schema"
require_relative "fixtures/gen_association_scopes/app/models/application_record"
require_relative "fixtures/gen_association_scopes/gen/models/comment"
require_relative "fixtures/gen_association_scopes/gen/models/post"
require_relative "fixtures/gen_association_scopes/gen/models/review"
require_relative "fixtures/gen_association_scopes/gen/models/user"
require_relative "fixtures/gen_association_scopes/gen/concerns/models/concerns/commented"
require_relative "fixtures/gen_association_scopes/app/models/comment"
require_relative "fixtures/gen_association_scopes/app/models/post"
require_relative "fixtures/gen_association_scopes/app/models/review"
require_relative "fixtures/gen_association_scopes/app/models/user"
require_relative "fixtures/gen_association_scopes/gen/concerns"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def statements = Cybertrain::DB.with { |c| c.statements_run }

def bodies(comments) = comments.to_a.map { |c| c.body }

def sorted(comments) = bodies(comments).sort

# Post a of ann (the least stars that are good to it: 2) has c1, c3, c5, c6;
# post b of bob, who is not active (5), has c2 and c4; post c has none.
def seed
  Review.delete_all
  Comment.delete_all
  Post.delete_all
  User.delete_all
  ann = User.create!(name: "ann")
  bob = User.create!(name: "bob", active: false)
  a = Post.create!(title: "a", user_id: ann.id, least: 2)
  b = Post.create!(title: "b", user_id: bob.id, least: 5)
  Post.create!(title: "c")
  comment(a, ann, "c1", 0, "hidden")
  comment(b, ann, "c2", 1, "shown")
  comment(a, bob, "c3", 2, "shown")
  comment(b, bob, "c4", 5, "shown")
  comment(a, ann, "c5", 5, "shown")
  comment(a, ann, "c6", 4, "hidden")
  a
end

def comment(post, user, body, stars, status)
  Comment.create!(post_id: post.id, user_id: user.id, body: body, stars: stars, status: status)
end

def posts = Post.order(:id).to_a

def titled(title) = Post.find_by!(title: title)

test "the reader has the scope, whatever its lambda is made of" do
  seed
  assert_equal [["c6", "c5", "c3", "c1"], ["c4", "c2"], []], posts.map { |p| bodies(p.latest) }
  assert_equal [["c3", "c5"], ["c2", "c4"], []], posts.map { |p| sorted(p.shown) }
  assert_equal [["c5"], ["c4"], []], posts.map { |p| bodies(p.best) }
  assert_equal [["c1", "c3"], ["c2", "c4"], []], posts.map { |p| bodies(p.first_two) }
  assert_equal [["c1", "c5", "c6"], ["c2"], []], posts.map { |p| sorted(p.by_active) }
  assert_equal [["c3", "c5", "c6"], ["c4"], []], posts.map { |p| sorted(p.kept_comments) }
  assert_equal [["c1", "c6"], [], []], posts.map { |p| sorted(p.hidden) }
end

test "an or in a scope stays within the owner's records" do
  seed
  assert_equal [["c1", "c5"], ["c4"], []], posts.map { |p| sorted(p.either) }
  assert_equal [["c1", "c5"], ["c4"], []], Post.order(:id).includes(:either).to_a.map { |p| sorted(p.either) }
end

test "a scope that takes the record is given it, one query for each in includes" do
  seed
  assert_equal [["c3", "c5", "c6"], ["c4"], []], posts.map { |p| sorted(p.good) }
  before = statements
  found = Post.order(:id).includes(good: :user).to_a
  assert_equal 5, statements - before
  before = statements
  assert_equal [["bob", "ann", "ann"], ["bob"], []], found.map { |p| p.good.to_a.map { |c| c.user&.name.to_s } }
  assert_equal 0, statements - before
  message = "joins: the association scope 'good' of Post is instance dependent (the scope block takes an argument), " \
            "and a join has no such record; write the condition in the query"
  assert_equal message, assert_raises("ArgumentError") { Post.joins(:good).to_a }
  assert_equal message, assert_raises("ArgumentError") { Post.eager_load(:good).to_a }
end

test "count, exists?, size, ids and what is chained have it too" do
  a = seed
  assert_equal [1, 1, 0], posts.map { |p| p.best.count }
  assert_equal [true, true, false], posts.map { |p| p.best.exists? }
  assert_equal 2, a.shown.size
  assert_equal [2, 2], [a.first_two.count, a.first_two.size]
  assert_equal bodies(a.best), a.best_ids.map { |id| Comment.find(id).body }
  assert_equal [], bodies(a.best.where(body: "c3"))
  assert_equal ["c6", "c1"], [a.latest.first.body, a.latest.last.body]
  assert_equal ["c1", "c3", "c5", "c6"], bodies(a.latest.reorder(:body))
  assert_raises("Cybertrain::RecordNotFound") { a.best.find(Comment.find_by!(body: "c3").id) }
  assert_equal ["c5"], bodies(Comment.where(stars: 5).merge(a.latest))
  assert_equal 1, Comment.where(id: a.best).count
end

test "includes loads the records of the scope alone, each owner's in its order" do
  seed
  before = statements
  found = Post.order(:id).includes(:latest, :shown, :best, :by_active, :kept_comments).to_a
  assert_equal 6, statements - before
  before = statements
  assert_equal [["c6", "c5", "c3", "c1"], ["c4", "c2"], []], found.map { |p| bodies(p.latest) }
  assert_equal [["c3", "c5"], ["c2", "c4"], []], found.map { |p| bodies(p.shown) }
  assert_equal [1, 1, 0], found.map { |p| p.best.size }
  assert_equal [["c1", "c5", "c6"], ["c2"], []], found.map { |p| bodies(p.by_active) }
  assert_equal [3, 1, 0], found.map { |p| p.kept_comments.size }
  assert_equal 0, statements - before
  users = User.order(:id).includes(posts: :best).to_a
  assert_equal [["c5"], ["c4"]], users.map { |u| u.posts.to_a.flat_map { |p| bodies(p.best) } }
end

test "a scope with includes, joins and distinct" do
  a = seed
  before = statements
  assert_equal ["ann", "bob", "ann", "ann"], a.with_users.to_a.map { |c| c.user&.name.to_s }
  assert_equal 2, statements - before
  assert_equal [["a"], ["b"]], User.order(:id).to_a.map { |u| u.starred_posts.to_a.map { |p| p.title } }
  users = User.order(:id).includes(:starred_posts).to_a
  assert_equal [["a"], ["b"]], users.map { |u| u.starred_posts.to_a.map { |p| p.title } }
  assert_equal [1, 1], User.order(:id).to_a.map { |u| u.starred_posts.count }
end

test "a limit in the scope is not loaded for several records at once" do
  seed
  # Rails takes the limit over all the owners' records and leaves some out.
  assert_equal "includes: the scope of first_two has a limit or an offset, which one query for several records would " \
               "count over all of them; read first_two of each record",
               assert_raises("ArgumentError") { Post.includes(:first_two).to_a }
end

test "has_one reads the first of the scope, alone and in includes" do
  seed
  assert_equal ["c5", "c4", nil], posts.map { |p| p.top&.body }
  assert_equal ["c5", "c4", nil], Post.order(:id).includes(:top).to_a.map { |p| p.top&.body }
  assert_equal ["c1", nil, nil], posts.map { |p| p.hidden_one&.body }
end

test "belongs_to finds no parent outside the scope" do
  seed
  assert_equal ["ann", nil, nil], posts.map { |p| p.active_user&.name }
  assert_equal ["ann", nil, nil], Post.order(:id).includes(:active_user).to_a.map { |p| p.active_user&.name }
  assert_equal ["a"], Post.joins(:active_user).pluck_str(:title)
  assert_equal ["b", "c"], Post.where.missing(:active_user).order(:id).pluck_str(:title)
end

test "a join has the conditions of the scope in its ON" do
  seed
  assert_equal ["a", "b"], Post.joins(:best).order(:id).pluck_str(:title)
  assert_equal ["a", "a", "b", "b", "c"], Post.left_joins(:shown).order(:title).pluck_str(:title)
  assert_equal ["c"], Post.where.missing(:best).order(:id).pluck_str(:title)
  assert_equal ["a", "b"], Post.where.associated(:best).order(:id).pluck_str(:title)
  assert_equal ["a"], Post.joins(:best).where(best: { body: "c5" }).pluck_str(:title)
  assert_equal ["ann", "bob"], User.joins(posts: :best).order(:id).pluck_str(:name)
  assert_equal ["a", "b", "c"], Post.eager_load(:best).order(:id).to_a.map { |p| p.title }
  # An order alone is no condition: the join is that of the plain one.
  assert_equal 6, Post.joins(:latest).joins(:comments).count
  assert_equal "joins: comments is already in the query (joining a table twice needs aliases, which are not " \
               "supported; use a JOIN clause String)",
               assert_raises("ArgumentError") { Post.joins(:best).joins(:comments).to_a }
  assert_equal "joins: the scope of Post#by_active joins other tables, which the ON of its own join cannot; write " \
               "those joins and conditions in the query",
               assert_raises("ArgumentError") { Post.joins(:by_active).to_a }
end

test "a value in the scope of a join is quoted" do
  seed
  assert_equal "SELECT `posts`.* FROM `posts` INNER JOIN `comments` ON /*Post#quoted*/ `comments`.`post_id` = " \
               "`posts`.`id` AND `comments`.`body` = 'it''s a ?'", Post.joins(:quoted).to_sql
  Comment.create!(post_id: titled("c").id, body: "it's a ?")
  assert_equal ["c"], Post.joins(:quoted).where(title: "c").pluck_str(:title)
end

test "build and create start with the values of the scope, << does not" do
  a = seed
  made = a.best.build(body: "new")
  assert_equal [a.id, 5, "shown"], [made.post_id, made.stars, made.status]
  made = a.best.create!(body: "new", stars: 3)
  assert_equal [a.id, 3, "shown"], [made.post_id, made.stars, made.status]
  made = a.best.where(stars: 1).build
  assert_equal [1, "shown"], [made.stars, made.status]
  pushed = Comment.new(body: "pushed", stars: 1)
  a.best << pushed
  assert_equal [a.id, 1, "hidden"], [pushed.post_id, pushed.stars, pushed.status]
  made = a.best.find_or_create_by!(body: "found")
  assert_equal [a.id, 5, "shown"], [made.post_id, made.stars, made.status]
end

test "nested attributes write within the scope" do
  a = seed
  a.update!(best_attributes: [{ body: "nested" }])
  made = Comment.find_by!(body: "nested")
  assert_equal [a.id, 5, "shown"], [made.post_id, made.stars, made.status]
  made = Post.create!(title: "d", best_attributes: [{ body: "second", stars: 3 }]).comments.first!
  assert_equal [3, "shown"], [made.stars, made.status]
  outside = Comment.find_by!(body: "c3").id
  assert_raises("Cybertrain::RecordNotFound") { a.update(best_attributes: [{ id: outside, body: "x" }]) }
end

# Rails with automatic_scope_inversing, the default since load_defaults 7.0.
test "an association with a scope finds its inverse" do
  a = seed
  assert a.latest.first!.post.equal?(a)
  assert a.shown.first!.post.equal?(a)
  assert Post.includes(:latest).find(a.id).then { |post| post.latest.first!.post.equal?(post) }
end

test "a scope that unscopes the owner's key reads the records of others; includes those with the key" do
  a = seed
  assert_equal %w[c1 c2 c3 c5 c6], sorted(a.here_or_by)
  assert_equal [5, 5, 1], [a.here_or_by.count, a.here_or_by.size, a.here_or_by.where(body: "c2").count]
  assert_equal ["c1 c2 c3 c5 c6", "c2 c3 c4", ""], posts.map { |post| sorted(post.here_or_by).join(" ") }
  assert_equal ["c1 c3 c5 c6", "c2 c4", ""],
               Post.order(:id).includes(:here_or_by).to_a.map { |post| sorted(post.here_or_by).join(" ") }
  assert_equal [], bodies(Post.new(title: "n").here_or_by)
  assert_equal a.id, a.here_or_by.create!(body: "c8").post_id
end

test "a required belongs_to with a scope asks for a parent that the scope shows, when the key changes" do
  seed
  ann = User.find_by!(name: "ann")
  bob = User.find_by!(name: "bob")
  hidden = Review.new(user_id: bob.id)
  assert_equal [false, ["User must exist"]], [hidden.save, hidden.errors.full_messages]
  assert_equal ["User must exist"], Review.new(user_id: 99).tap { |review| review.valid? }.errors.full_messages
  assert Review.new(user: bob).valid?
  review = Review.create!(user_id: ann.id, post_id: posts.last.id)
  ann.update!(active: false)
  assert Review.find(review.id).update(body: "kept")
  refute Review.find(review.id).update(user_id: bob.id)
end

test "dependent: takes the records of the scope, and delete one of them" do
  a = seed
  comment(a, User.first!, "c7", 0, "hidden")
  a.best.delete(Comment.find_by!(body: "c3"))
  assert_equal a.id, Comment.find_by!(body: "c3").post_id
  a.best.delete(Comment.find_by!(body: "c5"))
  assert_nil Comment.find_by!(body: "c5").post_id
  # Rails destroys the record it is given, also one the scope hides.
  review = Review.create!(user_id: User.first!.id, post_id: a.id, body: "rude")
  a.kind_reviews.delete(review)
  assert_equal 0, Review.count
  assert a.destroy
  # c3 and c6 were kept_comments; hidden let go of c1 and c7.
  assert_equal [["c1", nil], ["c2", 2], ["c4", 2], ["c5", nil], ["c7", nil]],
               Comment.order(:id).to_a.map { |c| [c.body, c.post_id.nil? ? nil : 2] }
end

test "dependent: destroys what includes loaded when the scope unscopes the owner's key" do
  a = seed
  ann = User.first!
  2.times { |i| Review.create!(user_id: ann.id, post_id: posts[i].id, body: "rude") }
  assert Post.includes(:rude_reviews).find(a.id).destroy
  assert_equal [posts[0].id], Review.all.to_a.map { |review| review.post_id }
  assert posts[1].destroy
  assert_equal 0, Review.count
end

test "a counter_cache: counts all of the owner's records" do
  a = seed
  assert_equal [4, 1], [Post.find(a.id).comments_count, Post.find(a.id).best.size]
end

Cybertrain::Test.run!
