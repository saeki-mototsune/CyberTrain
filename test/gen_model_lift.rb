require "cybertrain/test"
require "fileutils"
require "tmpdir"
require "cybertrain/generator"
require "cybertrain/schema"
require "cybertrain/model/callback_chain"

# The closures of a model's declarations as methods (ModelLift, the rules it
# gives ClosureLift; docs/design.md D267). test/model_declarations.rb runs a
# generated model that has them.

# Methods of the record that the blocks here call.
HELPERS = "  def notify(post) = post\n  def log(text) = text\n"

def lifted(body)
  Cybertrain::Gen::ModelLift.lifted("app/models/post.rb", "class Post\n#{body}#{HELPERS}end\n")
end

# The declaration's lines, then each method as "name(params): body".
def lines_of(body)
  result = lifted(body)
  lines = result.lift_source.lines[1, body.lines.size].to_a.map { |l| l.strip }.reject { |l| l == "" }
  lines + result.lift_methods.map do |m|
    "#{m.lifted_name}(#{m.lifted_params}): #{m.lifted_body.lines.map { |l| l.strip }.join("; ")}"
  end
end

def lift_refusal(body)
  assert_raises("ArgumentError") { lifted(body) }
end

test "a model without closures, and one whose blocks take the record, are left alone" do
  ["  before_save :a\n  validates :b, presence: true\n",
   "  before_save { |post| post.slug = \"x\" }\n",
   "  after_commit { LOG << \"done\" }\n",
   "  before_save do |post|\n    a, b = post.pair\n    raise \"no\" if a == b\n    post.tags.each { |t| t.touch }\n  end\n",
   "  def self.build(post) = post\n  before_save { |post| build(post) }\n",
   "  scope :live, -> { where(a: 1) }\n  after_save { |post| live.count }\n",
   "  def self.log_with(name)\n    before_save { |_post| LOG << name }\n  end\n",
   "  around_save { |post, block| block.call }\n",
   # A method would not see the local.
   "  limit = 5\n  validates_each :a do |record, attr, value|\n    record.errors.add(attr, \"x\") if value > limit\n  end\n"].each do |body|
    refute lifted(body).lift_changed?
  end
end

test "a callback's closure becomes a method, a block only when it needs the record for self" do
  assert_equal ["before_save :before_save_l2__post", "before_save_l2__post(): self.slug = title"],
               lines_of("  before_save { self.slug = title }\n")
  assert_equal ["after_save :after_save_l2__post", "after_save_l2__post(): post = self; notify(post)"],
               lines_of("  after_save { |post| notify(post) }\n")
  assert_equal ["after_create_commit :after_create_commit_l2__post, if: :after_create_commit_if_l2__post",
                "after_create_commit_l2__post(): sync", "after_create_commit_if_l2__post(): live?"],
               lines_of("  after_create_commit -> { sync }, if: -> { live? }\n")
  assert_equal ["after_commit :after_commit_l2__post, on: :create", "after_commit_l2__post(): @seen = true"],
               lines_of("  after_commit on: :create do\n    @seen = true\n  end\n")
  assert_equal ["around_save :around_save_l2__post", "around_save_l2__post(&block): post = self; log(post.a); block.call"],
               lines_of("  around_save do |post, block|\n    log(post.a)\n    block.call\n  end\n")
  assert_equal ["after_save :after_save_l2__post", "after_save_l2__post(): Bus.push(<<~TEXT); saved \#{title}; TEXT"],
               lines_of("  after_save do\n    Bus.push(<<~TEXT)\n      saved \#{title}\n    TEXT\n  end\n")
end

test "a bare name in a block without a parameter is the record's, whatever the class has" do
  assert_equal ["after_save :after_save_l2__post", "def self.expire = 1", "after_save_l2__post(): expire"],
               lines_of("  after_save { expire }\n  def self.expire = 1\n")
  # A name that Kernel has too; one of a block inside, read outside it.
  ["format", "p", "sleep", "test", "where(a: 1)", "%w[a].each { |x| x }; x", "x if (x = 1).nil?"].each do |code|
    assert lifted("  after_save { LOG << 1; #{code} }\n").lift_changed?
  end
  ["%w[a].each { |x| LOG << x }", "x = 1; LOG << x", "throw :abort", "raise \"no\"",
   "%w[a].each { |x| y = x; LOG << y }"].each do |code|
    refute lifted("  after_save { #{code} }\n").lift_changed?
  end
end

test "a block with a parameter calls the class's methods, unless the record has the name" do
  ["def self.build(x) = x", "class << self\n    def build(x) = x\n  end", "scope :build, ->(x) { all }"].each do |code|
    refute lifted("  #{code}\n  before_save { |post| build(post) }\n").lift_changed?
  end
  ["def build(x) = x", "has_many :build", "attr_accessor :a, :build"].each do |code|
    assert_equal "app/models/post.rb:4: build in this block (line 4) is a method of the class and one of the record; " \
                 "write post.build for the record's, or Post.build for the class's",
                 lift_refusal("  def self.build(x) = x\n  #{code}\n  before_save { |post| build(post) }\n")
  end
  assert lifted("  def self.build(x) = x\n  def build = 1\n  before_save { |post| build(post); @a = 1 }\n").lift_changed?
end

test "a file's tokens and the names it gives are read once a run" do
  source = "module Gate\n  enum :state, %i[open shut]\n  include Lock\n  def a = 1\n  def self.b = 2\nend\n"
  given = Cybertrain::Gen::ModelLift.given_by("app/models/concerns/gate.rb", source)
  assert Cybertrain::Gen::ModelLift.given_by("app/models/concerns/gate.rb", source.dup).equal?(given)
  assert_equal [["a"], ["b"], ["Lock"]], [given.given_record, given.given_class, given.given_from]
  assert_includes given.enum_record, "open?"
  tokens = Cybertrain::Gen::LiftTokens.of("gate.rb", source)
  assert Cybertrain::Gen::LiftTokens.of("other.rb", source.dup).equal?(tokens)
end

test "def Post.x gives the class a method" do
  refute lifted("  def Post.build(x) = x\n  before_save { |post| build(post) }\n").lift_changed?
  refute lifted("  def Post.build(x)\n    x\n  end\n  before_save { |post| build(post) }\n").lift_changed?
end

test "a concern's refusal says how the block reaches the class" do
  text = "module Gate\n  extend ActiveSupport::Concern\n  included do\n    after_save { |x| expire(x); LOG << self }\n" \
         "  end\n  class_methods do\n    def expire(x) = x\n  end\nend\n"
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::ModelLift.lifted("app/models/concerns/gate.rb", text) }
  assert_equal "app/models/concerns/gate.rb:4: expire in this block (line 4) is a method of the class, and self there is " \
               "the record's; write x.class.expire", msg
end

# The blocks below run as the application loads them: the model's table is
# posts, and `expire` is the class's.
EXPIRE = "  def self.expire(x) = x\n"

test "a block with a parameter may call Kernel's methods beside the class's" do
  ["puts \"saving\"; expire(post)", "LOG << format(\"%s!\", post.title); expire(post)", "expire(post); p post", "warn \"x\"",
   "sleep 0; order(:id)", "LOG << <<~T\n      \#{post.title} \#{expire(post)} \#{puts 1}\n    T\n"].each do |code|
    refute lifted("#{EXPIRE}  after_save { |post| #{code} }\n").lift_changed?
  end
  # The record's own, when it has the name.
  ["def format(x) = x", "attr_reader :format"].each do |code|
    assert lifted("  #{code}\n  after_save { |post| format(post) }\n").lift_changed?
  end
end

test "a block that needs the record and calls a method only the class has is refused" do
  head = "app/models/post.rb:3: expire in this block (line 3) is a method of the class, and "
  assert_equal "#{head}notify there is the record's; write post.notify, or write Post.expire",
               lift_refusal("#{EXPIRE}  after_save { |post| notify(post); expire(post) }\n")
  assert_equal "#{head}@seen there is the record's; write Post.expire",
               lift_refusal("#{EXPIRE}  after_save { |post| expire(post); @seen = true }\n")
  assert_equal "#{head}self there is the record's; write Post.expire",
               lift_refusal("#{EXPIRE}  after_save { |post| expire(self) }\n")
  assert_includes lift_refusal("#{EXPIRE}  def live? = true\n  after_save do |post|\n    expire(<<~T)\n" \
                               "      \#{live?}\n    T\n  end\n"),
                  "app/models/post.rb:5: expire in this block (line 4) is a method of the class, and live? there is"
  text = "  after_save do |post|\n    LOG << <<~T\n      \#{live?}\n    T\n  end\n"
  assert lifted("  def live? = true\n#{text}").lift_changed?
  assert_includes lift_refusal(text), "app/models/post.rb:4: gen finds live? in this block (line 2) neither on the record nor"
end

test "what class << self and a delegate with a prefix name" do
  refute lifted("  class << self\n    attr_reader :bus\n  end\n  after_save { |post| bus.push(post) }\n").lift_changed?
  delegate = "  delegate :expire,\n           to: :owner, prefix: "
  refute lifted("#{EXPIRE}#{delegate}true\n  after_save { |post| expire(post) }\n").lift_changed?
  assert_includes lift_refusal("  def self.owner_expire(x) = x\n#{delegate}true\n  after_save { |post| owner_expire(post) }\n"),
                  "app/models/post.rb:5: owner_expire in this block"
end

# app/models with `files`, and post.rb of the one lifted.
def lifted_among(files, body)
  Dir.mktmpdir do |root|
    FileUtils.mkdir_p("#{root}/app/models/concerns/post")
    files.each { |name, source| File.write("#{root}/app/models/#{name}", source) }
    return Cybertrain::Gen::ModelLift.lifted("#{root}/app/models/post.rb", body)
  end
end

test "the names of concerns and of the classes above count too" do
  post = "class Post < Base\n  include Expiry\n  after_save { |post| expire(post) }\nend\n"
  concern = "module Expiry\n  extend ActiveSupport::Concern\n  class_methods do\n    def expire(x) = x\n  end\nend\n"
  [{ "concerns/expiry.rb" => concern }, { "concerns/post/expiry.rb" => concern.sub("Expiry", "Post::Expiry") },
   { "base.rb" => "class Base\n  def self.expire(x) = x\nend\n" },
   { "base.rb" => "class Base\n  include Expiry\nend\n", "concerns/expiry.rb" => concern },
   { "base.rb" => "class Base\n  extend Tools\nend\n", "concerns/tools.rb" => "module Tools\n  def expire(x) = x\nend\n" }]
    .each { |files| refute lifted_among(files, post).lift_changed? }
  assert lifted_among({ "base.rb" => "class Base\n  def expire(x) = x\nend\n" }, post).lift_changed?
  message = assert_raises("ArgumentError") do
    lifted_among({ "concerns/expiry.rb" => concern, "base.rb" => "class Base\n  def expire(x) = x\nend\n" }, post)
  end
  assert_includes message, "app/models/post.rb:3: expire in this block (line 3) is a method of the class and one of the record"
end

test "a column's name counts as the record's" do
  Cybertrain::Schema.define do |s|
    s.create_table("posts") { |t| t.string "build" }
    s.create_table("notes") { |t| t.string "make" }
  end
  body = "  def self.build(x) = x\n  def self.make(x) = x\n"
  assert_includes lift_refusal("#{body}  before_save { |post| build(post) }\n"), "app/models/post.rb:4: build in this block"
  refute lifted("#{body}  before_save { |post| make(post) }\n").lift_changed?
  Cybertrain::Schema.reset!
end

test "a name an alias or a macro gives the record counts, wherever it stands" do
  ["alias name label", "alias :name :label", "private attr_reader :name", "private(attr_reader :name)",
   "attr_reader :a; attr_accessor :b, :name", "attr_accessor :a,\n                :name", "attr_reader *%i[a name]",
   "delegate *%i[name], to: :owner", "delegate(*[:a, :name], to: :owner)", "alias_method :name, :label"].each do |code|
    assert_includes lift_refusal("  #{code}\n  after_save { |post| LOG << name }\n"),
                    "name in this block (line #{code.lines.size + 2}) is a method of the class and one of the record; write post.name"
  end
  ["attr_writer :name", "class << self\n    alias name label\n  end", "alias label name", "delegate *%i[name], to: :a, prefix: true"]
    .each { |code| refute lifted("  #{code}\n  after_save { |post| LOG << name }\n").lift_changed? }
end

test "so do the associations gen makes of the schema's foreign keys" do
  Cybertrain::Schema.define do |s|
    s.create_table("orders") { |t| t.string "title" }
    s.create_table "posts" do |t|
      t.string "title"
      t.references "order"
    end
    s.create_table("limit") { |t| t.references "post" }
  end
  ["order", "limit"].each do |name|
    assert_includes lift_refusal("  after_save { |post| LOG << #{name}.to_s }\n"),
                    "app/models/post.rb:2: #{name} in this block (line 2) is a method of the class and one of the record"
  end
  # Under a name of its own the key makes no `order`.
  own = "  belongs_to :purchase, class_name: \"Order\", foreign_key: :order_id\n"
  refute lifted("#{own}  after_save { |post| LOG << order(:id).to_s }\n").lift_changed?
  Cybertrain::Schema.reset!
end

test "a callback's block may make locals in every way Ruby has" do
  ["  after_commit do |post|\n    LOG << post.title\n    raise \"x\"\n  rescue StandardError => e\n    LOG << e.message\n  end\n",
   "  after_save { |post| begin; post.log(1); rescue => e; p e; end }\n",
   "  after_save do |post|\n    case post.opts\n    in { a: } then p a\n    in { b: Integer => n, tags: [first, *rest] } if n > 1\n" \
   "      p n, first, rest\n    in ^post | nil then p 1\n    in /ab/i then p 2\n    end\n  end\n",
   "  after_save { |post| post.opts => { a:, **more }; p a, more }\n",
   "  after_save { |post| post.pair(1)[0] => x; p x if post.opts in { a: y } and y }\n",
   "  after_save { |post| for i, j in post.list do p i, j end }\n",
   "  after_save { |post| (a, *b), post.x, c = post.list; p a, b, c }\n",
   "  after_save { |post| /(?<year>\\d+)/i =~ post.title; p year, post.a/post.b }\n",
   "  after_save { |post| if %r{(?<year>\\d+)/(?<mon>\\d+)}x =~ post.title then p year, mon end }\n",
   "  after_save { |post| p defined?(foo), defined?(foo.bar), __method__, __FILE__, %q(a b), post.map { _1 + _2 } }\n",
   "  after_save { |post; found| p found; found = post.log(1) }\n",
   "  after_save { |post| f = ->(x; y) { y = x }; post.each { |a; b| b = a }; f.call(1) }\n"].each do |body|
    refute lifted(body).lift_changed?
  end
  # The block's own locals are no parameters of the method's.
  assert_equal ["after_save :after_save_l2__post", "after_save_l2__post(): post = self; found = post.log(1); notify(found)"],
               lines_of("  after_save { |post; found| found = post.log(1); notify(found) }\n")
end

test "validates! takes a lambda in if: too" do
  assert_equal ["validates! :title, presence: true, if: :validates_if_l2__post", "validates_if_l2__post(): draft"],
               lines_of("  validates! :title, presence: true, if: -> { draft }\n")
end

test "a value beside => is no local" do
  ["post.log a: marks", "post.update \"a\" => marks", "post.update(\"a\" => marks)", "p({ 1 => marks })", "p(post.a/marks)"].each do |call|
    assert_includes lift_refusal("  after_save { |post| #{call} }\n"), "gen finds marks in this block (line 2)"
  end
end

test "the parameters of a block in a heredoc's text are its own" do
  head = "  def self.say(x) = LOG << x\n  after_save do |post|\n    say(<<~T)\n      "
  ["\#{[1, 2].map { |t| t + 1 }.join(\",\")} \#{post.title}", "\#{[[1, 2]].map do |a, b| a + b end}"].each do |text|
    refute lifted("#{head}#{text}\n    T\n  end\n").lift_changed?
  end
  assert_includes lift_refusal("#{head}\#{[1].map { |t| t }} \#{t}\n    T\n  end\n"), "app/models/post.rb:5: gen finds t in this block"
end

test "a local a heredoc's text sets, and defined? in one, are no names of the record" do
  head = "  def self.say(x) = LOG << x\n  after_save do |post|\n    say(<<~T)\n      "
  ["\#{n = post.title} \#{n}", "\#{defined?(zork)}"].each do |text|
    refute lifted("#{head}#{text}\n    T\n  end\n").lift_changed?
  end
  assert_includes lift_refusal("#{head}\#{zork}\n    T\n  end\n"), "app/models/post.rb:5: gen finds zork in this block"
end

test "a closure that needs the record anywhere but at the start of a line is refused" do
  own = "gen reads before_save only at the start of a line of its own in the class body"
  ["before_save :a; before_save { x }", "%w[a b].each { |n| before_save { self.a = n } }", "LOG << 1; before_save -> { x }",
   "before_save { LOG << 1 }; before_save { x }", "%w[a b].each { |n| self.before_save { x } }"].each do |line|
    assert_equal "app/models/post.rb:2: #{own}", lift_refusal("  #{line}\n")
  end
  assert_equal "app/models/post.rb:1: #{own}", assert_raises("ArgumentError") {
    Cybertrain::Gen::ModelLift.lifted("app/models/post.rb", "class Post; before_save { x }; end\n")
  }
  refute lifted("  before_save { |a| a.b }; before_save { |a| a.c }\n").lift_changed?
  assert_includes lift_refusal("  after_save { LOG << <<~T }\n    here \#{title}\n  T\n"),
                  "app/models/post.rb:2: the text of the heredoc is below the end of this block of after_save"
  refute lifted("  after_save { LOG << <<~T }\n    here\n  T\n").lift_changed?
end

test "the block of a line that names methods too runs before them" do
  assert_equal ["before_save(:before_save_l2__post, :a, if: :b?)", "before_save_l2__post(): self.c = 1"],
               lines_of("  before_save(:a, if: :b?) { self.c = 1 }\n")
end

test "two closures on one line, and the same one twice, keep names of their own" do
  names = lines_of("  before_save -> { a }, -> { a }\n  before_save -> { a }\n")
  assert_equal ["before_save :before_save_l2__post, :before_save_l2_2__post", "before_save :before_save_l3__post"], names[0, 2]
  names[2, 3].to_a.each do |line|
    assert line.split("(")[0].to_s.match?(Cybertrain::ModelCallback::CLOSURE_NAME)
  end
end

test "if: and unless: take closures, in an Array with names and in a rule's Hash" do
  assert_equal ["validates :a, presence: true, if: [:b?, :validates_if_l2__post]", "validates_if_l2__post(): p = self; p.c?"],
               lines_of("  validates :a, presence: true, if: [:b?, ->(p) { p.c? }]\n")
  assert_equal ["validates :a, length: { maximum: 3, unless: :validates_unless_l2__post }, on: :create",
                "validates_unless_l2__post(): long?"],
               lines_of("  validates :a, length: { maximum: 3, unless: -> { long? } }, on: :create\n")
  assert_equal ["skip_callback :save, :before, :a, if: :skip_callback_if_l2__post", "skip_callback_if_l2__post(): b?"],
               lines_of("  skip_callback :save, :before, :a, if: -> { b? }\n")
  assert_equal ["validates_with Good, limit: ->(x) { x }, if: :validates_with_if_l2__post", "validates_with_if_l2__post(): b?"],
               lines_of("  validates_with Good, limit: ->(x) { x }, if: -> { b? }\n")
end

test "validate takes a block or a lambda" do
  assert_equal ["validate :validate_l2__post, on: :create", "validate_l2__post(): errors.add(:base, \"x\")"],
               lines_of("  validate on: :create do\n    errors.add(:base, \"x\")\n  end\n")
  assert_equal ["validate :validate_l2__post", "validate_l2__post(): p = self; p.check"], lines_of("  validate ->(p) { p.check }\n")
end

test "a callback object's method gets the record" do
  assert_equal ["before_save :before_save_l2__post", "before_save_l2__post(): Audit.new(:a, 1).before_save(self)"],
               lines_of("  before_save Audit.new(:a, 1)\n")
  assert_equal ["after_create_commit :after_create_commit_l2__post, :b, unless: :c?",
                "after_create_commit_l2__post(): Checks::Audit.after_commit(self)"],
               lines_of("  after_create_commit Checks::Audit, :b, unless: :c?\n")
  assert_equal ["around_update :around_update_l2__post", "around_update_l2__post(&around): Audit.around_update(self, &around)"],
               lines_of("  around_update Audit\n")
end

test "with_options is taken apart around validations, associations and callbacks" do
  assert_equal ["validates :a, presence: true, if: :with_options_if_l2__post",
                "validates :b, length: { maximum: 3 }, if: :c?, presence: true", "with_options_if_l2__post(): live?"],
               lines_of("  with_options presence: true, if: -> { live? } do\n    validates :a\n" \
                        "    validates :b, length: { maximum: 3 }, if: :c?\n  end\n")
  assert_equal ["has_many :a, dependent: :destroy", "has_many :b, class_name: \"C\", dependent: :destroy"],
               lines_of("  with_options dependent: :destroy do |post|\n    post.has_many :a\n" \
                        "    post.has_many :b, class_name: \"C\"\n  end\n")
  assert_equal ["before_save :a, if: :c?", "after_save :b, if: :c?"],
               lines_of("  with_options if: :c? do\n    before_save :a\n    after_save :b\n  end\n")
  assert_equal ["before_save(if: :c?) { |p| p.a = 1 }", "after_commit(on: :create, if: :c?) { LOG << 1 }",
                "after_save if: :c? do |p|", "p.b", "end"],
               lines_of("  with_options if: :c? do\n    before_save { |p| p.a = 1 }\n" \
                        "    after_commit(on: :create) { LOG << 1 }\n    after_save do |p|\n      p.b\n    end\n  end\n")
end

test "what cannot be a method is refused with its line" do
  assert_includes lift_refusal("  before_save { |a, b| a.x(b, c) }\n"),
                  "app/models/post.rb:2: a block of before_save takes one parameter here (got a, b)"
  assert_includes lift_refusal("  %w[a b].each do |n|\n    before_save -> { save_as(n) }\n  end\n"),
                  "app/models/post.rb:3: this block of before_save reads n, a local of the code around it"
  # A lambda's parameter is no local of the class body.
  assert_equal ["scope :a, ->(b = nil) { where(b: b) }", "validate :validate_l3__post", "validate_l3__post(): check(b)"],
               lines_of("  scope :a, ->(b = nil) { where(b: b) }\n  validate { check(b) }\n")
  assert_includes lift_refusal("  def before_save_l3__post = 1\n"), "app/models/post.rb:2: names like before_save_l3__post are gen's"
  message = assert_raises("ModelScan::Error") do
    Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", "class Post\n  validates :a, uniqueness: { conditions: -> { live } }\nend\n")
  end
  assert_includes message, "app/models/post.rb:2: validates: gen does not read a lambda in conditions:; check the value in a method"
end

test "a lambda that answers a rule's option becomes a method, whose self is the class" do
  assert_equal ["validates :a, inclusion: { in: :validates_l2__post }", "validates_l2__post(): post = self; post.log(1)"],
               lines_of("  validates :a, inclusion: { in: ->(post) { post.log(1) } }\n")
  assert_equal ["LIST = [1]", "def self.list(x) = [x]", "validates :a, exclusion: { within: :validates_l4__post }",
                "validates_l4__post(): Post.list(LIST) + Post.new.to_a + Post.all.to_a"],
               lines_of("  LIST = [1]\n  def self.list(x) = [x]\n" \
                        "  validates :a, exclusion: { within: -> { list(LIST) + new.to_a + self.all.to_a } }\n")
  assert_equal ["validates_length_of :a, maximum: :validates_length_of_l2__post, message: :validates_length_of_l2_2__post",
                "validates_length_of_l2__post(): 3", "validates_length_of_l2_2__post(data): \"no \#{data[:value]}\""],
               lines_of("  validates_length_of :a, maximum: -> { 3 }, message: ->(_, data) { \"no \#{data[:value]}\" }\n")
  assert_equal ["validates :a, presence: true, message: :validates_l2__post", "validates_l2__post(_data): \"no\""],
               lines_of("  validates :a, presence: true, message: proc { \"no\" }\n")
  assert_equal ["validates_each :a, with: :validates_each_l2__post", "validates_each_l2__post(attr, value): record = self; " \
                                                                     "return if value.nil?; record.log(attr)"],
               lines_of("  validates_each :a do |record, attr, value|\n    next if value.nil?\n    record.log(attr)\n  end\n")
end

test "such a lambda may not call the record's methods without its name" do
  assert_equal "app/models/post.rb:2: log in this block of validates is the record's, and `self` there is the class; write " \
               "->(record) { record.log }, whose parameter is the record",
               lift_refusal("  validates :a, inclusion: { in: -> { log(1) } }\n")
  assert_includes lift_refusal("  validates :a, inclusion: { in: ->(post) { log(post) } }\n"), "the class; write post.log"
  assert_includes lift_refusal("  validates :a, inclusion: { in: ->(post) { post.log(marks) } }\n"),
                  "gen finds marks in this block (line 2) neither on the record nor on the class; write post.marks for the " \
                  "record's, or Post.marks for the class's"
  assert_includes lift_refusal("  validates :a, length: { maximum: 3, message: -> { \"no\" } }\n"),
                  "Rails calls the lambda of a message with the record and a Hash"
end

test "a name in a callback's block that is neither the record's nor the class's is refused" do
  assert_equal "app/models/post.rb:3: gen finds marks in this block (line 2) neither on the record nor on the class; write " \
               "post.marks for the record's, or Post.marks for the class's",
               lift_refusal("  after_save do |post|\n    post.log(marks)\n  end\n")
  # Every record's own, those made of a name, and Kernel's.
  ["update!(a: 1)", "log?", "log_changed?", "saved_change_to_log?", "build_log", "is_a?(Post)"].each do |call|
    assert_equal ["after_save :after_save_l2__post", "after_save_l2__post(): post = self; post.log(\#{call})".sub("\#{call}", call)],
                 lines_of("  after_save { |post| post.log(#{call}) }\n")
  end
  refute lifted("  after_save { |post| puts(post.log(1)) }\n").lift_changed?
end

test "the scopes of an enum are the class's names, its predicates the record's" do
  body = "  enum :state, { draft: 0, live: 1 }, prefix: true\n"
  refute lifted("#{body}  after_save { |post| post.log(state_live.count + states.size) }\n").lift_changed?
  assert_equal "after_save_l3__post(): post = self; post.log(state_live?)",
               lines_of("#{body}  after_save { |post| post.log(state_live?) }\n").last
end

test "the copy keeps the lines of the file, and the scan knows the methods" do
  body = "  has_many :a\n  before_save -> { x }\n\n  def x = 1\n"
  result = lifted(body)
  assert_equal "  def x = 1\n", result.lift_text.lines[4]
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", "class Post\n#{body}end\n")
  raise "no model" if info.nil?

  assert info.lift.lift_changed?
  assert_includes info.defined_methods, "before_save_l3__post"
  assert_equal ["before_save_l3__post"], info.callback_source.source_decls.map { |d| d.decl_names[0].to_s }
  assert_equal [2], info.associations.map(&:line)
end

Cybertrain::Test.run!
