require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/encryptor"
require "cybertrain/router"
require "cybertrain/controller"
require "stringio"
require_relative "support/schema_tables"
require_relative "support/log_capture"

# Malformed input is not empty input (docs/design.md D188): what a date,
# datetime or json column was given but cannot read refuses the save, and a
# stored cell it cannot read is reported and never overwritten by a save of
# something else. On gen_app's Post (every column nullable) and Comment
# (NOT NULL json and dates). SQLite is FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_app/db/schema"
require_relative "fixtures/gen_app/gen/models/comment"
require_relative "fixtures/gen_app/gen/models/post"
require_relative "fixtures/gen_app/gen/concerns/models/concerns/visible"
require_relative "fixtures/gen_app/app/models/comment"
require_relative "fixtures/gen_app/app/models/post"

# The warnings about unreadable cells carry a time; capture_log reads them.
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain.config.encryption_key = "8f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def malformed_reset
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM comments; DELETE FROM posts;") }
end

def malformed_run(sql) = Cybertrain::DB.with { |c| c.exec_script(sql) }

# The cell's text as SQLite holds it, "NULL" for NULL: CAST keeps the
# connection from reading a DATETIME cell as a Time.
def malformed_cell(table, column)
  rows = Cybertrain::DB.with { |c| c.execute("SELECT CAST(#{column} AS TEXT) AS v FROM #{table}", []) }
  v = rows[0]["v"]
  v.nil? ? "NULL" : v.to_s
end

def malformed_post = Post.create!(title: "Kept", meta: { "k" => 1 }, published_on: "2026-10-05")

def malformed_comment(attrs)
  comment = Comment.new(post_id: malformed_post.id, commenter: "ann", body: "b", seen_on: "2026-10-05")
  comment.assign_attributes(attrs)
  comment
end

# Whether what the block raises is taken by `rescue RecordInvalid`.
def malformed_rescued
  yield
  "nothing"
rescue Cybertrain::RecordInvalid => e
  "#{e.class.name}: #{e.message}"
end

# ---- the casts -----------------------------------------------------------

test "absent is nil, the empty string and white space; false, 0 and bad bytes are given" do
  assert Cybertrain::Cast.absent?(nil)
  assert Cybertrain::Cast.absent?("")
  assert Cybertrain::Cast.absent?(" \t\r\n")
  refute Cybertrain::Cast.absent?("x")
  refute Cybertrain::Cast.absent?("\xFF")
  refute Cybertrain::Cast.absent?(false)
  refute Cybertrain::Cast.absent?(0)
end

test "malformed_date?, malformed_time? and malformed_json? answer false for absent and for good values" do
  [nil, "", "  ", "2026-10-05"].each { |v| refute Cybertrain::Cast.malformed_date?(v) }
  ["2026-02-30", "05/10/2026", "x", 5].each { |v| assert Cybertrain::Cast.malformed_date?(v) }
  [nil, "", "2026-10-05T09:00", "2026-10-05", "2026-10-05 09:00:00", 0].each do |v|
    refute Cybertrain::Cast.malformed_time?(v)
  end
  ["2026-02-30T09:00", "2026-02-30", "yesterday", false].each { |v| assert Cybertrain::Cast.malformed_time?(v) }
  [nil, "", " ", "{}", "{\"a\":1}"].each { |v| refute Cybertrain::Cast.malformed_json?(v) }
  refute Cybertrain::Cast.malformed_json?({ "a" => 1 })
  ["{", "[1]", "null", "3", "\"x\""].each { |v| assert Cybertrain::Cast.malformed_json?(v) }
  assert Cybertrain::Cast.malformed_json?([1])
end

# ---- assigned values -----------------------------------------------------

test "a nullable column: a malformed value refuses the save and the row keeps its value" do
  malformed_reset
  post = malformed_post
  refute post.update(published_on: "2026-02-30")
  assert_equal ["is invalid"], post.errors[:published_on]
  assert_equal "2026-10-05", malformed_cell("posts", "published_on")
  refute post.reload.update(meta: "{\"k\":")
  assert_equal ["Meta is invalid"], post.errors.full_messages
  refute post.reload.update(meta: "[1]")
  refute post.reload.update(meta: [1])
  assert_equal "{\"k\":1}", malformed_cell("posts", "meta")
  refute post.reload.update(created_at: "yesterday")
  assert_equal ["is invalid"], post.errors[:created_at]
end

test "a nullable column: nil, the empty string and white space are NULL, as before" do
  [nil, "", "  "].each do |blank|
    malformed_reset
    post = malformed_post
    assert post.update(published_on: blank, meta: blank)
    assert_equal "NULL", malformed_cell("posts", "published_on")
    assert_equal "NULL", malformed_cell("posts", "meta")
  end
end

test "a NOT NULL column: blank is {} for json and can't be blank for a date; malformed is invalid" do
  malformed_reset
  [nil, "", " "].each do |blank|
    comment = malformed_comment({ extras: blank })
    assert comment.valid?
    assert_equal({}, comment.extras)
    malformed_reset
    comment = malformed_comment({ seen_on: blank })
    refute comment.valid?
    assert_equal ["can't be blank"], comment.errors[:seen_on]
    malformed_reset
  end
  comment = malformed_comment({ seen_on: "05/10/2026", extras: "oops" })
  refute comment.save
  assert_equal ["is invalid"], comment.errors[:seen_on]
  assert_equal ["is invalid"], comment.errors[:extras]
end

test "what is assigned next settles it: a value, a blank, the plain writer, restore and reload" do
  malformed_reset
  post = malformed_post
  refute post.update(published_on: "x")
  assert post.update(published_on: "2026-11-01")
  refute post.update(published_on: "x")
  assert post.update(published_on: "")
  refute post.update(published_on: "x")
  post.published_on = Date.new(2026, 12, 1)
  assert post.save
  refute post.update(meta: "x")
  post.restore_attributes
  assert post.valid?
  refute post.update(meta: "x")
  post.reload
  assert post.valid?
  assert_equal "{\"k\":1}", malformed_cell("posts", "meta")
end

test "save! raises MalformedInput, which rescue RecordInvalid takes; other failures stay RecordInvalid" do
  malformed_reset
  text = malformed_rescued { Post.create!(title: "T", published_on: "x") }
  assert_equal "Cybertrain::MalformedInput: Validation failed: Published on is invalid", text
  text = malformed_rescued { Post.create!(title: "") }
  assert_equal "Cybertrain::RecordInvalid: Validation failed: Title can't be blank", text
  assert_equal 0, Post.count
end

test "the writes that skip validation store what they stored before" do
  malformed_reset
  post = malformed_post
  post.update_columns(meta: "x", published_on: "x")
  assert_equal "{}", malformed_cell("posts", "meta")
  assert_equal "NULL", malformed_cell("posts", "published_on")
  assert post.save
  post.published_on = Date.new(2026, 10, 5)
  assert post.save
  post.write_attribute(:published_on, "x")
  assert post.save(validate: false)
  assert_equal "NULL", malformed_cell("posts", "published_on")
  assert post.valid?
end

# ---- a request -----------------------------------------------------------

class MalformedInputController < Cybertrain::Controller
  def strict
    Post.create!(params.permit(:title, :published_on))
    render plain: "created"
  end

  def form
    post = Post.new(params.permit(:title, :published_on))
    if post.save
      render plain: "created"
    else
      render plain: post.errors.full_messages.join(", "), status: :unprocessable_entity
    end
  end
end

def malformed_response(path, query)
  router = Cybertrain::Router.new
  router.get("/strict", "strict") { |ctx| MalformedInputController.new(ctx).process(:strict) { |c| c.strict } }
  router.get("/form", "form") { |ctx| MalformedInputController.new(ctx).process(:form) { |c| c.form } }
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "#{path}?#{query}", {}, "", "127.0.0.1"))
  router.call(ctx)
  ctx.response
end

test "malformed request data is a 422 from save and a 400, not a 500, from create!" do
  malformed_reset
  res = malformed_response("/form", "title=a&published_on=2026-02-30")
  assert_equal 422, res.status
  assert_equal "Published on is invalid", res.body
  res = malformed_response("/strict", "title=a&published_on=2026-02-30")
  assert_equal 400, res.status
  assert_equal 0, Post.count
  assert_equal 200, malformed_response("/strict", "title=a&published_on=").status
  assert_equal 1, Post.count
end

# ---- stored cells --------------------------------------------------------

test "an unreadable cell reads as before, is named by unreadable_attribute? and logged once a column" do
  malformed_reset
  malformed_post
  Post.create!(title: "Two")
  malformed_run("UPDATE posts SET meta = '{\"k\":', published_on = 'soon', created_at = 'then'")
  log = capture_log do
    Post.all.order(:id).each do |post|
      assert_nil post.published_on
      assert_equal({}, post.meta)
      assert post.unreadable_attribute?(:published_on)
      assert post.unreadable_attribute?("meta")
      refute post.unreadable_attribute?(:title)
    end
  end
  assert_equal 1, LogCapture.count(log, "WARN", "Post.published_on: the stored value of id=")
  assert_equal 1, LogCapture.count(log, "WARN", "Post.meta: the stored value of id=")
  assert_equal 1, LogCapture.count(log, "WARN", "Post.created_at: the stored value of id=")
  refute log.include?("soon")
end

test "NULL, a blank cell and a JSON array are not reported as damage" do
  malformed_reset
  malformed_post
  malformed_run("UPDATE posts SET meta = '[1]', published_on = NULL")
  post = Post.find_by!(title: "Kept")
  refute post.unreadable_attribute?(:published_on)
  refute post.unreadable_attribute?(:meta)
  assert_equal "[1]", post.meta_before_type_cast
end

def malformed_corrupt_comment
  malformed_reset
  comment = malformed_comment({ extras: { "a" => 1 } })
  comment.save!
  malformed_run("UPDATE comments SET seen_on = '2026-02-30', extras = '{\"a\":', updated_at = 'never'")
  Comment.find(comment.id)
end

test "a save of another attribute leaves unreadable cells as they are, with partial updates and without" do
  [true, false].each do |partial|
    comment = malformed_corrupt_comment
    Cybertrain::Model.partial_updates = partial
    assert_equal Date.new(1970, 1, 1), comment.seen_on
    assert_equal({}, comment.extras)
    assert comment.update(body: "edited")
    Cybertrain::Model.partial_updates = true
    assert_equal "edited", malformed_cell("comments", "body")
    assert_equal "2026-02-30", malformed_cell("comments", "seen_on")
    assert_equal "{\"a\":", malformed_cell("comments", "extras")
    refute malformed_cell("comments", "updated_at") == "never"
    assert comment.unreadable_attribute?(:seen_on)
  end
end

test "assigning a value repairs the cell; update_columns(nil) clears a nullable one" do
  comment = malformed_corrupt_comment
  assert comment.update(seen_on: "2026-10-06", extras: { "b" => 2 })
  assert_equal "2026-10-06", malformed_cell("comments", "seen_on")
  assert_equal "{\"b\":2}", malformed_cell("comments", "extras")
  refute comment.unreadable_attribute?(:seen_on)
  refute comment.unreadable_attribute?(:extras)
  malformed_run("UPDATE posts SET published_on = 'soon'")
  post = Post.find_by!(title: "Kept")
  post.update_columns(published_on: nil)
  assert_equal "NULL", malformed_cell("posts", "published_on")
  refute post.unreadable_attribute?(:published_on)
end

Cybertrain::Test.run!
