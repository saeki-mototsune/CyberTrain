require "cybertrain/test"
require "cybertrain/generator"

# A model's declarations over several lines and in Rails' other spellings
# (DeclarationLines): each reads as its one-line form, on the line it starts
# on.

def settled(source)
  Cybertrain::Gen::DeclarationLines.of("app/models/post.rb", source, Cybertrain::Gen::ModelScan::MACROS)
end

# The declaration `text` (its lines) as gen reads it in a class body, checked
# to keep the lines after it in place.
def settled_line(text)
  source = "class Post\n#{text}\n  def after = 1\nend\n"
  lines = settled(source).lines
  assert_equal source.lines.size, lines.size
  assert_equal "  def after = 1\n", lines[lines.size - 2]
  (2...lines.size - 2).each { |i| assert_equal "\n", lines[i] }
  lines[1].to_s.chomp
end

def scan(body)
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", "class Post < ApplicationRecord\n#{body}end\n")
  raise "no model" if info.nil?

  info
end

def refusal(body)
  assert_raises("ModelScan::Error") do
    Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", "class Post\n#{body}end\n")
  end
end

test "a file with nothing to settle is answered as it is" do
  source = "class Post\n  has_many :comments, dependent: :destroy\n  scope :a, -> { where(x: 1) } # one\n" \
           "  validates :title, presence: true\n\n  def x\n    scope = [\n      1]\n    scope\n  end\nend\n"
  assert_equal source, settled(source)
end

test "arguments over several lines, with comments between and a comma after the last" do
  assert_equal "  has_many :comments, dependent: :destroy, class_name: \"Note\"",
               settled_line("  has_many :comments, # the notes\n           # newest first\n\n" \
                            "           dependent: :destroy,\n           class_name: \"Note\"")
  assert_equal "  belongs_to :author, optional: true", settled_line("  belongs_to(\n    :author,\n    optional: true,\n  )")
  assert_equal "  validates :title, length: { maximum: 5, minimum: 1 }",
               settled_line("  validates :title,\n            length: {\n              maximum: 5,\n" \
                            "              minimum: 1,\n            }")
  assert_equal "  enum :status, { draft: 0, live: 1 }, prefix: true",
               settled_line("  enum :status, {\n    draft: 0,\n    live: 1,\n  }, prefix: true")
  assert_equal "  enum :status, %i[draft live], default: :draft",
               settled_line("  enum :status, %i[\n    draft\n    live\n  ], default: :draft")
  assert_equal "  validates :a, :b, presence: true", settled_line("  validates :a, \\\n    :b, presence: true")
end

test "a call's parentheses go, when nothing follows it" do
  assert_equal "  has_many :comments", settled_line("  has_many(:comments)")
  assert_equal "  has_secure_password validations: false", settled_line("  has_secure_password(validations: false)")
  assert_equal "  validates :a, length: { in: (1..3) }", settled_line("  validates(:a, length: { in: (1..3) })")
  assert_equal "  validates_each(:a) { |r, a, v| r.x }", settled_line("  validates_each(:a) { |r, a, v| r.x }")
end

test "lists of names and options with arrows" do
  assert_equal "  validates :a, :b, presence: true", settled_line("  validates *%i[a b], presence: true")
  assert_equal "  validates \"a\", \"b\", presence: true", settled_line("  validates(*%w[a b], presence: true)")
  assert_equal "  validates :a, :b, presence: true", settled_line("  validates *[:a, :b], :presence => true")
  assert_equal "  validates :a, presence: true, on: [:create, :update]",
               settled_line("  validates :a, presence: true, on: %i[create update]")
  assert_equal "  validates :a, format: { with: /x=>y/ }, if: :b?",
               settled_line("  validates :a, :format => { :with => /x=>y/ }, :if => :b?")
  assert_equal "  has_many :a, class_name: \"B\"", settled_line("  has_many :a, :class_name => \"B\"")
end

test "a scope's body over several lines" do
  assert_equal "  scope :recent, -> { where(a: 1).order(b: :desc).limit(3) }",
               settled_line("  scope :recent, -> {\n    where(a: 1)\n      # by date\n      .order(b: :desc)\n" \
                            "      .limit(3)\n  }")
  assert_equal "  scope :recent, ->(n = 1) { where(a: n) }", settled_line("  scope :recent, ->(n = 1) do\n    where(a: n)\n  end")
  assert_equal "  scope :a, ->(x) { y = x * 2; if y; where(b: y); else; all; end }",
               settled_line("  scope :a, ->(x) {\n    y = x * 2\n\n    if y\n      where(b: y)\n    else\n      all\n" \
                            "    end\n  }")
  assert_equal "  scope :a, -> { where(b: [1, 2]).each { |x| x.c; x.d } }",
               settled_line("  scope :a, -> {\n    where(\n      b: [\n        1,\n        2,\n      ],\n    ).each { |x|\n" \
                            "      x.c\n      x.d\n    }\n  }")
  assert_equal "  scope :a, -> { b && c }", settled_line("  scope :a,\n        -> { b &&\n             c }")
end

test "Strings over several lines and heredocs" do
  assert_equal "  scope :a, -> { where(\"b = 1\\n    AND c = 2\") }",
               settled_line("  scope :a, -> { where(\"b = 1\n    AND c = 2\") }")
  assert_equal "  scope :a, ->(x) { where(\"b = ?\\n  AND \\\"c\\\" = \#{d}\\n\", x).limit(1) }",
               settled_line("  scope :a, ->(x) {\n    where(<<~SQL, x).limit(1)\n      b = ?\n        AND \"c\" = \#{d}\n" \
                            "    SQL\n  }")
  assert_equal "  scope :a, -> { where(\"b\\n\") }", settled_line("  scope :a, -> { where(<<~SQL) }\n    b\n  SQL")
  assert_equal "  validates :a, format: { with: /\\Ab c\\z/x }",
               settled_line("  validates :a, format: { with: /\\Ab # first\n    c\\z/x }")
  assert_equal "app/models/post.rb:2: gen does not read a String in single quotes over several lines in a " \
               "declaration; use double quotes or a heredoc",
               refusal("  scope :a, -> { where('b\n    c') }\n")
end

test "a heredoc's tag in quotes, with a - or alone, and a call after it" do
  assert_equal "  scope :a, -> { where(\"b = 'c' \\\#{d} \\\\n\\n\".strip) }",
               settled_line("  scope :a, -> { where(<<~'SQL'.strip) }\n    b = 'c' \#{d} \\n\n  SQL")
  assert_equal "  scope :a, -> { where(\"b = \\\"c\\\" \#{d} \\n\\n\", 1) }",
               settled_line("  scope :a, -> { where(<<~\"SQL\", 1) }\n    b = \"c\" \#{d} \\n\n  SQL")
  assert_equal "  scope :a, -> { where(\"    b\\n\") }", settled_line("  scope :a, -> { where(<<-'SQL') }\n    b\n  SQL")
  assert_equal "  scope :a, -> { where(\"  b\\n  SQL\\n\") }", settled_line("  scope :a, -> { where(<<SQL) }\n  b\n  SQL\nSQL")
  assert_equal "  scope :a, -> { where(\"b\\n\", \"c\\n\") }",
               settled_line("  scope :a, -> { where(<<~'X', <<~Y) }\n    b\n  X\n    c\n  Y")
end

test "a backslash joins the lines of a heredoc and of a String" do
  assert_equal "  scope :a, -> { where(\"b \\\\\\nc d\\n\") }",
               settled_line("  scope :a, -> { where(<<~SQL) }\n    b \\\\\n    c \\\n    d\n  SQL")
  assert_equal "  scope :a, -> { where(\"b \\\\\\n    c   d\") }", settled_line("  scope :a, -> { where(\"b \\\\\n    c \\\n  d\") }")
end

test "what a \#{ } holds stays code; one over several lines is refused" do
  assert_equal "  scope :a, -> { where(\"b \#{\"c\" + \"}\"} \\\"d\\\"\\n\") }",
               settled_line("  scope :a, -> { where(<<~SQL) }\n    b \#{\"c\" + \"}\"} \"d\"\n  SQL")
  assert_equal "app/models/post.rb:2: gen does not read a \#{ } over several lines in a heredoc of a declaration; write " \
               "the value in a method", refusal("  scope :a, -> { where(<<~SQL) }\n    b \#{[1,\n    2].sum}\n  SQL\n")
  assert_equal "app/models/post.rb:2: gen cannot put the literal that goes on below this line on one line; end a \#{ } " \
               "on the line it starts on, or write the value in a method",
               refusal("  scope :a, -> { where(\"b \#{[1,\n    2].sum}\") }\n")
  ["\#{\n    1\n  }", "b \#{  \n    1}"].each do |text|
    assert_includes refusal("  scope :a, -> { where(\"#{text}\") }\n"), "post.rb:2: gen cannot put the literal"
  end
end

test "a condition below its if or unless" do
  assert_equal "  scope :a, -> { where(b: 1) unless c?; d }",
               settled_line("  scope :a, -> {\n    where(b: 1) unless\n      c?\n    d\n  }")
end

test "a block after the arguments stays on its lines" do
  source = "class Post\n  validates_each :a,\n                 :b do |record, attr, value|\n    record.x(value)\n  end\nend\n"
  assert_equal "class Post\n  validates_each :a, :b do |record, attr, value|\n\n    record.x(value)\n  end\nend\n",
               settled(source)
end

test "the scan reads every macro over several lines, each at its first line" do
  info = scan("  belongs_to(\n    :blog,\n    counter_cache: true\n  )\n" \
              "  has_many :comments,\n           dependent: :destroy\n" \
              "  scope :recent, -> {\n    where(a: 1)\n      .limit(3)\n  }\n" \
              "  enum :status, {\n    draft: 0,\n    live: 1\n  }\n" \
              "  attribute :note,\n            :string,\n            default: \"x\"\n" \
              "  normalizes :title, with: ->(value) {\n    value.strip\n  }\n" \
              "  store_accessor :settings,\n                 :theme,\n                 :lang\n" \
              "  has_secure_password(\n    validations: false\n  )\n" \
              "  validate :one,\n           :two,\n           on: %i[create update]\n" \
              "  validates(\n    :title,\n    uniqueness: true,\n    if: :draft?,\n  )\n")
  assert_equal [2, 6], info.associations.map(&:line)
  assert_equal true, info.associations[0].counter_cache
  assert_equal :destroy, info.associations[1].dependent
  assert_equal ["where(a: 1).limit(3)", 8], [info.scopes[0].body, info.scopes[0].line]
  assert_equal [%w[draft live], 12], [info.enums[0].enum_labels, info.enums[0].enum_line]
  assert_equal ["note", "\"x\""], [info.attribute_decls[0].name, info.attribute_decls[0].default]
  assert_equal ["value", "value.strip"], [info.normalizes[0].param, info.normalizes[0].body]
  assert_equal %w[theme lang], info.store_accessors[0].keys
  assert_equal 1, info.secure_passwords.size
  assert_equal ["one", "two"], info.custom_validations.map(&:name)
  assert_equal "create update", info.custom_validations[0].on
  assert_equal ["title"], info.unique_columns
  assert_equal ["draft?"], info.condition_methods
end

Cybertrain::Test.run!
