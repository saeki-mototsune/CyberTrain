require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# touch, belongs_to touch:, after_touch, the counters, toggle!,
# update_attribute, update_column and save(validate: false)
# (docs/design.md D146), on the checked-in gen/models files of
# test/fixtures/gen_touch. SQLite is FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).
TOUCH_LOG = Array.new(0) { "" }

require_relative "fixtures/gen_touch/db/schema"
require_relative "fixtures/gen_touch/gen/models/blog"
require_relative "fixtures/gen_touch/gen/models/comment"
require_relative "fixtures/gen_touch/gen/models/post"
require_relative "fixtures/gen_touch/gen/models/tag"
require_relative "fixtures/gen_touch/app/models/blog"
require_relative "fixtures/gen_touch/app/models/comment"
require_relative "fixtures/gen_touch/app/models/post"
require_relative "fixtures/gen_touch/app/models/tag"

TOUCH_FIXTURE = "test/fixtures/gen_touch"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def at(hour)
  Time.utc(2026, 1, 1, hour, 0, 0)
end

def stamp(time)
  time.nil? ? "nil" : time.utc.strftime("%H:%M")
end

# A blog with one post, saved at 09:00; the log cleared. The generated
# after_touch that touches the parent is declared before the model file's
# own, so the parent's log line comes first (Rails declares it at the
# belongs_to line, above the model's after_touch, with the same effect).
def blog_and_post
  travel_to(at(9))
  blog = Blog.new(name: "b")
  blog.save!
  post = Post.new(blog_id: blog.id, title: "t")
  post.save!
  TOUCH_LOG.clear
  [Blog.find(blog.id), Post.find(post.id)]
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(TOUCH_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{TOUCH_FIXTURE}/#{path}"), source }
  assert_equal 4, outputs.size
end

test "touch sets updated_at and named columns, runs after_touch, skips validation and save callbacks" do
  blog, post = blog_and_post
  travel_to(at(10))
  post.title = ""
  assert post.touch
  assert_equal "10:00", stamp(post.updated_at)
  assert_equal "10:00", stamp(Post.find(post.id).updated_at)
  assert_equal "t", Post.find(post.id).title
  assert_equal ["blog #{blog.id} touched", "post #{post.id} touched"], TOUCH_LOG
  travel_to(at(11))
  post.touch(:last_comment_at, time: at(8))
  found = Post.find(post.id)
  assert_equal ["08:00", "08:00"], [stamp(found.updated_at), stamp(found.last_comment_at)]
  assert_equal "11:00", stamp(Blog.find(blog.id).updated_at)
  travel_back
end

test "touch refuses a new record and a name that is no column; nothing to write writes nothing" do
  msg = assert_raises("ArgumentError") { Post.new(title: "x").touch }
  assert_equal "touch: Post is not saved (cannot touch a new or destroyed record)", msg
  _blog, post = blog_and_post
  assert_includes assert_raises("ArgumentError") { post.touch(:nope) }, "\"nope\" is not a column of Post"
  tag = Tag.new(name: "x")
  tag.save!
  assert tag.touch
  travel_back
end

test "saving or destroying a comment touches its post's updated_at and last_comment_at, and so the blog" do
  blog, post = blog_and_post
  travel_to(at(12))
  comment = Comment.new(post_id: post.id, body: "hi")
  comment.save!
  found = Post.find(post.id)
  assert_equal ["12:00", "12:00"], [stamp(found.updated_at), stamp(found.last_comment_at)]
  assert_equal "12:00", stamp(Blog.find(blog.id).updated_at)
  assert_equal ["blog #{blog.id} touched", "post #{post.id} touched"], TOUCH_LOG
  TOUCH_LOG.clear
  travel_to(at(13))
  comment.destroy
  assert_equal "13:00", stamp(Post.find(post.id).last_comment_at)
  assert_equal ["blog #{blog.id} touched", "post #{post.id} touched"], TOUCH_LOG
  travel_back
end

test "moving a comment to another post touches both" do
  blog, post = blog_and_post
  other = Post.new(blog_id: blog.id, title: "o")
  other.save!
  comment = Comment.new(post_id: post.id, body: "hi")
  comment.save!
  TOUCH_LOG.clear
  travel_to(at(14))
  comment.post_id = other.id
  comment.save!
  assert_equal "14:00", stamp(Post.find(post.id).last_comment_at)
  assert_equal "14:00", stamp(Post.find(other.id).last_comment_at)
  assert_equal 4, TOUCH_LOG.size
  travel_back
end

test "increment! and decrement! add in the database atomically and leave no change" do
  _blog, post = blog_and_post
  stale = Post.find(post.id)
  post.increment!(:views)
  stale.increment!(:views, 5)
  assert_equal 6, Post.find(post.id).views
  assert_equal 1, post.views
  refute post.views_changed?
  post.decrement!(:views, 2)
  assert_equal 4, Post.find(post.id).views
  post.increment!(:likes)
  assert_equal 1, Post.find(post.id).likes
  assert_equal [], TOUCH_LOG
  assert_includes assert_raises("ArgumentError") { Post.new(title: "x").increment!(:views) }, "is not saved"
  travel_back
end

test "increment! with touch: writes updated_at (and a named column) in the same UPDATE and runs after_touch" do
  blog, post = blog_and_post
  travel_to(at(15))
  post.increment!(:views, touch: true)
  assert_equal "15:00", stamp(Post.find(post.id).updated_at)
  travel_to(at(16))
  post.increment!(:views, touch: :last_comment_at)
  found = Post.find(post.id)
  assert_equal ["16:00", "16:00", 2], [stamp(found.updated_at), stamp(found.last_comment_at), found.views]
  assert_equal ["blog #{blog.id} touched", "post #{post.id} touched", "blog #{blog.id} touched",
                "post #{post.id} touched"], TOUCH_LOG
  travel_back
end

test "increment and decrement change memory only, nil counts as 0" do
  post = Post.new(title: "x")
  post.increment(:likes).increment(:likes, 2)
  assert_equal 3, post.likes
  post.decrement(:views, 4)
  assert_equal(-4, post.views)
end

test "toggle! and update_attribute save without validation, with the save callbacks" do
  blog, post = blog_and_post
  post.title = ""
  assert post.toggle!(:published)
  found = Post.find(post.id)
  assert found.published
  assert_equal "", found.title
  assert_equal ["post before_save", "blog #{blog.id} touched"], TOUCH_LOG
  assert post.update_attribute(:title, "u")
  assert_equal "u", Post.find(post.id).title
  refute post.toggle(:published).published
  travel_back
end

test "save(validate: false) skips validation; update_column writes one column" do
  _blog, post = blog_and_post
  post.title = ""
  refute post.save
  assert post.save(validate: false)
  assert_equal "", Post.find(post.id).title
  assert post.save!(validate: false)
  assert post.update_column(:title, "c")
  assert_equal "c", Post.find(post.id).title
  travel_back
end

test "the class counters update rows by id without loading them" do
  _blog, post = blog_and_post
  travel_to(at(17))
  assert_equal 1, Post.increment_counter(:views, post.id)
  assert_equal 1, Post.decrement_counter(:likes, post.id, by: 3)
  assert_equal 1, Post.update_counters(post.id, views: 10, likes: 1, touch: true)
  found = Post.find(post.id)
  assert_equal [11, -2, "17:00"], [found.views, found.likes, stamp(found.updated_at)]
  assert_equal 0, Post.update_counters([post.id + 100], { views: 1 })
  assert_includes assert_raises("ArgumentError") { Post.update_counters(post.id, { touch: true }) }, "no counter"
  assert_equal [], TOUCH_LOG
  travel_back
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_touch fixture models (Post, Comment, Tag), which gen_app and error_reporter define differently (D143)
