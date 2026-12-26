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
  assert_equal "app/models/post.rb:3: before_save takes method names or a block, and gen cannot read -> { x }: write " \
               "a method of the model and name it (before_save :my_method)",
               refusal { scan_model("\n  before_save -> { x }\n") }
  assert_includes refusal { scan_model("  before_save *NAMES\n") }, "gen cannot read *NAMES"
  assert_includes refusal { scan_model("  before_save Auditor.new\n") }, "gen cannot read Auditor.new"
  assert_includes refusal { scan_model("  before_save :\"a\#{1}\"\n") }, "gen cannot read"
  assert_equal "app/models/post.rb:2: if: takes a method name (a Symbol) or an Array of them, and gen cannot read " \
               "-> { draft? }: write a method of the model and name it (if: :my_condition?)",
               refusal { scan_model("  before_save :a, if: -> { draft? }\n") }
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
                       "    else super\n    end\n  end\nend\n"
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

Cybertrain::Test.run!
