require "tmpdir"
require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require "cybertrain/generator/concerns_emitter"

# What gen reads of a model's callback lines (ModelCallbackScan), the hooks
# it writes for them and what it refuses (docs/design.md D264).
# test/model_callbacks_rails.rb runs the generated models.

CB_SCHEMA = Cybertrain::Schema.define do |s|
  s.create_table "posts" do |t|
    t.string "title", null: false
    t.string "name"
    t.string "type"
    t.references :author, null: true
    t.boolean "published", null: false, default: "0"
    t.integer "views", null: false, default: "0"
    t.json "data"
  end
  s.create_table "authors" do |t|
    t.string "name"
  end
end

def scan_model(body, name = "Post", file = "post")
  Cybertrain::Gen::ModelScan.scan_source("app/models/#{file}.rb", "class #{name}\n#{body}end\n")
end

def emitted(*infos)
  list = Array.new(0) { Cybertrain::Gen::ModelInfo.empty("", "", Array.new(0) { "" }) }
  infos.each { |info| list << info unless info.nil? }
  Cybertrain::Gen::ModelsEmitter.outputs(CB_SCHEMA, list)["gen/models/post.rb"]
end

def callback_names(body)
  source = scan_model(body).callback_source
  source.source_decls.map { |d| "#{d.decl_kind} #{d.decl_event}: #{d.decl_names.join(",")} if #{d.decl_conditions.join(",")}" }
end

# The message of the refusal the block raises, "" when it raises none.
def refusal
  yield
  ""
rescue Cybertrain::Gen::ModelScan::Error => e
  e.message
end

test "every way a line names its methods is read" do
  assert_equal ["before save: a,b if "], callback_names("  before_save :a, :b\n")
  assert_equal ["before save: a,b if "], callback_names("  before_save(:a,\n              :b)\n")
  assert_equal ["after create: a,b if c"], callback_names("  after_create \"a\", 'b', if: :c\n")
  assert_equal ["around update: a if c?,d,e"], callback_names("  around_update :a, if: %i[c? d], unless: [:e]\n")
  assert_equal ["before validation: a if "], callback_names("  before_validation :a, on: [:create, :sign_up]\n")
  assert_equal ["before save: a,b,c,d if "], callback_names("  before_save(*%i[a b], *[:c, :\"d\"])\n")
  assert_equal ["after commit: a if "], callback_names("  after_commit :a, on: %i[create update]\n")
  assert_equal ["after commit: a if "], callback_names("  after_create_commit :a\n")
  assert_equal ["before before_commit: a if "], callback_names("  before_commit :a\n")
  assert_equal ["before save: a if b"], callback_names("  before_save :a, :if => :b\n")
  assert_equal ["before save: a if "], callback_names("  self.before_save :a unless ENV[\"QUIET\"]\n")
  assert_equal ["after save: a if "], callback_names("  after_save :a do |post|\n    post.x(1)\n  end\n")
  assert_equal ["after save: a if b"], callback_names("  after_save(:a, if: :b) { |post| post.x }\n")
  assert_equal ["after save:  if "], callback_names("  after_save { |post| post.x if post.y }\n")
  assert_equal ["after commit:  if "], callback_names("  after_commit(on: :create) { |post| post.x }\n")
  assert_equal ["before save: a if "], callback_names("  before_save :a, if: nil # and why\n")
  assert_equal ["after save: a if b"], callback_names("  skip_callback :save, :after, :a, if: :b, raise: false\n")
end

test "a line is read in a class method and under an if, not in an instance method" do
  body = <<-'RUBY'
    if ENV["AUDIT"]
      after_save :audit
    end

    def self.tracked
      before_save :track
    end

    class << self
      def counted
        after_create :count_it
      end
    end

    def before_save(value) = value

    def work
      before_save value
      after_create(1)
    end
  RUBY
  assert_equal ["after save: audit if ", "before save: track if ", "after create: count_it if "], callback_names(body)
end

test "what gen cannot read is refused with its place and what to write" do
  assert_equal "app/models/post.rb:3: before_save takes method names or a block, and gen cannot read LATE.pop: write " \
               "a method of the model and name it (before_save :my_method)",
               refusal { scan_model("\n  before_save LATE.pop\n") }
  assert_includes refusal { scan_model("  before_save *NAMES\n") }, "gen cannot read *NAMES"
  assert_includes refusal { scan_model("  before_save :\"a\#{1}\"\n") }, "gen cannot read"
  assert_equal "app/models/post.rb:2: if: takes a method name (a Symbol) or an Array of them, and gen cannot read " \
               "DRAFT: write a method of the model and name it (if: :my_condition?)",
               refusal { scan_model("  before_save :a, if: DRAFT\n") }
  assert_includes refusal { scan_model("  before_save :a, unless: \"x\"\n") }, "gen cannot read \"x\""
  assert_includes refusal { scan_model("  before_save :a, on: :create\n") }, "before_save has no option on:"
  assert_includes refusal { scan_model("  after_save :a, order: 1\n") }, "after_save has no option order:"
  assert_includes refusal { scan_model("  skip_callback :load, :a\n") }, "skip_callback takes the event first"
  assert_includes refusal { scan_model("  %i[a b].each { |n| before_save n }\n") },
                  "gen reads before_save only at the start of a line of its own"
  assert_includes refusal { scan_model("  before_save :a; after_save :b\n") }, "gen reads after_save only"
end

test "a model names its callbacks in three tables, and one with blocks alone gets nothing" do
  out = emitted(scan_model("  before_save :tidy, :name, if: :ready?\n  around_save :time_it\n\n" \
                           "  def tidy = 1\n  def ready? = true\n  def time_it = yield\n"))
  assert_includes out, "\n  def run_callback(name)\n    case name\n    when :tidy then tidy\n" \
                       "    when :name then self.name\n    else super\n    end\n    nil\n  end\n" \
                       "\n  def run_around(name, &block)\n    case name\n    when :time_it then time_it(&block)\n" \
                       "    else super\n    end\n    nil\n  end\n" \
                       "\n  def callback_condition?(name)\n    case name\n    when :ready? then !!ready?\n" \
                       "    else super\n    end\n  end\n"
  refute out.include?("__callbacks")
  plain = emitted(scan_model(""))
  assert_equal plain, emitted(scan_model("  before_save { |post| post.title = post.title.strip }\n"))
end

test "after_find and after_initialize are called by the models that declare them alone" do
  hook = "  def loaded__callbacks = run_loaded__callbacks\n"
  line = "    run_initialized__callbacks unless attrs.equal?(Cybertrain::Model::NO_ATTRIBUTES)\n"
  refute emitted(scan_model("  after_save { |post| post.x }\n")).include?("__callbacks")
  found = emitted(scan_model("  after_find { |post| post.x }\n"))
  assert_includes found, hook
  refute found.include?(line)
  made = emitted(scan_model("  after_initialize { |post| post.x }\n"))
  assert_includes made, hook
  assert_includes made, line
  # A subclass's own, not its parent's.
  guide = Cybertrain::Gen::ModelScan.scan_source("app/models/guide.rb",
                                                 "class Guide < Post\n  after_initialize { |g| g.x }\nend\n")
  parts = emitted(scan_model(""), guide).split("class Guide < Post\n")
  refute parts[0].include?("__callbacks")
  assert_includes parts[1], hook
  assert_includes parts[1], line
end

test "a name that nothing answers is refused" do
  assert_equal "app/models/post.rb:2: before_save: :tidy names no method of Post: define it in app/models/post.rb (the " \
               "generated run_callback calls it)", refusal { emitted(scan_model("  before_save :tidy\n")) }
  assert_includes refusal { emitted(scan_model("  after_save :a, unless: :quiet?\n\n  def a = 1\n")) },
                  "after_save: if: / unless: :quiet? names no method of Post"
end

test "a name gen may generate, or the class may get elsewhere, is let through" do
  assert_equal "", refusal { emitted(scan_model("  before_save :a, if: :title_changed?\n\n  private def a = 1\n")) }
  assert_equal "", refusal { emitted(scan_model("  after_create :touch, :reload\n  after_save :a, if: :persisted?\n  def a = 1\n")) }
  %w[new_record? destroyed? marked_for_destruction? changed_for_autosave?].each do |name|
    assert_equal "", refusal { emitted(scan_model("  after_save :a, if: :#{name}\n  def a = 1\n")) }
  end
  assert_equal "", refusal { emitted(scan_model("  before_save :a, if: :author\n\n  def a\n    1\n  end\n")) }
  assert_equal "", refusal { emitted(scan_model("  before_save :a, if: :flag\n  attr_accessor :a, :flag\n")) }
  assert_equal "", refusal { emitted(scan_model("  delegate :notify, to: :author\n  after_save :notify\n")) }
  assert_equal "", refusal { emitted(scan_model("  include Notifying\n  after_save :notify\n")) }
end

test "a skip of a callback that no line declares is refused, unless raise: false" do
  skip = "  before_save :a\n  skip_callback :save, :after, :a\n\n  def a = 1\n"
  assert_equal "app/models/post.rb:3: skip_callback: Post has no after save callback :a (a block has no name to skip " \
               "it by; `raise: false` lets a missing one pass)", refusal { emitted(scan_model(skip)) }
  assert_equal "", refusal { emitted(scan_model(skip.sub(":after, :a", ":after, :a, raise: false"))) }
  guide = Cybertrain::Gen::ModelScan.scan_source("app/models/guide.rb",
                                                 "class Guide < Post\n  skip_callback :save, :before, :a\nend\n")
  assert_equal "", refusal { emitted(scan_model("  before_save :a\n\n  def a = 1\n"), guide) }
end

test "a subclass's names go to a table of its own, and may be its parent's methods" do
  guide = Cybertrain::Gen::ModelScan.scan_source("app/models/guide.rb",
                                                 "class Guide < Post\n  after_save :a, :b\n\n  def b = 2\nend\n")
  parts = emitted(scan_model("  before_save :a\n\n  def a = 1\n"), guide).split("class Guide < Post\n")
  assert_includes parts[0], "    when :a then a\n    else super\n"
  assert_includes parts[1], "    when :a then a\n    when :b then b\n    else super\n"
end

TIDY_APP = Dir.mktmpdir("cybertrain-callback-concerns")

# The concern Tidy with one line in its `included` body.
def tidy_concern(line, more = "")
  dir = "#{TIDY_APP}/app/models/concerns"
  Cybertrain::Gen::SourceText.make_dirs(dir)
  File.write("#{dir}/tidy.rb", "module Tidy\n  extend ActiveSupport::Concern\n\n  included do\n    #{line}\n  end\n#{more}end\n")
  Cybertrain::Gen::ConcernScan.scan_dir("#{TIDY_APP}/app/models")[0]
end

# The refusal of `before_save :a, if: :<name>` in Post.
def condition_refusal(name, more = "")
  refusal { emitted(scan_model("  before_save :a, if: :#{name}\n#{more}\n  def a = 1\n")) }
end

test "a name that only looks like a column's is refused" do
  %w[titel? title_change? my_title retitle! title_was? posts author_idd].each do |name|
    assert_includes condition_refusal(name), "before_save: if: / unless: :#{name} names no method of Post"
  end
  assert_includes refusal { emitted(scan_model("  before_save :normalise_title\n\n  def normalize_title = 1\n")) },
                  "before_save: :normalise_title names no method of Post"
  %w[title title_changed? title_was title_change_to_be_saved saved_change_to_title? author author_id published?
     title? views? id].each do |name|
    assert_equal "", condition_refusal(name)
  end
  assert_includes condition_refusal("data?"), "; for a data that is not blank: def data? = data.present?"
end

test "a boolean column has its predicate, another column only one that a line names" do
  plain = emitted(scan_model(""))
  assert_includes plain, "\n  def published? = published == true\n"
  refute plain.include?("def title?")
  refute plain.include?("def views?")
  named = emitted(scan_model("  before_save :a, if: :title?, unless: [:views?]\n\n  def a = 1\n"))
  assert_includes named, "\n  def title? = "
  assert_includes named, "\n  def views? = "
  assert_includes emitted(scan_model("  validates :name, presence: true, if: :title?\n")), "\n  def title? = "
  guide = Cybertrain::Gen::ModelScan.scan_source("app/models/guide.rb",
                                                 "class Guide < Post\n  after_save :b, if: :title?\n\n  def b = 2\nend\n")
  assert_includes emitted(scan_model(""), guide).split("class Guide < Post\n")[0], "\n  def title? = "
end

test "a boolean column destroyed keeps its predicate" do
  schema = Cybertrain::Schema.define { |s| s.create_table("posts") { |t| t.boolean "destroyed", null: false } }
  source = Cybertrain::Gen::ModelsEmitter.outputs(schema, [scan_model("")])["gen/models/post.rb"]
  assert_includes source, "\n  def destroyed? = destroyed == true\n"
end

test "a closure's names ending in ? have their predicates, an instance method's have none" do
  ["before_save :a, if: -> { title? }", "after_save { a if title? }", "after_save { |post| post.a if post.title? }",
   "validates :name, presence: { if: -> { title? } }", "validate do\n    errors.add(:name) if title?\n  end"].each do |line|
    assert_includes emitted(scan_model("  #{line}\n\n  def a = 1\n")), "\n  def title? = "
  end
  refute emitted(scan_model("  before_save :a\n\n  def a = title?\n\n  def b\n    title?\n  end\n")).include?("def title?")
end

test "a predicate the model defines, or may get elsewhere, is not generated" do
  refute emitted(scan_model("  def published? = true\n")).include?("def published?")
  refute emitted(scan_model("  def published?\n    true\n  end\n")).include?("def published?")
  refute emitted(scan_model("  alias_method :published?, :published\n")).include?("def published?")
  refute emitted(scan_model("  alias published? published\n")).include?("def published?")
  refute emitted(scan_model("  delegate :nick, :published?, to: :author\n")).include?("def published?")
  refute emitted(scan_model("  define_method(:published?) { true }\n")).include?("def published?")
  refute emitted(scan_model("  include Publishing\n")).include?("def published?")
end

test "validates if: takes the names the callbacks take" do
  line = ->(name) { "  validates :name, presence: true, if: :#{name}\n" }
  assert_equal "", refusal { emitted(scan_model(line.call("published?"))) }
  assert_equal "", refusal { emitted(scan_model(line.call("title_changed?"))) }
  assert_includes refusal { emitted(scan_model(line.call("titel?"))) }, "if: / unless: :titel? names no method of Post"
  assert_includes refusal { emitted(scan_model(line.call("publishd?"))) }, "names no method of Post"
end

test "a skip in a class that may get callbacks elsewhere is let through" do
  skip = "  skip_callback :save, :before, :audit\n"
  assert_includes refusal { emitted(scan_model(skip)) }, "Post has no before save callback :audit"
  assert_equal "", refusal { emitted(scan_model("  include Auditing\n#{skip}")) }
end

test "a method every subclass of an STI parent has is left to them" do
  parent = "  before_save :weigh\n"
  sub = lambda do |name, body|
    Cybertrain::Gen::ModelScan.scan_source("app/models/#{name.downcase}.rb", "class #{name} < Post\n#{body}end\n")
  end
  weigh = "\n  def weigh = 1\n"
  out = emitted(scan_model(parent), sub.call("Guide", weigh), sub.call("Essay", weigh))
  refute out.split("class Essay < Post\n")[0].split("class Guide < Post\n")[0].include?("when :weigh")
  assert_equal 2, out.scan("    when :weigh then weigh\n").size
  assert_equal "", refusal { emitted(scan_model(parent), sub.call("Guide", weigh), sub.call("Essay", "  include Weighing\n")) }
  assert_equal "app/models/post.rb:2: before_save: :weigh names no method of Post: define it in app/models/post.rb or " \
               "in every subclass (Essay has none) (the generated run_callback calls it)",
               refusal { emitted(scan_model(parent), sub.call("Guide", weigh), sub.call("Essay", "")) }
end

test "a concern with callbacks tells the model where it is included, one without does not" do
  places = ->(concern) { Cybertrain::Gen::ConcernsEmitter.places_callbacks?(concern, [concern]) }
  hook = "\nmodule Tidy\n  def self.included(base)\n    Cybertrain::Model.note_include__callbacks(base, \"Tidy\")\n  end\nend\n"
  assert_equal hook, Cybertrain::Gen::ConcernsEmitter.include_hook(tidy_concern("before_save :tidy"))
  assert places.call(tidy_concern("before_save :tidy"))
  refute places.call(tidy_concern("validates :title, presence: true"))
end

test "a line that may define other methods keeps the predicate and the check of names it cannot give" do
  ["delegate :nick, to: :author", "alias_method :nick, :name", "alias nick name", "extend Nicknames",
   "define_method(:nick) { name }", "def_delegators :author, :nick", "alias_method :live?, :published?",
   "%w[a b].each { |n| define_method(n) { 1 } }"].each do |line|
    out = emitted(scan_model("  #{line}\n  before_save :a, if: :published?\n\n  def a = 1\n"))
    assert_includes out, "\n  def published? = published == true\n"
  end
  ["delegate :nick, to: :author", "alias_method :nick, :name", "alias nick name", "define_method(:nick) { name }",
   "def_delegators :author, :nick", "def_delegator :author, :name, :nick"].each do |line|
    assert_includes condition_refusal("publishd?", "  #{line}\n"), ":publishd? names no method of Post"
    assert_includes refusal { emitted(scan_model("  #{line}\n  validates :name, presence: true, if: :publishd?\n")) },
                    ":publishd? names no method of Post"
    assert_equal "", condition_refusal("nick", "  #{line}\n")
    assert_equal "", refusal { emitted(scan_model("  #{line}\n  validates :name, presence: true, if: :nick\n")) }
    assert_equal "", refusal { emitted(scan_model("  #{line}\n  validate :nick\n")) }
  end
end

test "a line that defines methods gen cannot read lets every name through" do
  ["%w[big old].each { |n| define_method(\"\#{n}?\") { true } }", "%w[big old].each { |n| attr_reader n }",
   "delegate(*NAMES, to: :author)", "delegate :old, to: :author, prefix: true", "delegate_missing_to :author",
   "send(:define_method, :big) { 1 }", "private attr_reader :big", "attr_accessor(*NAMES)", "class_eval SOURCE",
   "%w[big].each do |n|\n    define_method(n) { 1 }\n  end", "self.class_eval { flag }",
   "[Aging, Growing].each { |m| include m }", "include(Aging)", "include Aging.new(1)"].each do |line|
    assert_equal "", condition_refusal("big", "  #{line}\n")
  end
  # A call of the same word on something else gives the model nothing.
  assert_includes condition_refusal("big", "  LIST = [1].include?(2)\n"), ":big names no method of Post"
end

test "a predicate that a module gen has not read may define is refused where a line names it" do
  why = "app/models/post.rb:3: before_save: if: / unless: :published? may be a method of Publishing, which gen does " \
        "not read, so gen writes none: define it in app/models/post.rb, `def published? = published == true` or, for " \
        "the module's, `def published? = super`"
  assert_equal why, refusal { emitted(scan_model("  include Publishing\n  before_save :a, if: :published?\n\n  def a = 1\n")) }
  assert_includes condition_refusal("title?", "  include Publishing\n"), "`def title? = title.present?`"
  assert_includes refusal { emitted(scan_model("  include Publishing\n  validates :name, presence: true, if: :published?\n")) },
                  "app/models/post.rb:3: if: / unless: :published? may be a method of Publishing"
  assert_includes refusal { emitted(scan_model("  include Publishing\n  validate :a, if: :published?\n\n  def a = 1\n")) },
                  ":published? may be a method of Publishing"
  assert_equal "", condition_refusal("published?", "  include Publishing\n  def published? = super\n")
  assert_equal "", condition_refusal("other?", "  include Publishing\n")
end

test "an attribute has its predicate as a column has" do
  out = emitted(scan_model("  attribute :flag, :boolean\n  attribute :note, :string\n"))
  assert_includes out, "\n  def flag? = flag == true\n"
  refute out.include?("def note?")
  assert_includes emitted(scan_model("  attribute :note, :string\n  before_save :a, if: :note?\n\n  def a = 1\n")),
                  "\n  def note? = !note.to_s.strip.empty?\n"
  refute emitted(scan_model("  attribute :flag, :boolean\n\n  def flag? = true\n")).include?("def flag?")
end

test "an if: of validates may name what every subclass of an STI parent has" do
  parent = "  validates :name, presence: true, if: :heavy?\n"
  sub = lambda do |name, body|
    Cybertrain::Gen::ModelScan.scan_source("app/models/#{name.downcase}.rb", "class #{name} < Post\n#{body}end\n")
  end
  heavy = "\n  def heavy? = true\n"
  out = emitted(scan_model(parent), sub.call("Guide", heavy), sub.call("Essay", heavy))
  above = out.split("class Essay < Post\n")[0].split("class Guide < Post\n")[0]
  refute above.include?("when :heavy?")
  arm = "  def validation_condition?(name)\n    case name\n    when :heavy? then self.heavy? ? true : false\n" \
        "    else super\n    end\n  end\n"
  assert_equal 2, out.scan(arm).size
  assert_equal "app/models/post.rb:2: if: / unless: :heavy? names no method of Post: define it in app/models/post.rb " \
               "or in every subclass (Essay has none) (the generated validation_condition? calls it)",
               refusal { emitted(scan_model(parent), sub.call("Guide", heavy), sub.call("Essay", "")) }
end

test "a subclass whose method gen cannot see still has the arm its parent leaves to it" do
  sub = lambda do |name, body|
    Cybertrain::Gen::ModelScan.scan_source("app/models/#{name.downcase}.rb", "class #{name} < Post\n#{body}end\n")
  end
  out = emitted(scan_model("  before_save :weigh\n"), sub.call("Guide", "\n  def weigh = 1\n"),
                sub.call("Essay", "  include Weighing\n"))
  assert_equal 2, out.scan("    when :weigh then weigh\n").size
end

# The generated copy of the concern Tidy with these lines below its body.
def tidy_copy(more)
  concern = tidy_concern("before_save :tidy", more)
  Cybertrain::Gen::ConcernsEmitter.module_files([concern])["gen/concerns/models/concerns/tidy.rb"].to_s
end

test "a concern's own included hook is kept, and tells the model its place first" do
  note = "Cybertrain::Model.note_include__callbacks(base, \"Tidy\")"
  copy = tidy_copy("\n  def self.included(base) # last\n    super\n  end\n")
  assert_includes copy, "\n  def self.included(base); #{note}\n    super\n  end\n"
  assert_equal 1, copy.scan("note_include__callbacks").size
  copy = tidy_copy("\n  class << self\n    def included(base)\n      super\n    end\n  end\n")
  assert_includes copy, "\n    def included(base); #{note}\n      super\n    end\n"
  assert_equal 1, copy.scan("note_include__callbacks").size
  assert_includes tidy_copy("\n  def self.included(base) = super\n"), "\n  def self.included(base) = (#{note}; super)\n"
  # An instance method of that name is not the hook.
  assert_includes tidy_copy("\n  def included(base)\n    1\n  end\n"), "\nmodule Tidy\n  def self.included(base)\n"
  assert_includes refusal { tidy_copy("\n  def self.included(*bases)\n    super\n  end\n") },
                  "app/models/concerns/tidy.rb:8: gen adds a line to the concern's included hook and cannot read this " \
                  "one: write def self.included(base) on a line of its own"
end

Cybertrain::Test.run!
