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
  assert_equal "  def every = (dup)\n", ModelForms.scope_text(["scope :every, -> { }"])
  assert_equal "  def every = (dup)\n", ModelForms.scope_text(["scope :every, -> { self }"])
end

test "a scope's parameters are passed on by the class's method" do
  line = "scope :x, ->(q, at = [1, 2], *rest, user:, on: { a: 1 }, **more) { where(a: q) }"
  assert_equal "  def self.x(q, at = [1, 2], *rest, user:, on: { a: 1 }, **more) = " \
               "all.x(q, at, *rest, user: user, on: on, **more)\n", ModelForms.class_text([line])
end

test "a scope over several lines, with a body that may be nil or returns" do
  lines = ["scope :by, ->(sort) do", "  case sort", "  when \"new\" then order(id: :desc)", "  when \"old\"",
           "    order(:id)", "  end", "end"]
  assert_equal "  def by(sort) = ((case sort; when \"new\" then order(id: :desc); when \"old\"; order(:id); end) || dup)\n",
               ModelForms.scope_text(lines)
  assert_equal "  def by(a) = ((where(a: a) if a) || dup)\n", ModelForms.scope_text(["scope :by, ->(a) { where(a: a) if a }"])
  assert_equal "  def one = ((limit(1).first) || dup)\n", ModelForms.scope_text(["scope :one, -> { limit(1).first }"])
  assert_equal "  def by__scope(a, b: 1) = (return if a.nil?; where(a: a, b: b))\n" \
               "  def by(a, b: 1) = by__scope(a, b: b) || dup\n",
               ModelForms.scope_text(["scope :by, lambda { |a, b: 1|", "  next if a.nil?", "", "  where(a: a, b: b)", "}"])
  assert_equal "  def by(a) = (where(a: a.map { |x| next 1 if x; 2 }))\n",
               ModelForms.scope_text(["scope :by, ->(a) { where(a: a.map { |x| next 1 if x; 2 }) }"])
end

test "a scope's body is written as it is, all and self included" do
  [["where(a: 1).or(where(b: 2))", "((where(a: 1).or(where(b: 2))) || dup)"], ["all", "(all)"],
   ["merge(self)", "(merge(self))"], ["where(id: where(a: 1).select(:id))", "(where(id: where(a: 1).select(:id)))"],
   ["x = where(a: 1); x.or(where(b: 2))", "((x = where(a: 1); x.or(where(b: 2))) || dup)"]].each do |body, code|
    assert_equal "  def top = #{code}\n", ModelForms.scope_text(["scope :top, -> { #{body} }"])
  end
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
  # A name the relation has for its records, which no scope may take.
  msg = assert_raises("ModelScan::Error") { ModelForms.scopes(["def self.filter(n) = where(a: n)", "scope :top, ->(n) { filter(n).limit(1) }"]) }
  assert_equal "app/models/post.rb:3: scope :top calls filter, a method of the class, but in a scope that is the " \
               "relation's own filter, which reads its records; write Post.filter, or give the method another name", msg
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
   ["scope :top, -> { limit(_1) }", "name the parameter of this lambda (_1 is not read)"]].each do |line, why|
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
  assert_equal "a=16 b=5", labels.call(["enum :x, a: 0x10, b: 0b101"])
  assert_equal "a=0 b=1", labels.call(["enum x: [:a, :b], _prefix: true, _default: :b"])
  assert_equal "ios=\"iOS\"", labels.call(["NAMES = {", "  ios: \"iOS\", # the phone", "}.freeze", "enum :x, NAMES"])
end

test "a constant whose value gen cannot tell from its first assignment is no enum's" do
  why = "enum :x: gen needs the labels and the options when it writes the methods, and cannot tell what K is; write them " \
        "out, or in a constant of the class"
  [["K = %i[a b]", "K = %i[b a]"], ["if true", "  K = %i[a b]", "end"], ["K = %i[a b]", "K.reverse!"], ["K = %i[a b]", "K << :c"],
   ["K = { a: 1 }", "K[:b] = 2"], ["K = %w[a b]", "K.each(&:upcase!)"],
   ["K = %w[a b]", "K.each { |k| k.upcase! }"], ["K = %w[a b]", "K.first << \"c\""],
   ["K = %i[a b]", "Post::K << :c"], ["K = %i[a b]", "ALL = K", "ALL << :c"], ["K = %i[a b]", "ALL = Post::K; MORE = ALL", "MORE.push(:c)"]].each do |lines|
    msg = assert_raises("ModelScan::Error") { ModelForms.scan(lines + ["enum :x, K"]) }
    assert_equal "app/models/post.rb:#{lines.size + 2}: #{why}", msg
  end
  # Read, or changed when the enum has been declared.
  [["K = %i[a b].freeze", "K.each { |k| attr_accessor k }"], ["K = %i[a b]", "def self.add(k) = K << k"],
   ["class Other", "  K = %i[z]", "end", "K = %i[a b]"], ["K = %i[a b]", "def add(k)", "  K.push(k)", "end"],
   ["K = %i[a b]", "FIRST = K[0]", "ALL = K.map(&:to_s)", "MORE = K.dup.push(:c)"],
   ["K = %i[a b]", "Other::K << :c", "ALL = K", "ALL.each { |k| k }"]].each do |lines|
    assert_equal ["a", "b"], ModelForms.scan(lines + ["enum :x, K"]).enums.last.enum_labels
  end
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
  assert_equal ["attribute:a", "number:a", "value:kinds", "value:low"],
               rule_calls(["validates :a, inclusion: { in: :kinds }, numericality: { greater_than: :low, less_than: 3 }"])
  assert_equal ["attribute:a", "value:top"], rule_calls(["validates_length_of :a, maximum: :top, message: :too_much"])
  assert_equal ["attribute:a", "scopes:", "within:b", "within:c"], rule_calls(["validates :a, uniqueness: { scope: %i[b c] }"])
  assert_equal ["attribute:a", "within:b"],
               rule_calls(["validates :a, uniqueness: { scope: :b }, inclusion: { in: %w[a b] }, email: { with: :x }"])
  assert_equal ["attribute:a", "message:validates_l2__post", "each:validates_each_l3__post"],
               rule_calls(["validates :a, presence: { message: ->(a, b) { \"no\" } }", "validates_each(:a) { |r, a, v| r.x }"])
end

test "except_on: of a validate line" do
  v = ModelForms.scan(["validate :a, on: :create, except_on: %i[x y]"]).custom_validations[0]
  assert_equal "create !x !y", v.on
  src = Cybertrain::Gen::ModelsEmitter.emit_own_rules([v])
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

def attribute_of(line) = ModelForms.scan([line]).attribute_decls[0]

test "an attribute's type and default" do
  read = lambda do |line|
    a = attribute_of(line)
    "#{a.name}|#{a.type}|#{a.default_asked? ? "asked #{a.default} " : ""}#{a.default_text}"
  end
  assert_equal "x|value|", read.call("attribute :x")
  assert_equal "x|value|asked :given []", read.call("attribute :x, default: -> { [] }")
  assert_equal "x|string|\"a\"", read.call("attribute(\"x\", :immutable_string, default: \"a\")")
  assert_equal "x|integer|LIMITS::TOP", read.call("attribute :x, :big_integer, :default => LIMITS::TOP")
  assert_equal "x|value|%w[a b]", read.call("attribute :x, :json, default: %w[a b]")
  assert_equal "x|value|[1.5, :a, nil, { b: true }]", read.call("attribute :x, default: [1.5, :a, nil, { b: true }]")
  assert_equal "x|date|asked :given return top if a?; Date.new(1, 2, 3)",
               read.call("attribute :x, :date, default: -> do\n    next top if a?\n    Date.new(1, 2, 3)\n  end")
end

test "what a normalizes calls" do
  read = lambda do |line|
    n = ModelForms.scan([line]).normalizes[0]
    "#{n.names.join(",")}|#{n.param}|#{n.body}|#{n.apply_to_nil}"
  end
  assert_equal "a,b|v|v.strip|true", read.call("normalizes :a, \"b\", with: ->(v) { v.strip }, apply_to_nil: true")
  assert_equal "a|v|v.strip|false", read.call("normalizes :a, with: lambda { |v| v.strip }")
  assert_equal "a|it|it.strip|false", read.call("normalizes(:a, with: -> { it.strip })")
  assert_equal "a|value|tidy(value)|false", read.call("normalizes :a, with: method(:tidy)")
  assert_equal "a|value|Text::Tidy.new(2).call(value)|false", read.call("normalizes :a, with: Text::Tidy.new(2)")
  info = ModelForms.scan(["KEYS = %i[a b].freeze", "normalizes *KEYS, with: ->(v) { v.strip }", "store_accessor :data, *KEYS",
                          "attr_readonly *KEYS, :c"])
  assert_equal %w[a b], info.normalizes[0].names
  assert_equal %w[a b], info.store_accessors[0].keys
  assert_equal %w[a b c], info.attribute_lines.readonly_names
  assert_equal %w[x_a x_b], ModelForms.scan(["store_accessor :x, :a, :b, prefix: true"]).store_accessors[0].store_methods
end

test "an attribute declaration gen cannot read is refused with what to write" do
  [["attribute :x, :time", "attribute :x: gen has no time of day without a date; use :datetime, or a :string"],
   ["attribute :x, Money.new", "(got Money.new); for a type of your own leave it out and convert in a writer (def x=(value))"],
   ["attribute :x, :integer, array: true", "attribute :x: gen reads the option default: alone, not array:"],
   ["attribute :x, :date, default: Date.today", "write default: -> { Date.today }, which is asked for each record"],
   ["attribute :x, default: ->(a) { a }", "attribute :x: the lambda of default: takes no parameter"],
   ["attribute :x, :string, :y", "attribute :x: gen reads one attribute a line, with its type after it (got :y)"],
   ["normalizes :x, with: tidy", "normalizes: with: takes a lambda, a method (method(:tidy)) or an object"],
   ["normalizes :x, with: ->(a, b) { a }", "normalizes: the lambda takes one parameter, the value"],
   ["normalizes :x, by: 1", "normalizes takes with: and apply_to_nil:, not by:"],
   ["normalizes *fields, with: ->(a) { a }", "gen cannot read the names of normalizes *fields: write them in the line"],
   ["alias_attribute :x", "alias_attribute takes the new name and the attribute's: alias_attribute :subject, :title"],
   ["attr_readonly", "attr_readonly names no attribute"],
   ["store_accessor :x, :y, prefix: tidy", "store_accessor: prefix: is true or a Symbol (got tidy)"],
   ["default_scope Visible", "app/models/post.rb:2: write it as default_scope { ... }"],
   ["default_scope ->(a) { where(a: a) }", "a default_scope takes no arguments"],
   ["default_scope { limit(3) }", "a default_scope with group or limit is not supported; write it as a scope"],
   ["default_scope { where(a: 1) }\n  default_scope { order(:a) }", "a model has one default_scope here"]].each do |line, why|
    assert_includes assert_raises("ModelScan::Error") { ModelForms.scan([line]) }, why
  end
end

test "an attribute declaration is checked against the table" do
  schema = Cybertrain::Schema.define(version: "1") do |s|
    s.create_table "posts" do |t|
      t.string "title"
      t.string "secret"
      t.json "data"
      t.integer "size"
      t.date "day"
      t.string "type"
    end
  end
  write = lambda do |lines, below|
    infos = Array.new(0) { Cybertrain::Gen::ModelInfo.empty("", "", Array.new(0) { "" }) }
    infos << ModelForms.scan(lines)
    note = Cybertrain::Gen::ModelScan.scan_source("app/models/note.rb", "class Note < Post\n#{below.join("\n")}\nend\n")
    infos << note unless below.empty? || note.nil?
    Cybertrain::Gen::ModelsEmitter.outputs(schema, infos)["gen/models/post.rb"].to_s
  end
  none = Array.new(0) { "" }
  plain = write.call(["attribute :title", "attribute :size, :integer"], none)
  assert_equal write.call(none, none), plain
  [["attribute :title, :integer", "title is a string column, which gen reads as no other type (integer)"],
   ["attribute :data, default: -> { [] }", "a json column holds a Hash here, and this default is a list"],
   ["alias_attribute :name, :label", "label is no attribute of Post (Rails refuses it too)"],
   ["alias_attribute :size, :title", "size is taken"],
   ["alias_attribute :save, :title", "save is taken"],
   ["attr_readonly :label", "label is neither a column nor an attribute of Post"],
   ["encrypts :secret\n  alias_attribute :hidden, :secret\n  validates :hidden, uniqueness: true", "is not supported"],
   ["alias_attribute :name, :title\n  normalizes :name, with: ->(v) { v }\n  normalizes :title, with: ->(v) { v }",
    "normalized twice"]].each do |line, why|
    assert_includes assert_raises("ModelScan::Error") { write.call([line], none) }, why
  end
  [["normalizes :day, with: ->(v) { v }", "a single table inheritance subclass cannot normalize a date or datetime column"],
   ["attribute :mood, :string", "app/models/note.rb:2: attribute :mood: mood is taken"],
   ["normalizes :title, with: ->(v) { v }", "title is normalized twice"]].each do |line, why|
    above = ["attribute :mood", "normalizes :title, with: ->(v) { v }"]
    assert_includes assert_raises("ModelScan::Error") { write.call(above, ["  #{line}"]) }, why
  end
end

Cybertrain::Test.run!
