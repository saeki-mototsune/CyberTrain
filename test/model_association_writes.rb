require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# Writing associations (docs/design.md D152): build / create on a
# relation, << and delete on a has_many, tag_ids and tag_ids= on a
# has_many :through, and a has_one :through, on the checked-in gen/models
# files of test/fixtures/gen_through_writes. SQLite is FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_through_writes/db/schema"
require_relative "fixtures/gen_through_writes/gen/models/author"
require_relative "fixtures/gen_through_writes/gen/models/comment"
require_relative "fixtures/gen_through_writes/gen/models/note"
require_relative "fixtures/gen_through_writes/gen/models/post"
require_relative "fixtures/gen_through_writes/gen/models/profile"
require_relative "fixtures/gen_through_writes/gen/models/tag"
require_relative "fixtures/gen_through_writes/gen/models/tagging"
require_relative "fixtures/gen_through_writes/app/models/author"
require_relative "fixtures/gen_through_writes/app/models/comment"
require_relative "fixtures/gen_through_writes/app/models/note"
require_relative "fixtures/gen_through_writes/app/models/post"
require_relative "fixtures/gen_through_writes/app/models/profile"
require_relative "fixtures/gen_through_writes/app/models/tag"
require_relative "fixtures/gen_through_writes/app/models/tagging"

WRITES_FIXTURE = "test/fixtures/gen_through_writes"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def saved_post
  post = Post.new(title: "p")
  post.save!
  post
end

def tag(name)
  t = Tag.new(name: name)
  t.save!
  t
end

def tag_names(post)
  Post.find(post.id).tags.order(:name).to_a.map { |t| t.name.to_s }
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(WRITES_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{WRITES_FIXTURE}/#{path}"), source }
  assert_equal 7, outputs.size
end

test "build and create on an association start from its key, and on any where its equality values" do
  post = saved_post
  built = post.comments.build(body: "b")
  assert_equal post.id, built.post_id
  assert built.new_record?
  made = post.comments.create(body: "c")
  assert made.persisted?
  assert_equal ["c"], post.comments.to_a.map { |c| c.body.to_s }
  bad = post.comments.create(body: "")
  refute bad.persisted?
  assert_equal ["Body can't be blank"], bad.errors.full_messages
  assert_raises("Cybertrain::RecordInvalid") { post.comments.create!(body: "") }
  assert_equal "draft", Post.where(title: "draft").build.title
  assert_nil Note.where(post_id: nil).build(text: "x").post_id
end

test "<< on a has_many sets the key and saves; delete follows dependent:" do
  post = saved_post
  c = Comment.new(body: "x")
  post.comments << c
  assert c.persisted?
  assert_equal [c.id], post.comment_ids
  post.comments.delete(c)
  assert_equal 0, Comment.where(id: c.id).count
  n = Note.new(text: "n")
  post.notes << n
  assert_equal [n.id], post.note_ids
  post.notes.delete(n)
  assert_nil Note.find(n.id).post_id
  msg = assert_raises("ArgumentError") { Post.new(title: "x").comments << Comment.new(body: "y") }
  assert_equal "comments <<: the Post is not saved yet; save it first", msg
end

test "tag_ids= on a saved post writes the taggings at once: removes, keeps, adds" do
  post = saved_post
  a = tag("a")
  b = tag("b")
  c = tag("c")
  post.tag_ids = [a.id, b.id]
  assert_equal ["a", "b"], tag_names(post)
  kept = Tagging.where(post_id: post.id, tag_id: a.id).to_a[0].id
  post.update(tag_ids: ["", a.id.to_s, c.id.to_s])
  assert_equal ["a", "c"], tag_names(post)
  assert_equal kept, Tagging.where(post_id: post.id, tag_id: a.id).to_a[0].id
  assert_equal [a.id, c.id], Post.find(post.id).tag_ids.sort
  post.tag_ids = []
  assert_equal [], tag_names(post)
end

test "a new post keeps tag_ids and << until its save, then writes them in its transaction" do
  a = tag("a")
  b = tag("b")
  post = Post.new(title: "p", tag_ids: ["", a.id.to_s])
  assert_equal [a.id], post.tag_ids
  post.tags << b
  assert_equal [a.id, b.id], post.tag_ids
  post.save!
  assert_equal ["a", "b"], tag_names(post)
  invalid = Post.new(title: "", tag_ids: [a.id])
  refute invalid.save
  assert_equal 0, Tagging.where(post_id: 0).count
end

test "<< on a through saves a new tag and writes the tagging; delete removes the tagging only" do
  post = saved_post
  fresh = Tag.new(name: "new")
  post.tags << fresh
  assert fresh.persisted?
  assert_equal ["new"], tag_names(post)
  post.tags.delete(fresh)
  assert_equal [], tag_names(post)
  assert_equal "new", Tag.find(fresh.id).name
  made = post.tags.create(name: "made")
  assert_equal ["made"], tag_names(post)
  assert made.persisted?
end

test "has_one :through reads the author's profile" do
  author = Author.new(name: "a")
  author.save!
  profile = Profile.new(author_id: author.id, bio: "hi")
  profile.save!
  post = Post.new(title: "p", author_id: author.id)
  post.save!
  assert_equal "hi", post.author_profile.bio
  assert_nil saved_post.author_profile
  loaded = Post.where(id: post.id).includes(:author_profile).to_a
  assert_equal "hi", loaded[0].author_profile.bio
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_through_writes fixture models (Post, Comment, Author, Note, Profile, Tag), which other tests define differently (D143)
