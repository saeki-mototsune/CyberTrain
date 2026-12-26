require "cybertrain/test"
require "cybertrain/generator"

# Closures of a class body's declarations as methods (ClosureLift), with the
# rules the controller scans use (CallbackScan.lift_rules) and with a
# model's.

LIFT_FILE = "app/controllers/posts_controller.rb"

def lift(source, file = LIFT_FILE)
  Cybertrain::Gen::ClosureLift.lift(file, source, Cybertrain::Gen::CallbackScan.lift_rules)
end

def lift_body(body)
  lift("class PostsController < ApplicationController\n#{body}end\n")
end

# The refusal of a class body, without the file's path.
def lift_refusal(body)
  msg = assert_raises("ArgumentError") { lift_body(body) }
  msg.delete_prefix("#{LIFT_FILE}:")
end

# Line n (1-based) of the rewritten source, stripped.
def lifted_line(result, n) = result.lift_source.lines[n - 1].to_s.strip

def assert_same_lines(source, result)
  assert_equal source.lines.size, result.lift_source.lines.size
end

test "a source without a closure is loaded as it is" do
  source = "class PostsController < ApplicationController\n  before_action :a, only: [:show]\n\n  def show\n    list.each { |x| x }\n  end\nend\n"
  result = lift(source)
  refute result.lift_changed?
  assert_equal source, result.lift_source
  assert_equal source, result.lift_text
  assert_equal 0, result.lift_methods.size
end

test "each spelling of a closure becomes a method, its name in the closure's place" do
  { "-> { load }" => "load", "->() { load }" => "load", "lambda { load }" => "load", "proc { load }" => "load",
    "Proc.new { load }" => "load", "->(c) { c.load }" => "c = self\nc.load", "->c { c.load }" => "c = self\nc.load",
    "lambda { |c| c.load }" => "c = self\nc.load" }.each do |closure, body|
    result = lift_body("  before_action #{closure}, only: :show\n")
    assert_equal "before_action :before_action_l2__posts_controller, only: :show", lifted_line(result, 2)
    made = result.lift_methods[0]
    assert_equal body, made.lifted_body.lines.map { |l| l.strip }.join("\n")
    assert_equal "", made.lifted_params
    assert_equal "PostsController", made.lifted_owner
    assert_equal 2, made.lifted_line
  end
end

test "a trailing block takes the place of a name, before the options" do
  assert_equal "before_action :before_action_l2__posts_controller", lifted_line(lift_body("  before_action { load }\n"), 2)
  assert_equal "before_action(:before_action_l2__posts_controller, only: [:show])",
               lifted_line(lift_body("  before_action(only: [:show]) { |c| c.load }\n"), 2)
  result = lift_body("  after_action only: :show do |c| # first\n    c.load # \"}\" end\n  end\n")
  assert_equal "after_action :after_action_l2__posts_controller, only: :show", lifted_line(result, 2)
  assert_equal "\n\n", result.lift_source.lines[2, 2].join
  assert_includes result.lift_text, "  def after_action_l2__posts_controller\n    c = self\n    # first\n    c.load # \"}\" end\n  end\n"
end

test "a closure over several lines leaves the lines after it where they were" do
  source = <<~'RUBY'
    class PostsController < ApplicationController
      before_action -> do
        a = { b: "}" }
        # end
        text = <<~T
          end }
        T
        list.each do |x|
          next if x.nil?

          store(x)
        end
      end, only: :show
      before_action :z

      def show = 1
    end
  RUBY
  result = lift(source)
  assert_same_lines source, result
  assert_equal "before_action :before_action_l2__posts_controller, only: :show", lifted_line(result, 2)
  assert_equal "before_action :z", lifted_line(result, 14)
  assert_equal "def show = 1", lifted_line(result, 16)
  assert_equal source.lines[2, 10].join, result.lift_methods[0].lifted_body
  assert_equal 3, result.lift_methods[0].lifted_body_line
  # The methods come right before the class's end, and know their lines.
  at = result.lift_text.lines.index("    text = <<~T\n").to_i + 1
  assert_equal 5, result.line_origins[at - 1]
  assert_includes result.lift_text, "\n  private\n\n  # #{LIFT_FILE}:2 (before_action)\n  def before_action_l2__posts_controller\n"
end

test "if: and unless: take closures, alone and in an Array, with the object as their parameter" do
  result = lift_body("  before_action :a, if: -> { ok? }, unless: [:b, ->(c) { c.no? }]\n  skip_after_action :d, if: proc { x }\n")
  assert_equal "before_action :a, if: :before_action_if_l2__posts_controller, " \
               "unless: [:b, :before_action_unless_l2__posts_controller]", lifted_line(result, 2)
  assert_equal "skip_after_action :d, if: :skip_after_action_if_l3__posts_controller", lifted_line(result, 3)
  assert_equal 3, result.lift_methods.size
end

test "an around callback's second parameter is the method's block" do
  result = lift_body("  around_action do |c, action|\n    c.wrap { action.call }\n  end\n  around_action { |_, chain| chain.call }\n")
  assert_equal "&action", result.lift_methods[0].lifted_params
  assert_equal "&chain", result.lift_methods[1].lifted_params
  assert_includes result.lift_text, "def around_action_l2__posts_controller(&action)\n    c = self\n    c.wrap { action.call }\n"
end

test "a rescue_from closure takes the exception, and is its with:" do
  result = lift_body("  rescue_from(Gone, Lost) { |e| show e }\n  rescue_from Bad, with: -> { head :ok }\n" \
                     "  rescue_from Old do |c, e|\n    c.show e\n  end\n")
  assert_equal "rescue_from(Gone, Lost, with: :rescue_from_l2__posts_controller)", lifted_line(result, 2)
  assert_equal "rescue_from Bad, with: :rescue_from_l3__posts_controller", lifted_line(result, 3)
  assert_equal "rescue_from Old, with: :rescue_from_l4__posts_controller", lifted_line(result, 4)
  assert_equal ["e", "", "e"], result.lift_methods.map { |m| m.lifted_params }
  assert_equal "    c = self\n    c.show e\n", result.lift_methods[2].lifted_body
end

test "rate_limit, allow_browser, layout, protect_from_forgery and etag closures are lifted" do
  result = lift_body("  rate_limit to: 1, within: 60, by: -> { user.id }, with: -> { head :ok }\n" \
                     "  allow_browser versions: :modern, block: -> { head :ok }\n  layout -> { admin? ? \"a\" : \"b\" }\n" \
                     "  protect_from_forgery with: :exception, if: -> { html? }\n  etag { user.id }\n")
  assert_equal "rate_limit to: 1, within: 60, by: :rate_limit_l2__posts_controller, with: :rate_limit_l2_2__posts_controller",
               lifted_line(result, 2)
  assert_equal "allow_browser versions: :modern, block: :allow_browser_l3__posts_controller", lifted_line(result, 3)
  assert_equal "layout :layout_l4__posts_controller", lifted_line(result, 4)
  assert_equal "protect_from_forgery with: :exception, if: :protect_from_forgery_if_l5__posts_controller",
               lifted_line(result, 5)
  assert_equal "etag :etag_l6__posts_controller", lifted_line(result, 6)
end

test "next in the closure's own body leaves the method; an inner block's stays" do
  result = lift_body("  before_action do\n    next if a?\n    next head(:ok) unless b?\n    list.each { |x| next if x }\n" \
                     "    while c?\n      next\n    end\n    return_to(:next)\n    note \"next\" # next\n  end\n")
  assert_equal "    return if a?\n    return head(:ok) unless b?\n    list.each { |x| next if x }\n    while c?\n      next\n" \
               "    end\n    return_to(:next)\n    note \"next\" # next\n", result.lift_methods[0].lifted_body
end

test "with_options is taken apart: its options go where a declaration does not give them" do
  source = <<~'RUBY'
    class PostsController < ApplicationController
      with_options only: [:show, :edit], if: :ready? do
        before_action :a
        before_action :b, only: :index # its own
        before_action(:c)
        with_options unless: :off? do |o|
          o.after_action { d }
        end
      end
      before_action :z
    end
  RUBY
  result = lift(source)
  assert_same_lines source, result
  assert_equal ["", "before_action :a, only: [:show, :edit], if: :ready?",
                "before_action :b, only: :index, if: :ready? # its own",
                "before_action(:c, only: [:show, :edit], if: :ready?)", "",
                "after_action :after_action_l7__posts_controller, unless: :off?, only: [:show, :edit], if: :ready?",
                "", "", "before_action :z"], result.lift_source.lines[1, 9].map { |l| l.strip }
end

test "a line without the inner with_options block's parameter keeps the outer options" do
  result = lift_body(<<~'RUBY'.lines.map { |l| "  #{l}" }.join)
    self.with_options only: :show do
      with_options if: :beta? do |o|
        o.before_action :a
        self.skip_before_action :b
        o.with_options unless: :c? do |p|
          p.before_action :d
          before_action :e
        end
      end
    end
    with_options except: :index do |o|
      if FOO
        o.before_action :f
      end
      before_action :g
      o.with_options if: :h? do |p|
        o.before_action :i
        p.before_action :j
      end
    end
  RUBY
  assert_equal ["before_action :a, if: :beta?, only: :show", "self.skip_before_action :b, only: :show",
                "before_action :d, unless: :c?, if: :beta?, only: :show", "before_action :e, only: :show", "if FOO",
                "before_action :f, except: :index", "end", "before_action :g", "before_action :i, except: :index",
                "before_action :j, if: :h?, except: :index", "end"],
               result.lift_source.lines.map { |l| l.strip }.reject { |l| l == "" }[1, 11]
  deep = lift_body("  with_options only: :a do\n    with_options if: :b do |o|\n      with_options unless: :c do |q|\n" \
                   "        o.before_action :d\n        q.before_action :e\n        before_action :f\n      end\n    end\n  end\n")
  assert_equal ["before_action :d, if: :b, only: :a", "before_action :e, unless: :c, only: :a", "before_action :f, only: :a"],
               deep.lift_source.lines[4, 3].map { |l| l.strip }
  assert_includes lift_refusal("  with_options only: :a do\n    other.before_action :b\n  end\n"), "(got other); move this line out of the block"
  assert_includes lift_refusal("  with_options only: :a do |o|\n    with_options if: :b do\n      o.before_action :c\n    end\n  end\n"),
                  "4: gen does not read o. inside another with_options that has no parameter"
  assert_includes lift_refusal("  with_options only: :a do |o|\n    guard(o)\n  end\n"), "3: gen reads o, with_options' parameter, only at"
end

test "a closure after a backslash, in parentheses of its own, or below a list of words" do
  assert_equal ":before_action_l3__posts_controller, only: :show",
               lifted_line(lift_body("  before_action \\\n    -> { a }, only: :show\n"), 3)
  assert_equal "before_action :before_action_l2__posts_controller, only: :show",
               lifted_line(lift_body("  before_action (-> { a }), only: :show\n"), 2)
  result = lift_body("  with_options only: %i[\n    index\n    show\n  ] do\n    before_action { a }\n  end\n")
  assert_equal "before_action :before_action_l6__posts_controller, only: %i[ index show ]", lifted_line(result, 6)
end

test "every local of the code around a block is refused, one read in a String too" do
  reads = "of before_action reads"
  assert_includes lift_refusal("  a, (b, *c) = 1, [2, 3]\n  before_action { check(b) }\n"), "3: this block #{reads} b"
  assert_includes lift_refusal("  a, (b, *c) = 1, [2, 3]\n  before_action { check(c) }\n"), "3: this block #{reads} c"
  assert_includes lift_refusal("  for z in LIST do\n    before_action { check(z) }\n  end\n"), "3: this block #{reads} z"
  assert_includes lift_refusal("  begin\n    x\n  rescue Gone => e\n    before_action { check(e) }\n  end\n"), "5: this block #{reads} e"
  assert_includes lift_refusal("  def self.guard role, b = f(1, 2), **o\n    before_action(**o) { check(role) }\n  end\n"), "3: this block #{reads} role"
  assert_includes lift_refusal("  def self.guard role, **o\n    before_action(**o) { check(o) }\n  end\n"), "3: this block #{reads} o"
  assert_includes lift_refusal("  sql = 1\n  before_action { log \"a \#{sql}\" }\n"), "3: this block #{reads} sql"
  assert_includes lift_refusal("  sql = 1\n  before_action do\n    log <<~X\n      a \#{x(sql)}\n    X\n  end\n"), "5: this block #{reads} sql"
  assert_includes lift_refusal("  LIST.each do |(m, n), *k|\n    before_action { check(n) }\n  end\n"), "3: this block #{reads} n"
  assert_includes lift_refusal("  LIST.each do |(m, n), *k|\n    before_action { check(k) }\n  end\n"), "3: this block #{reads} k"
  heredoc = "  id = 1\n  before_action do\n    log <<~%s\n      \#{%s}\n    X\n  end\n"
  assert_includes lift_refusal(format(heredoc, "X", "a(\"b \#{id}\")")), "5: this block #{reads} id"
  assert lift_body(format(heredoc, "X", "params[\"id\"]")).lift_changed?
  assert lift_body(format(heredoc, "'X'", "id")).lift_changed?
  ["\"\#{params[\"id\"]}\"", "'\#{id}'", "%q(\#{id})"].each do |text|
    assert lift_body("  id = 1\n  before_action { log #{text} }\n").lift_changed?
  end
  assert_includes lift_refusal("  before_action { log \"\#{it.x}\" }\n"), "2: name the parameter"
  assert lift_body("  sql = 1\n  before_action { log \"sql \#{a.sql} \#{b(:sql)} \#{@sql}\" } # \#{sql}\n").lift_changed?
  assert lift_body("  sql = 1\n  before_action do\n    # \#{sql}\n    log \"sql\"\n  end\n").lift_changed?
end

test "a concern's closures are methods of the module, a namespaced class's carry its name" do
  concern = lift("module Admin\n  module Gate\n    extend ActiveSupport::Concern\n\n    included do\n      before_action { check }\n    end\n\n" \
                 "    class_methods do\n      def guard = before_action -> { check }\n    end\n  end\nend\n",
                 "app/controllers/concerns/admin/gate.rb")
  assert_equal ["before_action_l6__admin__gate", "before_action_l10__admin__gate"], concern.lift_methods.map { |m| m.lifted_name }
  assert_equal ["Admin::Gate", "Admin::Gate"], concern.lift_methods.map { |m| m.lifted_owner }
  assert_equal "def guard = before_action :before_action_l10__admin__gate", lifted_line(concern, 10)
  assert_equal "  end\nend\n", concern.lift_text.lines.last(2).join
end

test "Ruby that only looks like a declaration's closure is left" do
  source = <<~'RUBY'
    class PostsController < ApplicationController
      NOTE = "before_action { x }"
      LIST = [1].map { |x| x }
      # before_action { x }
      TEXT = <<~T
        before_action { x }
      T
      scope :a, -> { b }

      def show
        layout = -> { 1 }
        before_action { layout.call }
      end
    end
  RUBY
  refute lift(source).lift_changed?
end

test "what a method cannot do is refused with its line" do
  assert_includes lift_refusal("  def self.guard(name)\n    before_action { check(name) }\n  end\n"),
                  "3: this block of before_action reads name, a local of the code around it"
  assert_includes lift_refusal("  before_action { break }\n"), "2: `break` cannot leave this block"
  assert_includes lift_refusal("  before_action { it.load }\n"), "2: name the parameter of this block of before_action"
  assert_includes lift_refusal("  before_action { _1.load }\n"), "2: name the parameter of this block of before_action"
  assert_includes lift_refusal("  before_action :a, if: -> { next true }\n"), "2: `next` with a value in a condition of before_action"
  assert_includes lift_refusal("  before_action { |a, b| a }\n"), "2: a block of before_action takes one parameter here (got a, b)"
  assert_includes lift_refusal("  before_action :a, only: -> { [:show] }\n"), "2: gen makes no method of a lambda in only: of before_action"
  assert_includes lift_refusal("  before_action(x || -> { y })\n"), "2: gen makes a method of a lambda only where before_action takes it whole"
  assert_includes lift_refusal("  before_action -> { a(<<~X) }\n    text\n  X\n"), "2: the text of the heredoc is below the end"
  assert_includes lift_refusal("  with_options(OPTIONS) do\n    before_action :a\n  end\n"), "2: gen reads the options of with_options"
  assert_includes lift_refusal("  with_options only: :a do\n    x = 1\n  end\n"), "3: gen takes with_options apart only"
end

test "a bracket in a character or a String does not hide a block; brackets gen cannot match up are refused" do
  body = "  before_action do\n    a = [?}, ?{, :\"{\"]\n    b = c? ? {d: 1} : {}\n  end\n  before_action { e }\n"
  assert_equal 2, lift_body(body).lift_methods.size
  assert_equal "3: gen cannot make a method of this block: what line 2 opens or closes has no counterpart it finds",
               lift_refusal("  x = 1)\n  before_action { load }\n")
  refute lift_body("  x = 1)\n  before_action :load\n").lift_changed?
end

test "a model's declarations are lifted with rules of their own" do
  rules = Cybertrain::Gen::ClosureLift.no_rules
  rules << Cybertrain::Gen::LiftRule.new(%w[after_create_commit before_save], %w[* & if unless], :self)
  rules << Cybertrain::Gen::LiftRule.new(%w[validates], %w[if unless], :self)
  source = "class Post < ApplicationRecord\n  after_create_commit -> { ping }\n  before_save { |post| post.trim }\n" \
           "  validates :title, presence: true, if: -> { live? }\n  scope :live, -> { where(live: true) }\nend\n"
  result = Cybertrain::Gen::ClosureLift.lift("app/models/post.rb", source, rules)
  assert_equal ["after_create_commit :after_create_commit_l2__post", "before_save :before_save_l3__post",
                "validates :title, presence: true, if: :validates_if_l4__post", "scope :live, -> { where(live: true) }"],
               result.lift_source.lines[1, 4].map { |l| l.strip }
end

Cybertrain::Test.run!
