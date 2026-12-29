require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require "cybertrain/generator/concerns_emitter"
require_relative "fixtures/gen_association_callbacks/db/tables"

# The options of has_many, has_one and belongs_to as gen reads them, and the
# lines it refuses, each with what to write. test/association_options.rb runs
# models that have them, test/association_callbacks.rb those of
# test/fixtures/gen_association_callbacks.
CALLBACKS_FIXTURE = "test/fixtures/gen_association_callbacks"
CALLBACKS_SCHEMA = AssociationCallbacksTables.define

# And those of test/association_scopes.rb.
require_relative "fixtures/gen_association_scopes/db/tables"
SCOPES_FIXTURE = "test/fixtures/gen_association_scopes"
SCOPES_SCHEMA = AssociationScopesTables.define

def options_schema
  Cybertrain::Schema.define(version: "1") do |s|
    s.create_table "users" do |t|
      t.string "name"
      t.string "code"
      t.datetime "seen_at"
    end
    s.create_table "posts" do |t|
      t.integer "user_id"
      t.integer "editor_id"
      t.string "user_code"
      t.integer "comments_count"
    end
    s.create_table "comments" do |t|
      t.integer "post_id"
      t.integer "user_id"
      t.string "about_kind"
      t.integer "about_id"
    end
  end
end

# The first association of a Post with this line.
def read_line(line)
  Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", "class Post\n  #{line}\nend\n").associations[0]
end

def line_error(line)
  message = assert_raises("ModelScan::Error") { read_line(line) }
  message.delete_prefix("app/models/post.rb:2: ")
end

# The models of these bodies, validated against the schema.
def validated(post, comment = "", user = "")
  infos = [["post", post], ["comment", comment], ["user", user]].map do |name, body|
    source = "class #{name.capitalize}\n#{body.lines.map { |l| "  #{l.chomp}\n" }.join}end\n"
    Cybertrain::Gen::ModelScan.scan_source("app/models/#{name}.rb", source)
  end
  Cybertrain::Gen::ModelValidation.validate_all(options_schema, infos, Cybertrain::Gen::SchemaPlaces.absent)
end

def refused(post, comment = "", user = "")
  assert_raises("ModelScan::Error") { validated(post, comment, user) }
end

# "comments->post" for each has_many and has_one with an inverse.
def inverses(post, comment = "", user = "")
  out = Array.new(0) { "" }
  validated(post, comment, user).each do |model|
    model.plans.each { |p| out << "#{model.model}.#{p.name}->#{p.inverse_belongs_to}" unless p.inverse_belongs_to == "" }
  end
  out
end

test "the options are read, nil ones as not given" do
  a = read_line("has_many :comments, primary_key: :code, inverse_of: \"article\", as: :about, foreign_type: \"about_kind\"")
  assert_equal ["code", "about_kind", "about", "article"], [a.primary_key, a.foreign_type, a.as_name, a.inverse_of]
  assert_equal :named, a.inverse_use
  a = read_line("has_many :comments, dependent: nil, class_name: nil, foreign_key: nil, through: nil, inverse_of: nil")
  assert_equal [:none, :none], [a.dependent, a.inverse_use]
  assert_equal ["", "", ""], [a.class_name, a.foreign_key, a.through_name]
  assert_equal :never, read_line("has_one :cover, inverse_of: false").inverse_use
  assert_equal :automatic, read_line("has_one :cover").inverse_use
  assert_equal [:restrict_with_error, :restrict_with_exception],
               [read_line("has_many :comments, dependent: :restrict_with_error").dependent,
                read_line("has_one :cover, dependent: :restrict_with_exception").dependent]
  assert_equal [:destroy, :delete_all, :none],
               ["destroy", "delete"].map { |d| read_line("belongs_to :user, dependent: :#{d}").dependent } +
               [read_line("belongs_to :user, dependent: false").dependent]
  # Rails reads a required: that is nil as "not required".
  assert_equal [true, false, false, true, true],
               ["required: false", "required: true", "optional: true, required: true", "required: nil",
                "required: nil, optional: false"].map { |o| read_line("belongs_to :user, #{o}").optional }
end

test "an option with the value Rails has without it is taken" do
  ["has_many :comments, validate: true, autosave: false, strict_loading: false, index_errors: false, counter_cache: false",
   "has_one :cover, validate: false, autosave: false, strict_loading: false, touch: false, required: false",
   "belongs_to :user, optional: false, validate: false, autosave: false, strict_loading: false, touch: false, polymorphic: false",
   "has_many :tags, through: :taggings, disable_joins: false"].each do |line|
    assert_equal 2, read_line(line).line
  end
end

test "autosave: and validate: say what a save of the owner does" do
  user = validated("belongs_to :user", "", "has_many :posts, autosave: true\nhas_many :comments, validate: false")
         .find { |m| m.model == "User" }
  assert_equal [:all, :new], user.plans.map { |p| p.saves }
  assert_equal [true, false], user.plans.map { |p| p.validates? }
  post = validated("belongs_to :user, autosave: false\nhas_many :comments", "belongs_to :post").find { |m| m.model == "Post" }
  assert_equal [[:none, false], [:new, true]], post.plans.map { |p| [p.saves, p.validates?] }
  assert_equal "app/models/comment.rb:3: has_one :writer: autosave: true of a through that is only read; save the records " \
               "themselves",
               refused("belongs_to :user", "belongs_to :post\nhas_one :writer, through: :post, source: :user, autosave: true")
end

test "an option gen does not follow is refused with what to write" do
  assert_equal "has_one :cover: validate: takes true or false (got :yes)", line_error("has_one :cover, validate: :yes")
  assert_equal "has_many :comments: strict_loading: is not supported (only strict_loading: false): a reader always " \
               "queries; load the records with includes(:comments)", line_error("has_many :comments, strict_loading: true")
  assert_equal "belongs_to :user: autosave: takes true or false (got \"all\")",
               line_error("belongs_to :user, autosave: \"all\"")
  assert_equal "has_many :comments: source_type: needs through:", line_error("has_many :comments, source_type: \"Post\"")
  assert_equal "has_many :comments: extend: is not supported: write the methods as scopes or class methods of the " \
               "other model", line_error("has_many :comments, extend: Finders")
  assert_equal "has_many :comments: after_add: is not supported: write a callback in the other model",
               line_error("has_many :comments, after_add: ->(a, b) { a }")
  assert_equal "has_one :cover: required: is not supported (only required: false): write validates :cover, presence: true",
               line_error("has_one :cover, required: true")
  assert_equal "has_many :comments: dependent: :destroy_async is not supported (gen has no job that finds a record by " \
               "its class name); write dependent: :destroy, or an after_destroy_commit that enqueues a job",
               line_error("has_many :comments, dependent: :destroy_async")
  assert_equal "belongs_to :user: dependent: takes :destroy or :delete (got :nullify)",
               line_error("belongs_to :user, dependent: :nullify")
  assert_equal "belongs_to :user: default: takes a lambda on the declaration's own line (default: -> { Current.user })",
               line_error("belongs_to :user, default: :current_user")
  assert_equal "has_many :tags: dependent: with through: takes :restrict_with_error or :restrict_with_exception; for " \
               "the others write dependent: on :taggings", line_error("has_many :tags, through: :taggings, dependent: :destroy")
  assert_equal "has_one :tag: inverse_of: does not go with through: on a has_one; remove it",
               line_error("has_one :tag, through: :tagging, inverse_of: :post")
  assert_equal "has_many :comments: foreign_type: needs as:", line_error("has_many :comments, foreign_type: :kind")
  assert_equal "belongs_to :user: foreign_type: needs polymorphic: true", line_error("belongs_to :user, foreign_type: :kind")
  assert_equal "belongs_to :user: primary_key: takes a column name (got 5)".sub("5", "true"),
               line_error("belongs_to :user, primary_key: true")
end

test "default: becomes a method, whatever the lambda is written as" do
  ["-> { user }", "->() { user }", "lambda { user }", "proc { user }"].each do |code|
    assert_equal "belongs_to_l2__post", read_line("belongs_to :editor, default: #{code}").default_method
  end
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb",
                                                "class Post\n  belongs_to :a, default: -> do\n    x = 1\n    next nil if x\n    x\n  end\nend\n")
  assert_includes info.lift.lift_text, "    return nil if x\n"
end

test "the automatic inverse is the one Rails finds" do
  assert_equal ["Post.comments->post"], inverses("has_many :comments", "belongs_to :post")
  assert_equal ["Post.comment->post"], inverses("has_one :comment", "belongs_to :post")
  assert_equal ["Post.comments->about"],
               inverses("has_many :comments, as: :about, foreign_type: :about_kind",
                        "belongs_to :about, polymorphic: true, foreign_type: :about_kind")
  # Not over a foreign_key: of either line, a name of its own, or false.
  [["has_many :comments, foreign_key: :post_id", "belongs_to :post"],
   ["has_many :comments", "belongs_to :post, foreign_key: :post_id"],
   ["has_many :comments", "belongs_to :entry, class_name: \"Post\", foreign_key: :post_id"],
   ["has_many :comments", "belongs_to :post, inverse_of: false"],
   ["has_many :comments, inverse_of: false", "belongs_to :post"],
   ["has_many :comments, inverse_of: nil", "belongs_to :post"],
   ["has_many :comments, primary_key: :user_id", "belongs_to :post"]].each do |post, comment|
    assert_equal [], inverses(post, comment)
  end
  assert_equal ["Post.comments->post"], inverses("has_many :comments", "belongs_to :post, inverse_of: nil")
  # Two that read one key: each has it.
  assert_equal ["Post.comments->post", "Post.replies->post"],
               inverses("has_many :comments\nhas_many :replies, class_name: \"Comment\"", "belongs_to :post")
end

test "inverse_of: names another, and gives a has_many the key of it" do
  users = validated("belongs_to :editor, class_name: \"User\"", "", "has_many :edited, class_name: \"Post\", inverse_of: :editor")
  plan = users.find { |m| m.model == "User" }.plans[0]
  assert_equal ["editor_id", "editor"], [plan.foreign_key, plan.inverse_belongs_to]
  assert_equal ["User.posts->writer"],
               inverses("belongs_to :writer, class_name: \"User\", foreign_key: :user_id", "", "has_many :posts, inverse_of: :writer")
end

test "an inverse_of: that is not there, or does not lead back, is refused" do
  assert_equal "app/models/post.rb:2: has_many :comments: inverse_of: Comment has no association nope with a column " \
               "comments.nope_id; set foreign_key:", refused("has_many :comments, inverse_of: :nope")
  assert_equal "app/models/post.rb:2: has_many :comments: inverse_of: Comment has no association nope",
               refused("has_many :comments, foreign_key: :post_id, inverse_of: :nope")
  assert_equal "app/models/post.rb:2: belongs_to :user: inverse_of: User has no association nope",
               refused("belongs_to :user, inverse_of: :nope")
  assert_equal "app/models/post.rb:2: has_many :comments: inverse_of: Comment#user does not lead back to Post by the " \
               "same key; name the association that does, or write inverse_of: false",
               refused("has_many :comments, foreign_key: :post_id, inverse_of: :user", "belongs_to :user")
  assert_equal "app/models/user.rb:2: has_one :post: inverse_of: Post#editor does not lead back to User by the " \
               "same key; name the association that does, or write inverse_of: false",
               refused("belongs_to :editor, class_name: \"User\"", "",
                       "has_one :post, foreign_key: :user_id, inverse_of: :editor")
end

# Rails compares no keys there: it puts the record in the has_one that the line
# names, and since the defaults of 6.1 (has_many_inversing) in the has_many. gen
# takes the line, and it does nothing.
test "a belongs_to's inverse_of: that does not lead back is without effect" do
  assert_equal [], inverses("belongs_to :user, inverse_of: :posts", "", "has_many :posts, foreign_key: :editor_id")
  assert_equal [], inverses("belongs_to :user, inverse_of: :post", "", "has_one :post, foreign_key: :editor_id")
  one = validated("belongs_to :user, inverse_of: :posts", "", "has_many :posts, foreign_key: :editor_id")
  plan = one.find { |m| m.model == "Post" }.plans.find { |each| each.name == "user" }
  assert_equal [[], []], [plan.inverse_ones, plan.inverse_manys]
end

test "primary_key: and class_name: are checked against the schema and the source" do
  assert_equal "app/models/post.rb:2: belongs_to :user: primary_key: no column users.nope",
               refused("belongs_to :user, primary_key: :nope")
  assert_equal "app/models/post.rb:2: belongs_to :user: primary_key: users.seen_at is a datetime; it takes an integer, " \
               "string or text column", refused("belongs_to :user, primary_key: :seen_at")
  assert_equal "app/models/comment.rb:2: belongs_to :post: counter_cache: is not supported with primary_key:; count in " \
               "an after_create and an after_destroy",
               refused("", "belongs_to :post, primary_key: :user_id, counter_cache: true")
  assert_equal "app/models/post.rb:3: has_many :readers: class_name: the source Comment#user is a User; remove " \
               "class_name: or set source:",
               refused("has_many :comments\nhas_many :readers, through: :comments, source: :user, class_name: \"Post\"",
                       "belongs_to :user")
  assert_equal "id", validated("belongs_to :user, primary_key: :id").find { |m| m.model == "Post" }.plans[0].primary_key
end

# The parameters and the body of the scope of an association line.
def scope_of(code, kind = "has_many")
  scope = read_line("#{kind} :comments, #{code}, class_name: \"Comment\"").association_scopes[0]
  [scope.params, scope.body]
end

test "the scope of an association is read, whatever the lambda is written as" do
  ["-> { order(:id) }", "->() { order(:id) }", "lambda { order(:id) }", "proc { order(:id) }",
   "-> do order(:id) end"].each do |code|
    assert_equal ["", "order(:id)"], scope_of(code)
  end
  ["->(post) { where(id: post.id) }", "-> post { where(id: post.id) }", "lambda { |post| where(id: post.id) }"].each do |code|
    assert_equal ["post", "where(id: post.id)"], scope_of(code, "has_one")
  end
  assert_equal ["it", "where(id: it.id)"], scope_of("-> { where(id: it.id) }")
  a = read_line("belongs_to :user, -> { where(a: \"}, b: 1\") }, optional: true")
  assert_equal ["where(a: \"}, b: 1\")", true], [a.association_scopes[0].body, a.optional]
  refute read_line("has_many :comments").scoped__assoc?
end

test "a scope gen cannot run is refused" do
  assert_equal "has_many :comments: gen does not read group in an association's scope; write distinct to have each " \
               "record once", line_error("has_many :comments, -> { joins(:post).group(:id) }")
  assert_equal "has_many :comments: gen does not read readonly in a scope; refuse the writes in the model " \
               "(attr_readonly, or a before_save that throws :abort)",
               line_error("has_many :comments, -> { order(:id).readonly }")
  assert_equal "has_many :comments: gen does not read create_with in a scope; give the values where the record is built",
               line_error("has_many :comments, -> { create_with(a: 1) }")
  assert_equal :has_many, read_line("has_many :comments, ->(post) { where(readonly: post.group.readonly) }").kind
  assert_equal :has_many, read_line("has_many :comments, ->(readonly) { where(user_id: readonly.id) }").kind
  assert_equal "has_many :comments: the scope takes nothing or the record itself: ->(owner) { ... }",
               line_error("has_many :comments, ->(a, b) { where(a: b) }")
  assert_equal "belongs_to :about: a scope is not read with polymorphic: true; write it as a scope of each parent",
               line_error("belongs_to :about, -> { where(a: 1) }, polymorphic: true")
  assert_equal "has_many takes a name, a scope and literal options: has_many :name, -> { ... }, option: value, ...",
               line_error("has_many :comments, FINDER")
  assert_equal "app/models/post.rb:2: scope :mine calls picked, a method of the class, which Rails runs within the " \
               "relation's conditions; make picked a scope, or write Comment.picked when it needs none of them",
               refused("has_many :mine, -> { picked }, class_name: \"Comment\"",
                       "belongs_to :post\n  def self.picked = where(id: 1)")
end

test "an association with a scope finds its inverse, is none that is found, and names no counter column" do
  assert_equal ["Post.comments->post"], inverses("has_many :comments", "belongs_to :post")
  assert_equal ["Post.comments->post"], inverses("has_many :comments, -> { order(:id) }", "belongs_to :post")
  assert_equal [], inverses("has_many :comments", "belongs_to :post, -> { order(:id) }")
  assert_equal ["Post.comments->post"],
               inverses("has_many :comments, -> { order(:id) }, inverse_of: :post", "belongs_to :post")
  comment = validated("has_many :latest, -> { order(:id) }, class_name: \"Comment\"",
                      "belongs_to :post, counter_cache: true").find { |m| m.model == "Comment" }
  assert_equal "comments_count", comment.plans[0].counter_column
end

test "the checked-in gen of gen_association_scopes matches the emitter (fixture stale otherwise)" do
  concerns = Cybertrain::Gen::ConcernScan.scan_dir(SCOPES_FIXTURE + "/app/models/concerns")
  infos = Cybertrain::Gen::ModelScan.scan_dir(SCOPES_FIXTURE + "/app/models", concerns)
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(SCOPES_SCHEMA, infos)
  outputs.each do |path, source|
    flunk("fixture stale: #{path}") unless File.read("#{SCOPES_FIXTURE}/#{path}") == source
  end
  assert_equal infos.size - 1, outputs.size
end

test "the checked-in gen of gen_association_callbacks matches the emitters (fixture stale otherwise)" do
  concerns = Cybertrain::Gen::ConcernScan.scan_dir(CALLBACKS_FIXTURE + "/app/models/concerns")
  infos = Cybertrain::Gen::ModelScan.scan_dir(CALLBACKS_FIXTURE + "/app/models", concerns)
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(CALLBACKS_SCHEMA, infos)
  outputs.each do |path, source|
    flunk("fixture stale: #{path}") unless File.read("#{CALLBACKS_FIXTURE}/#{path}") == source
  end
  assert_equal 13, outputs.size
  spliced = Cybertrain::Gen::ConcernsEmitter.emit_models(infos, concerns)
  assert_includes File.read(CALLBACKS_FIXTURE + "/gen/concerns.rb"), spliced
  assert_includes spliced, "  model_concern_insert_at(0, \"Created\")\n"
end

test "what a default:, a dependent: and an after_initialize generate" do
  note = File.read(CALLBACKS_FIXTURE + "/gen/models/note.rb")
  assert_includes note, "  def assign_default__assoc(name)\n    case name\n    when \"creator\"\n" \
                        "      self.creator = belongs_to_l7__created if self.creator.nil?\n    end\n    nil\n  end\n"
  envelope = File.read(CALLBACKS_FIXTURE + "/gen/models/envelope.rb")
  assert_includes envelope, "  def destroy_parent_of__assoc(name)\n    case name\n    when \"content\"\n" \
                            "      parent__content = self.content\n" \
                            "      parent__content.destroy_parent__assoc unless parent__content.nil?\n"
  letter = File.read(CALLBACKS_FIXTURE + "/gen/models/letter.rb")
  assert_includes letter, "      child = self.envelope\n" \
                          "      child.destroy_one__assoc(\"content_id\") unless child.nil?\n"
  owned = "build_record(attrs) = build_owned__assoc(Book.new(Cybertrain::Model::NO_ATTRIBUTES), attrs)\n"
  assert_includes File.read(CALLBACKS_FIXTURE + "/gen/models/book.rb"), owned
  assert_includes File.read(CALLBACKS_FIXTURE + "/gen/models/tag.rb"), "build_record(attrs) = Tag.new(attrs)\n"
  shelf = File.read(CALLBACKS_FIXTURE + "/gen/models/shelf.rb")
  assert_includes shelf, "    rel.association_owner!(self, \"label\", false)\n" \
                         "    rel.association_inverse!(\"shelf\")\n    rel.first\n"
end

test "an association is a callback of its concern with dependent: or default: alone" do
  scan = Cybertrain::Gen::ModelCallbackScan
  refute scan.declares_callbacks?(["  has_many :tags\n", "  belongs_to :user, optional: true\n"])
  refute scan.declares_callbacks?(["  attribute :size, :integer, default: 1\n"])
  assert scan.declares_callbacks?(["  has_many :tags, dependent: :destroy\n"])
  assert scan.declares_callbacks?(["  has_many :tags,\n", "           dependent: :destroy\n"])
  assert scan.declares_callbacks?(["  belongs_to :user, default: :belongs_to_l3__owned\n"])
  assert scan.declares_callbacks?(["  with_options dependent: :destroy do\n", "    has_many :tags\n", "  end\n"])
end

test "a line without the options generates what it did" do
  infos = [Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", "class Post\n  has_many :comments, inverse_of: false\nend\n")]
  post = Cybertrain::Gen::ModelsEmitter.outputs(options_schema, infos)["gen/models/post.rb"].to_s
  refute post.include?("inverse")
  refute post.include?("firsts")
  refute post.include?("model_concern_insert_at")
  refute post.include?("destroy_dependents__assoc")
  assert_includes post, "    rel = CommentRelation.new(\"comments\").where(post_id: @id)\n    " \
                        "rel.association_owner!(self, \"comments\", false)\n    return rel if @comments_preloaded.nil?\n"
end

Cybertrain::Test.run!
