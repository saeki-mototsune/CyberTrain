require "tmpdir"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/model"
require "cybertrain/job"
require "cybertrain/generator"
require_relative "support/schema_tables"
require_relative "fixtures/gen_app/config/routes"
# Model concerns (docs/design.md D60), on the fixture app loaded
# through its checked-in gen/app.rb: gen/concerns/models/concerns/visible.rb
# (app/models/concerns/visible.rb with its `included` block blanked) before
# the models, then gen/concerns.rb, which splices Visible's `included` body
# into Post at its `include`, between `validates :title, presence: true`
# and the rules below it. The program links SQLite through FFI: its
# snapshot comes from the compiled binary (script/regen-snapshot).
# cybertrain-test: bundle gen_app -- its fixture's gen/app.rb makes every bundled test that boots an application need an encryption key (D143)
require_relative "fixtures/gen_app/gen/app"

FIXTURE = "test/fixtures/gen_app"

require_relative "fixtures/gen_app/db/schema"
Cybertrain.config.encryption_key = "8f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def reset_tables
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM comments; DELETE FROM posts;") }
end

def model_concerns
  Cybertrain::Gen::ConcernScan.scan_dir("#{FIXTURE}/app/models")
end

def occurrences(text, part)
  n = 0
  pos = text.index(part)
  until pos.nil?
    n += 1
    pos = text.index(part, pos + part.size)
  end
  n
end

Cybertrain::Views.configure("#{FIXTURE}/app/views", cache: false)

def render_inline(src, post)
  template = Cybertrain::Template::Template.parse(src, "posts/inline")
  env = { "__template_dir" => "posts" }
  env["post"] = post
  Cybertrain::Template::Interpreter.new(Cybertrain::Views.helpers_builder.call(nil)).render(template, env)
end

test "validates from a model concern runs at the include's position" do
  reset_tables
  post = Post.new(title: "Long", body: "x" * 10001)
  refute post.valid?
  assert_equal ["Body is too long (maximum is 10000 characters)"], post.errors.full_messages
  post.body = "x" * 10000
  assert post.valid?
  # Post: the generated range of the decimal price (D73), title presence,
  # include Visible (body length), title uniqueness
  # and length, views numericality, a validate method; then what its
  # has_many :comments validates.
  rules = Cybertrain::Model.validators_for("Post").map { |v| "#{v.attr}:#{v.kind}" }
  assert_equal ["price:numericality", "title:presence", "body:length", "title:uniqueness", "title:length",
                "views:numericality", "base:own", "comments:association"], rules
  generated = File.read("#{FIXTURE}/gen/concerns.rb")
  assert_includes generated, "class Post\n  def self.summary(...) = Visible.summary(...)\n\n" \
                             "  # Visible (include Visible at app/models/post.rb:4)\n  model_concern_insert_at(1, \"Visible\")\n" \
                             "  validates :body, length: { maximum: 10000 }\n  scope :visible, -> { where(hidden: 0) }\n" \
                             "  before_save { |r| r.body = \"\#{r.body}>visible\" if r.title == \"callback order\" }\n" \
                             "  model_concern_insert_done\nend\n"
end

test "scope from a model concern" do
  reset_tables
  Post.create(title: "Shown")
  Post.create(title: "Hidden", hidden: 1)
  assert_equal 1, Post.visible.count
  assert_equal ["Shown"], Post.visible.to_a.map { |p| p.title }
  assert_equal 0, Post.where(title: "Hidden").visible.count
  infos = Cybertrain::Gen::ModelScan.scan_dir("#{FIXTURE}/app/models")
  assert_equal ["visible", "recent", "min_views"], infos[1].scopes.map { |s| s.name }
  assert_equal "#{FIXTURE}/app/models/concerns/visible.rb", infos[1].scopes[0].file
  assert_equal 9, infos[1].scopes[0].line
end

test "a concern's instance method is a view method" do
  reset_tables
  infos = Cybertrain::Gen::ModelScan.scan_dir("#{FIXTURE}/app/models")
  assert_equal ["visible?", "summary", "published?"], infos[1].view_methods
  assert_includes infos[1].defined_methods, "visible?"
  shown = Post.create(title: "Shown")
  hidden = Post.create(title: "Hidden", hidden: 1)
  assert_equal "true|Sho", render_inline("<%= post.visible? %>|<%= post.summary %>", shown)
  assert_equal "false", render_inline("<%= post.visible? %>", hidden)
end

test "a model concern included twice is expanded once" do
  source = "class Note\n  include Visible\n  validates :title, presence: true\n  include Visible\nend\n"
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/note.rb", source, model_concerns)
  assert_equal ["visible"], info.scopes.map { |s| s.name }
  assert_equal ["visible?"], info.view_methods
  out = Cybertrain::Gen::ConcernsEmitter.emit_models([info], model_concerns)
  assert_equal 1, occurrences(out, "scope :visible")
  assert_includes out, "class Note\n  def self.summary(...) = Visible.summary(...)\n\n" \
                       "  # Visible (include Visible at app/models/note.rb:2)\n  model_concern_insert_at(0, \"Visible\")\n"
end

test "an include of a module that is not a concern is left to Ruby" do
  source = "class Note\n  validates :title, presence: true\n  include Comparable\n  include Visible\nend\n"
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/note.rb", source, model_concerns)
  assert_equal ["Comparable", "Visible"], info.includes
  assert_equal ["Visible"], info.concern_names
  assert_equal [1], info.concern_from
  out = Cybertrain::Gen::ConcernsEmitter.emit_models([info], model_concerns)
  refute out.include?("Comparable"), "nothing is spliced for Comparable"
  assert_includes out, "  # Visible (include Visible at app/models/note.rb:4)\n  model_concern_insert_at(1, \"Visible\")\n"
end

test "a concern's before_save runs where the include stands, before the model's own below it" do
  # Post: include Visible (line 4), then its own before_save (line 11).
  reset_tables
  post = Post.create(title: "callback order", body: "start")
  assert_equal "start>visible>post", post.body
  assert_equal "start>visible>post", Post.find(post.id).body
  assert_equal "kept", Post.create(title: "other", body: "kept").body
end

test "a scope a concern defines again is refused, naming both places" do
  source = "class Note\n  scope :visible, -> { where(hidden: 1) }\n  include Visible\nend\n"
  msg = assert_raises("Cybertrain::Gen::ModelScan::Error") { Cybertrain::Gen::ModelScan.scan_source("app/models/note.rb", source, model_concerns) }
  assert_equal "#{FIXTURE}/app/models/concerns/visible.rb:9: scope :visible is already defined at app/models/note.rb:2; rename one of them", msg
end

test "the concern's own file is loaded as gen/concerns/models/concerns/visible.rb, its included block blanked" do
  source = File.read("#{FIXTURE}/app/models/concerns/visible.rb").lines
  copy = File.read("#{FIXTURE}/gen/concerns/models/concerns/visible.rb").lines
  hook = ["\n", "module Visible\n", "  def self.included(base)\n",
          "    Cybertrain::Model.note_include__callbacks(base, \"Visible\")\n", "  end\n", "end\n"]
  assert_equal source.size + 2 + hook.size, copy.size
  assert_equal hook, copy.last(hook.size)
  assert_equal ["\n", "\n", "\n", "\n", "\n"], copy[6, 5]
  assert_equal "  def visible? = hidden == 0\n", copy[12]
  assert_equal source[12], copy[12]
  assert_equal "# Generated by `spin run gen` from app/models/concerns/visible.rb. Do not edit.\n", copy[source.size + 1]
end

# A throwaway app/models for the concern shapes the fixture does not have.
TMP_APP = Dir.mktmpdir("cybertrain-model-concerns")
TMP_SOURCES = {
  "tracked.rb" => "module Tracked\n  extend ActiveSupport::Concern\n\n  included do\n    belongs_to :author, optional: true\n" \
                  "    has_many :notes\n    encrypts :token\n    validates :slug, uniqueness: true\n    validate :slug_sane, on: :create\n" \
                  "  end\n\n  def slug_sane = nil\nend\n",
  "tagged.rb" => "module Tagged\n  extend ActiveSupport::Concern\n\n  included do\n    include Tracked\n" \
                 "    scope :tagged, -> { where(tagged: 1) }\n  end\nend\n",
  "looped.rb" => "module Looped\n  extend ActiveSupport::Concern\n\n  included do\n    include Looped\n  end\nend\n",
  "paged.rb" => "module Paged\n  extend ActiveSupport::Concern\n\n  class_methods do\n    def recent = 1\n    def where = 2\n    def per_page = 3\n  end\nend\n"
}
Cybertrain::Gen::SourceText.make_dirs("#{TMP_APP}/app/models/concerns")
TMP_SOURCES.each { |name, source| File.write("#{TMP_APP}/app/models/concerns/#{name}", source) }
at_exit do
  TMP_SOURCES.keys.each { |name| File.delete("#{TMP_APP}/app/models/concerns/#{name}") }
  ["app/models/concerns", "app/models", "app", ""].each { |d| Dir.rmdir("#{TMP_APP}/#{d}") }
end

def tmp_concerns
  Cybertrain::Gen::ConcernScan.scan_dir("#{TMP_APP}/app/models")
end

test "associations, encrypts, uniqueness and validate from a concern join the model's ModelInfo" do
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/doc.rb", "class Doc\n  include Tracked\nend\n", tmp_concerns)
  assert_equal ["author", "notes"], info.associations.map { |a| a.name }
  assert_equal [:belongs_to, :has_many], info.associations.map { |a| a.kind }
  assert info.associations[0].optional
  assert_equal 5, info.associations[0].line
  assert_equal ["token"], info.encrypted
  assert_equal [7], info.encrypted_lines
  assert_equal ["slug"], info.unique_columns
  assert_equal [8], info.unique_lines
  assert_equal ["slug_sane"], info.custom_validations.map { |v| v.name }
  assert_equal "create", info.custom_validations[0].on
  assert_equal ["slug_sane"], info.defined_methods
end

test "an include in a concern's included body brings that concern in after it; a cycle is refused" do
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/doc.rb", "class Doc\n  include Tagged\nend\n", tmp_concerns)
  assert_equal ["Tagged", "Tracked"], info.concern_names
  assert_equal [0, 0], info.concern_from
  assert_equal ["tagged"], info.scopes.map { |s| s.name }
  assert_equal ["author", "notes"], info.associations.map { |a| a.name }
  out = Cybertrain::Gen::ConcernsEmitter.emit_models([info], tmp_concerns)
  tagged = out.index("  # Tagged (include Tagged at app/models/doc.rb:2)\n")
  tracked = out.index("  # Tracked (include Tagged at app/models/doc.rb:2)\n")
  refute tagged.nil?
  refute tracked.nil?
  assert tagged < tracked
  assert_equal 1, occurrences(out, "has_many :notes")
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::ModelScan.scan_source("app/models/doc.rb", "class Doc\n  include Looped\nend\n", tmp_concerns) }
  assert_equal "concern cycle: Looped includes Looped", msg
end

test "a model concern's class_methods name may not be a scope or a model class method; an instance method's is fine" do
  scoped = Cybertrain::Gen::ModelScan.scan_source("app/models/doc.rb", "class Doc\n  include Paged\n  scope :recent, -> { order(id: :desc) }\nend\n", tmp_concerns)
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::ConcernValidation.check_model_concerns([scoped], tmp_concerns) }
  assert_equal "app/models/concerns/paged.rb:5: class_methods def recent: Doc, which includes Paged, has scope :recent " \
               "(app/models/doc.rb:3), and both would define Doc.recent; rename one", msg
  # Without the scope, `where` is the next name refused: every model has it.
  plain = Cybertrain::Gen::ModelScan.scan_source("app/models/doc.rb", "class Doc\n  include Paged\nend\n", tmp_concerns)
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::ConcernValidation.check_model_concerns([plain], tmp_concerns) }
  assert_equal "app/models/concerns/paged.rb:6: class_methods def where: every model and Relation already has where " \
               "(Cybertrain::Model, Cybertrain::Relation); a forwarder would replace it in Doc, so rename it", msg
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/doc.rb", "class Doc\n  include Tracked\n\n  def recent = 0\nend\n", tmp_concerns)
  paged = Cybertrain::Gen::ConcernScan.find(tmp_concerns, "Paged")
  # Doc#recent, and slug_sane, an instance method of its concern Tracked.
  assert_includes info.defined_methods, "recent"
  assert_includes info.defined_methods, "slug_sane"
  assert_nil Cybertrain::Gen::ConcernValidation.check_model_class_method(info, paged, "recent", 5)
  assert_nil Cybertrain::Gen::ConcernValidation.check_model_class_method(info, paged, "slug_sane", 5)
  assert_nil Cybertrain::Gen::ConcernValidation.check_model_class_method(info, paged, "per_page", 7)
  # Compiled, on the fixture: Visible's class_methods has summary, which
  # Post defines as an instance method.
  assert_equal "posts", Post.summary
  assert_equal "posts", Visible.summary
  assert_equal "Sho", Post.new(title: "Shown").summary
  assert_includes File.read("#{FIXTURE}/gen/concerns.rb"), "class Post\n  def self.summary(...) = Visible.summary(...)\n"
end

test "a model concern named relative to its module is resolved as Ruby resolves it; an unreached one is refused" do
  root = Dir.mktmpdir("cybertrain-model-concerns-nested")
  Cybertrain::Gen::SourceText.make_dirs("#{root}/app/models/concerns/shop")
  File.write("#{root}/app/models/concerns/shop/priced.rb",
             "module Shop\n  module Priced\n    extend ActiveSupport::Concern\n\n    included do\n      scope :cheap, -> { where(price: 1) }\n    end\n  end\nend\n")
  File.write("#{root}/app/models/concerns/shop/bundle.rb",
             "module Shop\n  module Bundle\n    extend ActiveSupport::Concern\n\n    included do\n      include Priced\n    end\n  end\nend\n")
  File.write("#{root}/app/models/concerns/shop/kit.rb",
             "module Shop\n  module Kit\n    extend ActiveSupport::Concern\n    include Priced\n  end\nend\n")
  concerns = Cybertrain::Gen::ConcernScan.scan_dir("#{root}/app/models")
  kit = concerns.find { |c| c.concern_name == "Shop::Kit" }
  assert_equal ["Shop::Priced"], kit.concern_includes
  # `include Priced` in Shop::Bundle's included body: Shop::Priced.
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/item.rb", "class Item\n  include Shop::Bundle\nend\n", concerns)
  assert_equal ["Shop::Bundle", "Shop::Priced"], info.concern_names
  assert_equal ["cheap"], info.scopes.map { |s| s.name }
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/item.rb", "class Item\n  include Shop::Kit\nend\n", concerns)
  assert_equal ["Shop::Priced", "Shop::Kit"], info.concern_names
  assert_equal ["cheap"], info.scopes.map { |s| s.name }
  msg = assert_raises("ArgumentError") do
    Cybertrain::Gen::ModelScan.scan_source("app/models/item.rb", "class Item\n  include Comparable\n  include Priced\nend\n", concerns)
  end
  assert_equal "app/models/item.rb:3: include Priced: no concern named Item::Priced or Priced, but Shop::Priced is a concern; " \
               "write include Shop::Priced", msg
end

test "an exception class above the extend line does not hide a model's concern" do
  refuse = "module Gate\n  class Refused < StandardError\n  end\n\n  class Late < Refused; end\n  extend ActiveSupport::Concern\nend\n"
  assert Cybertrain::Gen::ConcernScan.concern_file?("gate.rb", refuse)
  assert Cybertrain::Gen::ConcernScan.concern_file?("gate.rb", "module Blog\n  module Gate\n    class A; end\n    extend ActiveSupport::Concern\n  end\nend\n")
  # Of a class, or beside the one the file is named for.
  refute Cybertrain::Gen::ConcernScan.concern_file?("post.rb", "class Post\n  module Gate\n    extend ActiveSupport::Concern\n  end\nend\n")
  refute Cybertrain::Gen::ConcernScan.concern_file?("post.rb", "module Blog\n  class Post\n  end\n\n  module Gate\n    extend ActiveSupport::Concern\n  end\nend\n")
end

test "a concern is the module that extends ActiveSupport::Concern, whatever stands before it" do
  gate = "  module Gate\n    extend ActiveSupport::Concern\n\n    included do\n      scope :open, -> { where(open: true) }\n    end\n  end\n"
  flat = "module Gate\n  extend ActiveSupport::Concern\n\n  included do\n    scope :open, -> { where(open: true) }\n  end\nend\n"
  ["", "  class Err < StandardError; end\n", "  class Err < StandardError\n    def x\n    end\n  end\n\n", "  LIMIT = 3\n",
   "  def self.table_name_prefix = \"admin_\"\n", "  def self.x\n    1\n  end\n", "  module Other\n  end\n"].each do |above|
    [above + gate, above.gsub(/^  /, "") + flat].each do |body|
      source = "module Admin\n#{body}end\n"
      assert Cybertrain::Gen::ConcernScan.concern_file?("app/models/admin/gate.rb", source)
      info = Cybertrain::Gen::ConcernScan.scan_source("app/models/admin/gate.rb", source)
      assert_equal "Admin::Gate", info.concern_name
      assert_equal 1, info.included_body.size
    end
  end
end

# The files under app/models of a new application.
def model_tree(files)
  root = Dir.mktmpdir("cybertrain-model-tree")
  files.each do |path, source|
    Cybertrain::Gen::SourceText.make_dirs(File.dirname("#{root}/app/models/#{path}"))
    File.write("#{root}/app/models/#{path}", source)
  end
  root
end

EXPIRY = "  extend ActiveSupport::Concern\n  LIMIT = 4\n  included do\n    before_save { LOG << LIMIT }\n  end\n" \
         "  class_methods do\n    def limit = LIMIT\n    MORE = 5\n  end\n"

test "a concern in a class's own name is opened as its file opens it" do
  { "module Post::Expiry\n#{EXPIRY}end\n" => ["module Post::Expiry"],
    "class Post < ApplicationRecord\n  # Words.\n  module Expiry\n#{EXPIRY}  end\nend\n" => ["class Post", "module Expiry"],
    "module Post\n  module Expiry\n#{EXPIRY}  end\nend\n" => ["module Post", "module Expiry"],
    "module Post\n  module Expiry\n#{EXPIRY.sub("  extend ActiveSupport::Concern\n", "")}  end\nend\n" =>
      ["module Post", "module Expiry"] }.each do |source, scopes|
    assert Cybertrain::Gen::ConcernScan.concern_file?("app/models/post/expiry.rb", source) || !source.include?("extend")
    info = Cybertrain::Gen::ConcernScan.scan_source("app/models/post/expiry.rb", source)
    assert_equal "Post::Expiry", info.concern_name
    assert_equal scopes, info.concern_scopes
    text = Cybertrain::Gen::ConcernsEmitter.class_methods_modules([info])
    assert_includes text, "\n#{scopes[0]}\n"
    hook = Cybertrain::Gen::ConcernsEmitter.include_hook(info)
    assert_includes hook, "\nmodule Post::Expiry\n  def self.included(base)\n"
    refute hook.include?("module Post\n")
  end
end

test "a class around a module in the old form is its namespace too" do
  source = "class Post\n  module Old\n    def self.included(base)\n      base.class_eval do\n        after_save :a\n" \
           "      end\n    end\n  end\nend\n"
  info = Cybertrain::Gen::ConcernScan.scan_source("app/models/post/old.rb", source)
  assert_equal ["Post::Old", "class Post", "module Old"], [info.concern_name] + info.concern_scopes
end

test "a file of a model's directory that holds a concern is no model" do
  wrapped = "class Post < ApplicationRecord\n  module Expiry\n#{EXPIRY}  end\nend\n"
  root = model_tree({ "post.rb" => "class Post < ApplicationRecord\n  include Expiry\nend\n", "post/expiry.rb" => wrapped })
  infos = Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models")
  assert_equal [["Post"], ["Post::Expiry"]], [infos.map { |i| i.class_name }, infos[0].concern_names]
  # Of its own it declares: callbacks alone are enough.
  root = model_tree({ "post/tag.rb" => "class Post::Tag < ApplicationRecord\n  before_save { LOG << 1 }\nend\n" })
  msg = assert_raises("ModelScan::Error") { Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models") }
  assert_includes msg, "post/tag.rb:1: gen reads the models of app/models/*.rb, not of its directories; move Post::Tag"
end

test "a concern of an STI parent, included again below it, brings in nothing" do
  deep = "module Deep\n  extend ActiveSupport::Concern\n  included do\n    validate { errors.add(:base, title) }\n" \
         "    has_many :notes\n    scope :lim, -> { limit(1) }\n  end\nend\n"
  root = model_tree({ "concerns/deep.rb" => deep, "post.rb" => "class Post < ApplicationRecord\n  include Deep\nend\n",
                      "a_story.rb" => "class AStory < Post\n  include Deep\nend\n" })
  story = Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models").find { |i| i.class_name == "AStory" }
  assert_equal [0, 0, 0], [story.custom_validations.size, story.associations.size, story.scopes.size]
  assert_equal [["Deep"], []], [story.inherited_concerns, story.concern_names]
end

test "__FILE__ and __dir__ in a copy are the file's own" do
  text = "FROM = __dir__ # __dir__\nA = \"__FILE__ \#{File.basename(__FILE__)}\"\nB = \"__dir__\"\n"
  place = "File.expand_path(\"../../../app/models"
  assert_equal "FROM = #{place}\", __dir__) # __dir__\nA = \"__FILE__ \#{File.basename(#{place}/post.rb\", __dir__))}\"\n" \
               "B = \"__dir__\"\n",
               Cybertrain::Gen::LiftedFiles.placed("app/models/post.rb", "gen/lifted/models/post.rb", text)
end

test "a byte order mark is no part of a file" do
  root = model_tree({ "post.rb" => "\uFEFFclass Post < ApplicationRecord\n  before_save { self.a = 1 }\nend\n" })
  info = Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models")[0]
  assert_equal %w[Post ApplicationRecord], [info.class_name, info.model_base]
  assert info.lift.lift_text.start_with?("class Post")
end

test "a concern gen would lose is refused" do
  gate = "  module Gate\n    extend ActiveSupport::Concern\n\n    included do\n      scope :open, -> { where(open: true) }\n    end\n  end\n"
  msg = assert_raises("ArgumentError") do
    Cybertrain::Gen::ConcernScan.concern_file?("app/models/post.rb", "class Post < ApplicationRecord\n#{gate}  include Gate\nend\n")
  end
  assert_equal "app/models/post.rb:2: gen reads a concern from a file of its own, and Post::Gate, whose included block it would " \
               "lose, stands in the file of Post; move the module to a file of its name", msg
  msg = assert_raises("ArgumentError") do
    Cybertrain::Gen::ConcernScan.concern_file?("app/models/admin/gate.rb", "module Admin\n#{gate}#{gate.sub("Gate", "Lock")}end\n")
  end
  assert_includes msg, "app/models/admin/gate.rb:9: gen reads a concern from a file of its own, and Admin::Lock, whose included block"
  assert_includes msg, "stands beside Admin::Gate"
end

test "a model's concern beside it, with an exception class of its own, is still a concern" do
  root = Dir.mktmpdir("cybertrain-model-concerns-beside")
  Cybertrain::Gen::SourceText.make_dirs("#{root}/app/models/card")
  File.write("#{root}/app/models/card/entropic.rb",
             "module Card::Entropic\n  extend ActiveSupport::Concern\n\n  class PostponeError < StandardError; end\n\n" \
             "  included do\n    scope :stale, -> { where(price: 1) }\n  end\nend\n")
  File.write("#{root}/app/models/card/entry.rb", "class Card::Entry < Struct\n  include Comparable\nend\n")
  concerns = Cybertrain::Gen::ConcernScan.scan_dir("#{root}/app/models")
  assert_equal ["Card::Entropic"], concerns.map { |c| c.concern_name }
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/card.rb", "class Card\n  include Entropic\nend\n", concerns)
  assert_equal ["stale"], info.scopes.map { |s| s.name }
end

Cybertrain::Test.run!
