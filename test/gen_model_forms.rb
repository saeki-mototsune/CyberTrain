require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator/models_emitter"

# The declarations of a model in the forms Rails applications write them, as
# gen reads and writes them (docs/design.md D267): the text of the methods,
# and the refusals of what gen cannot write.

module ModelForms
  def self.scan(lines, file = "app/models/post.rb")
    Cybertrain::Gen::ModelScan.scan_source(file, "class Post\n#{lines.map { |line| "  #{line}\n" }.join}end\n")
  end

  def self.scopes(lines)
    info = scan(lines)
    Cybertrain::Gen::ModelValidation.scopes_of(info, info.class_methods, info.enums)
  end

  def self.scope_text(lines) = Cybertrain::Gen::ModelsEmitter.scope_relation_method(scopes(lines).last)

  def self.class_text(lines) = Cybertrain::Gen::ModelsEmitter.scope_class_method(scopes(lines).last)
end

test "a scope's lambda in every spelling" do
  ["scope :old, -> { order(:id) }", "scope :old, lambda { order(:id) }", "scope :old, proc { order(:id) }",
   "scope :old, Proc.new { order(:id) }", "scope(:old, -> { order(:id) })", "scope(:old, -> do order(:id) end)"].each do |line|
    assert_equal "  def old = (order(:id))\n", ModelForms.scope_text([line])
    assert_equal "  def self.old = all.old\n", ModelForms.class_text([line])
  end
  ["scope :by, ->(a, b = 2) { where(a: a, b: b) }", "scope :by, -> a, b = 2 { where(a: a, b: b) }",
   "scope :by, lambda { |a, b = 2| where(a: a, b: b) }"].each do |line|
    assert_equal "  def by(a, b = 2) = (where(a: a, b: b))\n", ModelForms.scope_text([line])
    assert_equal "  def self.by(a, b = 2) = all.by(a, b)\n", ModelForms.class_text([line])
  end
  assert_equal "  def by(it) = (where(a: it))\n", ModelForms.scope_text(["scope :by, -> { where(a: it) }"])
  assert_equal "  def every = (self)\n", ModelForms.scope_text(["scope :every, -> { }"])
end

test "a scope's parameters are passed on by the class's method" do
  line = "scope :x, ->(q, at = [1, 2], *rest, user:, on: { a: 1 }, **more) { where(a: q) }"
  assert_equal "  def self.x(q, at = [1, 2], *rest, user:, on: { a: 1 }, **more) = " \
               "all.x(q, at, *rest, user: user, on: on, **more)\n", ModelForms.class_text([line])
end

test "a scope over several lines, with a body that may be nil or returns" do
  lines = ["scope :by, ->(sort) do", "  case sort", "  when \"new\" then order(id: :desc)", "  when \"old\"",
           "    order(:id)", "  end", "end"]
  assert_equal "  def by(sort) = ((case sort; when \"new\" then order(id: :desc); when \"old\"; order(:id); end) || self)\n",
               ModelForms.scope_text(lines)
  assert_equal "  def by(a) = ((where(a: a) if a) || self)\n", ModelForms.scope_text(["scope :by, ->(a) { where(a: a) if a }"])
  assert_equal "  def one = ((limit(1).first) || self)\n", ModelForms.scope_text(["scope :one, -> { limit(1).first }"])
  assert_equal "  def by__scope(a, b: 1) = (return if a.nil?; where(a: a, b: b))\n" \
               "  def by(a, b: 1) = by__scope(a, b: b) || self\n",
               ModelForms.scope_text(["scope :by, lambda { |a, b: 1|", "  next if a.nil?", "", "  where(a: a, b: b)", "}"])
  assert_equal "  def by(a) = (where(a: a.map { |x| next 1 if x; 2 }))\n",
               ModelForms.scope_text(["scope :by, ->(a) { where(a: a.map { |x| next 1 if x; 2 }) }"])
end

test "a scope reads the class's constants by their full names" do
  lines = ["MAX = 3", "class Kind; end", "scope :top, ->(n = MAX) { limit(n).where(b: Other::MAX, c: \"\#{MAX}\", d: Kind) }"]
  assert_equal "  def top(n = Post::MAX) = (limit(n).where(b: Other::MAX, c: \"\#{Post::MAX}\", d: Post::Kind))\n",
               ModelForms.scope_text(lines)
  msg = assert_raises("ModelScan::Error") { ModelForms.scan(["MAX = 3", "private_constant :MAX", "scope :top, -> { limit(MAX) }"]) }
  assert_equal "app/models/post.rb:4: scope :top reads MAX, a private_constant, which the relation's class cannot; " \
               "take it out of private_constant, or put the value in the scope", msg
end

test "a scope calls the class's methods" do
  lines = ["enum :state, [:open, :shut]", "scope :like, ->(q) { where(\"a LIKE ?\", \"%\#{sanitize_sql_like(q)}%\").where(b: states[:open]) }"]
  assert_equal "  def like(q) = (where(\"a LIKE ?\", \"%\#{Post.sanitize_sql_like(q)}%\").where(b: Post.states[:open]))\n",
               ModelForms.scope_text(lines)
  lines = ["def self.usual(n) = where(a: n)", "scope :top, ->(n) { usual(n).limit(1) }"]
  msg = assert_raises("ModelScan::Error") { ModelForms.scopes(lines) }
  assert_equal "app/models/post.rb:3: scope :top calls usual, a method of the class, which Rails runs within the " \
               "relation's conditions; make usual a scope, or write Post.usual when it needs none of them", msg
  assert_equal 1, ModelForms.scopes(["def self.usual(n) = where(a: n)", "scope :top, ->(usual) { where(a: usual) }"]).size
end

test "what a scope cannot be is refused by name" do
  [["scope :top, TopPosts", "scope :top takes a lambda here, not TopPosts, whose call gen cannot give the relation; " \
                            "write its query in the lambda: scope :top, ->(args) { ... }"],
   ["scope :top, -> { limit(1) } do", "scope :top: gen does not read a block that adds methods to the scope's " \
                                      "relation; write them as scopes, or as class methods that take the relation"],
   ["scope :top, ->((a, b)) { limit(a) }", "scope :top: gen reads parameters with names of their own, with or without " \
                                           "a default, *names and **options (got (a, b))"],
   ["scope :top, ->(a, &blk) { limit(a) }", "scope :top: gen reads parameters with names of their own, with or without " \
                                            "a default, *names and **options (got &blk)"],
   ["scope :top, -> { limit(_1) }", "name the parameter of this scope's lambda (_1 is not read)"]].each do |line, why|
    msg = assert_raises("ModelScan::Error") { ModelForms.scan(line.end_with?(" do") ? [line, "end"] : [line]) }
    assert_equal "app/models/post.rb:2: #{why}", msg
  end
end

test "an enum's labels are what gen can compute from the text" do
  labels = lambda do |lines|
    e = ModelForms.scan(lines).enums.last
    e.enum_labels.each_with_index.map { |label, k| "#{label}=#{e.enum_values[k]}" }.join(" ")
  end
  assert_equal "a=\"a\" b=\"b\"", labels.call(["enum :x, %w[ a b ].index_by(&:itself)"])
  assert_equal "a=\"a\" b=\"b\"", labels.call(["enum :x, %i[a b].index_with(&:to_s)"])
  assert_equal "a=\"a\" b=\"b\"", labels.call(["enum :x, %i[a b].index_by(&:to_sym), scopes: false"])
  assert_equal "a=0 b=1 c=2", labels.call(["A = %i[a b].freeze", "B = [*A, :c]", "enum :x, B"])
  assert_equal "a=1 b=2000", labels.call(["A = { a: 1 }", "enum :x, { **A, b: 2_000 }"])
  assert_equal "a=1 b=2", labels.call(["enum :x, a: 1, b: 2"])
  assert_equal "a=0 b=1", labels.call(["enum x: [:a, :b], _prefix: true, _default: :b"])
  assert_equal "ios=\"iOS\"", labels.call(["NAMES = {", "  ios: \"iOS\", # the phone", "}.freeze", "enum :x, NAMES"])
end

test "an enum gen cannot tell the labels of is refused" do
  why = "gen needs the labels and the options when it writes the methods, and cannot tell what"
  tail = "is; write them out, or in a constant of the class"
  [["enum :x, Kind.all", "enum :x: #{why} Kind.all #{tail}"],
   ["enum :x, KINDS.index_by { |k| k }", "enum :x: #{why} KINDS.index_by { |k| k } #{tail}"],
   ["enum :x, [:a], default: -> { :a }", "enum :x: #{why} default: -> { :a } #{tail}"],
   ["enum :x, [:a], prefix: 3", "enum :x: prefix: takes true, false or a word (got 3)"],
   ["enum :x, { a: 1.5 }", "enum :x: the value of a must be an Integer or a String"],
   ["enum :x, :a", "enum :x takes its labels as an Array or a Hash: enum :x, [:a, :b]"]].each do |line, want|
    assert_equal "app/models/post.rb:2: #{want}", assert_raises("ModelScan::Error") { ModelForms.scan([line]) }
  end
end

def rule_calls(lines)
  ModelForms.scan(lines).rule_calls.map { |c| "#{c.rule_use}:#{c.rule_method}" }
end

test "a rule's older spelling is read as a validates" do
  read = lambda { |line| Cybertrain::Gen::RuleScan.as_validates(line, line, line) }
  assert_equal "validates :a, :b, length: { maximum: 3, if: :x? }",
               read.call("validates_length_of :a, :b, maximum: 3, if: :x?")
  assert_equal "validates :a, presence: true", read.call("validates_presence_of(:a)")
  assert_equal "validates :a, inclusion: { in: [1, 2] }", read.call("validates_inclusion_of(:a, in: [1, 2])")
  info = ModelForms.scan(["validates_uniqueness_of :a, :b, scope: %i[c d], if: :x?", "validates_confirmation_of :e",
                          "validates_acceptance_of(", "  :f", ")"])
  assert_equal %w[a b], info.unique_columns
  assert_equal ["x?"], info.condition_methods
  assert_equal %w[e_confirmation f], info.virtual_attributes
  assert info.declares_rules?
end

test "what a rule calls by its name" do
  assert_equal ["value:kinds", "value:low"],
               rule_calls(["validates :a, inclusion: { in: :kinds }, numericality: { greater_than: :low, less_than: 3 }"])
  assert_equal ["value:top"], rule_calls(["validates_length_of :a, maximum: :top, message: :too_much"])
  assert_equal ["scopes:"], rule_calls(["validates :a, uniqueness: { scope: %i[b c] }"])
  assert_equal [], rule_calls(["validates :a, uniqueness: { scope: :b }, inclusion: { in: %w[a b] }, email: { with: :x }"])
  assert_equal ["message:validates_l2__post", "each:validates_each_l3__post"],
               rule_calls(["validates :a, presence: { message: ->(a, b) { \"no\" } }", "validates_each(:a) { |r, a, v| r.x }"])
end

test "except_on: of a validate line" do
  v = ModelForms.scan(["validate :a, on: :create, except_on: %i[x y]"]).custom_validations[0]
  assert_equal "create !x !y", v.on
  src = Cybertrain::Gen::ModelsEmitter.emit_custom_validations([v])
  assert_includes src, "    self.a if context == :create && context != :x && context != :y\n"
end

test "what a rule names has to be a method of the model or its subclass" do
  schema = Cybertrain::Schema.define(version: "1") do |s|
    s.create_table "posts" do |t|
      t.string "kind"
      t.string "type"
    end
  end
  write = lambda do |post, note|
    infos = Array.new(0) { Cybertrain::Gen::ModelInfo.empty("", "", Array.new(0) { "" }) }
    [["post", "class Post\n  #{post}\nend\n"], ["note", "class Note < Post\n  #{note}\nend\n"]].each do |name, text|
      info = Cybertrain::Gen::ModelScan.scan_source("app/models/#{name}.rb", text)
      infos << info unless info.nil?
    end
    Cybertrain::Gen::ModelsEmitter.outputs(schema, infos)["gen/models/post.rb"].to_s
  end
  assert_equal "app/models/post.rb:2: the option :kinds of a rule names no method of Post: define it in " \
               "app/models/post.rb (the rule asks it of each record)",
               assert_raises("ModelScan::Error") { write.call("validates :kind, inclusion: { in: :kinds }", "") }
  refute write.call("validates :kind, comparison: { equal_to: :type }", "").include?("validation_value__rule")
  assert_equal "app/models/note.rb:2: if: / unless: :odd? names no method of Note: define it in app/models/note.rb",
               assert_raises("ModelScan::Error") { write.call("", "validates :kind, presence: true, if: :odd?") }
  assert_equal "app/models/note.rb:2: validate :a is Post's too, and would run twice; keep one of them",
               assert_raises("ModelScan::Error") { write.call("validate :a\n  def a = 1", "validate :a") }
  assert_includes write.call("def odd? = true", "validates :kind, presence: true, if: :odd?"), "when :odd? then self.odd?"
end

Cybertrain::Test.run!
