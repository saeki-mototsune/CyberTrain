require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# The declarations of a model in the forms Rails applications write them
# (docs/design.md D266): the checked-in gen/ of
# test/fixtures/gen_model_declarations with its app/models files, loaded as
# gen/app.rb loads them and driven against SQLite. SQLite is FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_model_declarations/db/schema"
require_relative "fixtures/gen_model_declarations/gen/models/md_author"
require_relative "fixtures/gen_model_declarations/gen/models/md_post"
require_relative "fixtures/gen_model_declarations/gen/models/md_remark"
require_relative "fixtures/gen_model_declarations/app/models/md_author"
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
Cybertrain::Test.run!
