require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# The declarations of a model in the forms Rails applications write them
# (docs/design.md D267): the checked-in gen/ of
# test/fixtures/gen_model_declarations with its app/models files, loaded as
# gen/app.rb loads them and driven against SQLite. SQLite is FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_model_declarations/db/schema"
require_relative "fixtures/gen_model_declarations/app/models/md_audit"
require_relative "fixtures/gen_model_declarations/gen/concerns/models/concerns/md_stamped"
require_relative "fixtures/gen_model_declarations/gen/models/md_author"
require_relative "fixtures/gen_model_declarations/gen/models/md_entry"
require_relative "fixtures/gen_model_declarations/gen/models/md_post"
require_relative "fixtures/gen_model_declarations/gen/models/md_remark"
require_relative "fixtures/gen_model_declarations/app/models/md_author"
require_relative "fixtures/gen_model_declarations/gen/lifted/models/md_entry"
require_relative "fixtures/gen_model_declarations/app/models/md_post"
require_relative "fixtures/gen_model_declarations/app/models/md_remark"
require_relative "fixtures/gen_model_declarations/gen/concerns"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

test "associations and a counter cache over several lines" do
  author = MdAuthor.create!(name: "Ann")
  post = MdPost.create!(title: "One", md_author_id: author.id)
  MdRemark.create!(text: "Fine", md_post_id: post.id)
  assert_equal 1, MdAuthor.find(author.id).md_posts_count
  assert_equal ["Fine"], post.md_remarks.to_a.map { |r| r.text }
  post.destroy
  assert_equal 0, MdRemark.count
  assert_equal 0, MdAuthor.find(author.id).md_posts_count
end

test "validates in parentheses, with options of a rule's own and an Array of conditions" do
  post = MdPost.new(title: " ")
  refute post.valid?
  assert_equal ["Title is needed"], post.errors.full_messages
  post.note = "untitled"
  assert post.valid?
  post.title = "x" * 21
  refute post.valid?
  assert_equal ["Title is too long (maximum is 20 characters)"], post.errors.full_messages
  post = MdPost.new(title: "One", slug: "a b")
  assert post.valid?
  post.status = :live
  refute post.valid?
  assert_equal ["Slug is invalid"], post.errors.full_messages
  post.slug = "Raw"
  assert post.valid?
  assert_equal ["Title shouts"], MdPost.new(title: "ONE").tap { |x| x.valid? }.errors.full_messages
  assert_equal ["Title is spam"], MdPost.new(title: "Buy now").tap { |x| x.valid? }.errors.full_messages
end

test "enum, normalizes and store_accessor over several lines" do
  post = MdPost.new(title: "  One ")
  assert_equal "One", post.title
  assert post.is_draft?
  post.theme = "dark"
  post.lang = "en"
  post.save!
  assert_equal ["dark", "en"], [MdPost.find(post.id).theme, MdPost.find(post.id).lang]
end

test "scopes of several lines and statements, with a heredoc and a String over two lines" do
  MdRemark.delete_all
  MdPost.delete_all
  MdPost.create!(title: "Low", views: 1)
  MdPost.create!(title: "Mid", views: 2)
  MdPost.create!(title: "Top", views: 9, status: :live)
  MdPost.create!(title: "Off")
  assert_equal %w[Top Mid], MdPost.popular.to_a.map { |x| x.title }
  assert_equal %w[Top], MdPost.popular(3).to_a.map { |x| x.title }
  assert_equal %w[Mid], MdPost.titled(" Mid ").to_a.map { |x| x.title }
  assert_equal 4, MdPost.titled(" ").count
  assert_equal %w[Top], MdPost.busy.to_a.map { |x| x.title }
  assert_equal %w[Off], MdPost.quiet.to_a.map { |x| x.title }
  assert_equal %w[Mid], MdPost.popular.titled("Mid").to_a.map { |x| x.title }
end

test "scopes whose heredocs have a tag in quotes" do
  MdPost.delete_all
  MdPost.create!(title: "a\#{b}", views: 3)
  MdPost.create!(title: "}a", views: 3)
  assert_equal ["a\#{b}"], MdPost.seen(2).to_a.map { |x| x.title }
  assert_equal 0, MdPost.seen(4).count
  assert_equal ["a\#{b}"], MdPost.named.to_a.map { |x| x.title }
end

# What the block logs.
def logged
  MD_LOG.clear
  yield
  MD_LOG.dup
end

def saved_entry
  entry = MdEntry.create!(title: "One")
  MD_LOG.clear
  entry
end

test "callbacks with the record as self, in the order they are declared" do
  entry = MdEntry.new(title: " One ")
  assert_equal ["concern One", "slug one", "around before", "audit One", "first", "second", "around after", "audited 1",
                "third", "commit One"], logged { entry.save! }
  assert_equal "one", entry.slug
  # Not on create for the update; `if:` with a lambda and a name.
  entry.title = "Two"
  assert_equal ["concern Two", "slug two", "around before", "audit Two", "first", "second", "around after", "audited 1",
                "third", "updated Two"], logged { entry.save! }
  entry.note = "quiet"
  assert_equal ["concern Two", "slug two", "audit Two", "first", "second", "audited 1", "third"], logged { entry.save! }
end

test "the same closure declared twice runs twice" do
  assert_equal %w[gone gone], logged { saved_entry.destroy }.last(2)
end

test "a block calls the record's method, not the class's of that name; one of with_options stays a block" do
  assert_equal ["goes One", "marked One"], logged { saved_entry.destroy }.first(2)
end

test "a block with a parameter calls Kernel's methods and the class's, a concern's too" do
  assert_equal ["goes One", "marked One", "One!", "kept One", "gone", "gone"], logged { saved_entry.destroy }
end

test "conditions that are lambdas, on a line, in an Array, in a rule's Hash and in with_options" do
  entry = saved_entry
  assert entry.valid?
  entry.views = 5
  refute entry.valid?
  assert_equal ["Note can't be blank", "Slug is too short (minimum is 4 characters)"], entry.errors.full_messages
  entry.note = "four"
  entry.slug = "long"
  assert entry.valid?
  entry.views = 12
  refute entry.valid?
  assert_equal ["Title has 12 views"], entry.errors.full_messages
  entry.views = -1
  refute entry.valid?
  assert_equal ["Views are below zero", "Views are few"], entry.errors.full_messages
end
Cybertrain::Test.run!
