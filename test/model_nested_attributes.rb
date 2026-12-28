require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# accepts_nested_attributes_for (docs/design.md D151), on the checked-in
# gen/models files of test/fixtures/gen_nested. SQLite is FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_nested/db/schema"
require_relative "fixtures/gen_nested/gen/models/author"
require_relative "fixtures/gen_nested/gen/models/bio"
require_relative "fixtures/gen_nested/gen/models/comment"
require_relative "fixtures/gen_nested/gen/models/post"
require_relative "fixtures/gen_nested/gen/models/summary"
require_relative "fixtures/gen_nested/app/models/author"
require_relative "fixtures/gen_nested/app/models/bio"
require_relative "fixtures/gen_nested/gen/lifted/models/comment"
require_relative "fixtures/gen_nested/app/models/post"
require_relative "fixtures/gen_nested/gen/lifted/models/summary"

NESTED_FIXTURE = "test/fixtures/gen_nested"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def bodies(post)
  Comment.where(post_id: post.id).order(:id).to_a.map { |c| c.body.to_s }
end

def saved_post
  post = Post.new(title: "p")
  post.save!
  post
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(NESTED_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{NESTED_FIXTURE}/#{path}"), source }
  assert_equal 5, outputs.size
end

test "a new post saves the comments of an index-keyed hash, in key order, in its transaction" do
  post = Post.new(title: "p", comments_attributes: {
    "1" => { "body" => "second" }, "0" => { "body" => "first" }, "2" => { "body" => "" }
  })
  assert post.save
  assert_equal ["first", "second"], bodies(post)
  assert_equal [post.id, post.id], Comment.where(post_id: post.id).to_a.map(&:post_id)
end

test "an Array of hashes works too, and a blank entry is skipped by reject_if: :all_blank" do
  post = saved_post
  post.assign_attributes(comments_attributes: [{ "body" => "a" }, { "body" => "  " }, { body: "b" }])
  post.save!
  assert_equal ["a", "b"], bodies(post)
end

test "an entry with an id updates that comment; _destroy removes it (allow_destroy)" do
  post = saved_post
  post.update(comments_attributes: [{ "body" => "a" }, { "body" => "b" }])
  ids = Comment.where(post_id: post.id).order(:id).to_a.map(&:id)
  post.update(comments_attributes: [{ "id" => ids[0].to_s, "body" => "A" },
                                    { "id" => ids[1], "_destroy" => "1" }])
  assert_equal ["A"], bodies(post)
end

test "an id that is not a comment of this post raises RecordNotFound with Rails' message" do
  post = saved_post
  other = saved_post
  c = Comment.new(post_id: other.id, body: "x")
  c.save!
  msg = assert_raises("Cybertrain::RecordNotFound") do
    post.assign_attributes(comments_attributes: [{ "id" => c.id, "body" => "y" }])
  end
  assert_equal "Couldn't find Comment with ID=#{c.id} for Post with ID=#{post.id}", msg
end

test "an invalid comment makes the post invalid as comments.body, and nothing is written" do
  before = [Post.count, Comment.count]
  post = Post.new(title: "p", comments_attributes: [{ "body" => "ok" }, { "body" => "", "post_id" => "1" }])
  refute post.valid?
  assert_equal ["Comments body can't be blank"], post.errors.full_messages
  refute post.save
  assert_equal before, [Post.count, Comment.count]
  assert post.new_record?
end

test "a failure while saving the children rolls the parent back and leaves it new" do
  post = Post.new(title: "p", comments_attributes: [{ "body" => "ok" }])
  before = Post.count
  Cybertrain::DB.with do |c|
    c.exec_script("CREATE TRIGGER no_c BEFORE INSERT ON comments BEGIN SELECT RAISE(ABORT, 'no'); END;")
  end
  assert_raises("Cybertrain::DB::Error") { post.save }
  Cybertrain::DB.with { |c| c.exec_script("DROP TRIGGER no_c;") }
  assert_equal before, Post.count
  assert post.new_record?
  assert_equal 0, post.id
end

test "a has_one is built, then replaced: the old one's key is set NULL" do
  post = Post.new(title: "p", summary_attributes: { "text" => "one" })
  post.save!
  first = Summary.where(post_id: post.id).to_a
  assert_equal ["one"], first.map { |s| s.text.to_s }
  post.update(summary_attributes: { "text" => "two" })
  assert_equal ["two"], Summary.where(post_id: post.id).to_a.map { |s| s.text.to_s }
  assert_nil Summary.find(first[0].id).post_id
  post.update(summary_attributes: { "id" => Summary.where(post_id: post.id).to_a[0].id, "text" => "three" })
  assert_equal ["three"], Summary.where(post_id: post.id).to_a.map { |s| s.text.to_s }
end

test "update_only updates the existing bio in place, whatever id is given or not" do
  author = Author.new(name: "a", bio_attributes: { "text" => "hello" })
  author.save!
  bio_id = Bio.where(author_id: author.id).to_a[0].id
  author.update(bio_attributes: { "text" => "again" })
  bios = Bio.where(author_id: author.id).to_a
  assert_equal [[bio_id, "again"]], bios.map { |b| [b.id, b.text.to_s] }
  refute author.update(bio_attributes: { "text" => "" })
  assert_equal ["Bio text can't be blank"], author.errors.full_messages
end

test "a child reads the parent that builds or finds it, saved or not" do
  post = Post.new(title: "p", comments_attributes: [{ "body" => "a" }], summary_attributes: { "text" => "auto" })
  assert post.save
  assert_equal ["a"], bodies(post)
  assert_equal ["of p"], Summary.where(post_id: post.id).to_a.map { |s| s.text.to_s }
  comment = Comment.where(post_id: post.id).to_a[0]
  # The new title, not the row's.
  again = Post.find(post.id)
  again.assign_attributes(title: "title", comments_attributes: [{ "id" => comment.id, "body" => "title" }])
  refute again.save
  assert_equal ["Comments body is reserved"], again.errors.full_messages
  again.assign_attributes(title: "q", summary_attributes: { "id" => Summary.find_by(post_id: post.id)&.id, "text" => "auto" })
  assert again.save
  assert_equal ["title"], bodies(post)
  assert_equal ["of q"], Summary.where(post_id: post.id).to_a.map { |s| s.text.to_s }
  author = Author.new(name: "a", bio_attributes: { "text" => "hello" })
  assert author.save
  assert author.update(bio_attributes: { "text" => "again" })
end

test "a child is validated once, with the parent" do
  NESTED_LOG.clear
  post = Post.new(title: "p", comments_attributes: [{ "body" => "a" }])
  assert post.save
  assert_equal ["checked a"], NESTED_LOG
  post.assign_attributes(title: "title", comments_attributes: [{ "body" => "title" }])
  assert post.save(validate: false)
  assert_equal ["checked a"], NESTED_LOG
  assert_equal ["a", "title"], bodies(post)
end

test "a child's callback may save the parent that is saving it" do
  post = Post.new(title: "p", comments_attributes: [{ "body" => "retitle" }, { "body" => "b" }])
  assert post.save
  assert_equal ["retitle", "b"], bodies(post)
  assert_equal "retitled", Post.find(post.id).title.to_s
end

test "a child's malformed value refuses the parent's save, as MalformedInput from save! (D188)" do
  post = Post.new(title: "p", comments_attributes: [{ "body" => "c", "written_on" => "2026-02-30" }])
  refute post.save
  assert_equal ["Comments written on is invalid"], post.errors.full_messages
  text = begin
    post.save!
    "saved"
  rescue Cybertrain::RecordInvalid => e
    e.class.name.to_s
  end
  assert_equal "Cybertrain::MalformedInput", text
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_nested fixture models (Post, Comment, Author), which other tests define differently (D143)
