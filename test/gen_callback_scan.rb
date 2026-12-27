require "cybertrain/test"
require "cybertrain/generator"

# How gen reads a controller's callback declarations (CallbackReader), puts
# them in the order they have at run time and refuses what it cannot see.

SCAN_FILE = "app/controllers/posts_controller.rb"

def scan_controller(body, name = "PostsController", parent = "ApplicationController")
  file = "app/controllers/#{Cybertrain::Inflector.underscore(name)}.rb"
  Cybertrain::Gen::ControllerScan.scan_source(file, "class #{name} < #{parent}\n#{body}end\n")
end

def scan_concern(name, body)
  file = "app/controllers/concerns/#{Cybertrain::Inflector.underscore(name)}.rb"
  Cybertrain::Gen::ConcernScan.scan_source(file, "module #{name}\n  extend ActiveSupport::Concern\n\n#{body}end\n")
end

def no_concerns = Cybertrain::Gen::ConcernScan.no_concern_infos

def refusal_of(body)
  msg = assert_raises("ArgumentError") { scan_controller(body) }
  msg.delete_prefix("#{SCAN_FILE}:")
end

# "within macro names|options" of each declaration but calls of nothing.
def decl_words(info)
  info.callback_decls.select { |d| d.decl_kind != "call" }.map do |d|
    "#{d.decl_within} #{d.decl_macro} #{d.decl_names.join(",")}|#{d.decl_options.join(", ")}".strip
  end
end

def running(info, infos, concerns, action) = Cybertrain::Gen::CallbackScan.running(info, infos, concerns, action).join(" ")

test "every signature is read, on one or several lines" do
  info = scan_controller(<<~'RUBY')
    before_action :a, :b, only: :show
    prepend_before_action(:c, except: %i[index show], if: [:x?, :y?])
    append_after_action :d,
                        only: "index", # why
                        unless: :z?
    around_action :e, :only => [:show]
    skip_around_action :e, raise: false
    before_action :f if ENABLED
  RUBY
  assert_equal ["before_action a,b|only: :show", "prepend_before_action c|except: %i[index show], if: [:x?, :y?]",
                "append_after_action d|only: \"index\", unless: :z?", "around_action e|only: [:show]",
                "skip_around_action e|raise: false", "before_action f|"], decl_words(info)
  assert_equal ["a", "b", "c", "d", "f"], info.callbacks
  assert_equal ["e"], Cybertrain::Gen::CallbackScan.around_methods(info.callback_decls)
  assert_equal ["x?", "y?"], info.callback_decls[1].decl_conditions
end

test "a class method's declarations are read in every form of def" do
  info = scan_controller(<<~'RUBY'.lines.map { |l| "  #{l}" }.join)
    def self.one(**options) = before_action :a, **options
    def self.two(**options) =
      before_action :b, **options
    def self.three(names)
      after_action :c, only: names
      rescue_from Gone, with: :gone
    end
    class << self
      def four
        around_action(:d)
      end
    end
    private_class_method def self.five = skip_before_action(:a)
    def show
      before_action :not_one
    end
    before_action :z
  RUBY
  assert_equal ["one before_action a|**options", "two before_action b|**options", "three after_action c|only: names",
                "three rescue_from gone|with: :gone", "four around_action d|", "five skip_before_action a|",
                "before_action z|"], decl_words(info)
  assert_equal ["a", "b", "c", "gone", "z"], info.callbacks
end

test "a name gen cannot see is refused with its line and what to write" do
  takes = "takes a method's name as a Symbol"
  assert_includes refusal_of("  before_action(*LIST)\n"), "2: before_action #{takes}, or a block: before_action :name"
  assert_includes refusal_of("  before_action(&:load)\n"), "2: before_action #{takes}"
  assert_includes refusal_of("  before_action Gate.new\n"), "2: before_action #{takes}"
  assert_includes refusal_of("  around_action \"a\"\n"), "2: around_action #{takes}"
  assert_includes refusal_of("  skip_before_action(*LIST)\n"), "2: skip_before_action #{takes}: skip_before_action :name"
  assert_includes refusal_of("  def self.guard(*names)\n    before_action(*names)\n  end\n"), "3: before_action #{takes}"
  assert_includes refusal_of("  def self.guard(*names) = before_action(*names)\n"), "2: before_action #{takes}"
  sent = "gen does not see a declaration made with send"
  assert_includes refusal_of("  send(:before_action, :a)\n"), "2: #{sent}"
  assert_includes refusal_of("  public_send :rescue_from, Gone, with: :a\n"), "2: #{sent}"
  assert_includes refusal_of("  before_action :a, if: CHECK\n"), "2: if: of before_action takes a method's name as a Symbol, a lambda"
  assert_includes refusal_of("  before_action :a, unless: \"b?\"\n"), "2: unless: of before_action takes"
  assert_includes refusal_of("  etag { user.id }\n"), "2: etag in a controller's class body is not supported"
  assert_includes refusal_of("  before_action :a; skip_before_action :b\n"), "2: gen reads skip_before_action only at the start"
end

test "a declaration that does not start its statement is refused" do
  only = "gen reads"
  ["if FOO then before_action :b end", "FOO and before_action :b", "FOO && before_action(:c)", "Y = before_action :a",
   "[before_action(:a)]", "private(before_action(:a))", "x ? self.before_action(:a) : nil", "FOO && rescue_from(Gone, with: :a)",
   "def self.guard; before_action { b }; end", "FOO && before_action { b }"].each do |line|
    assert_includes refusal_of("  #{line}\n"), "2: #{only}"
  end
  msg = assert_raises("ArgumentError") do
    Cybertrain::Gen::ControllerScan.scan_source(SCAN_FILE, "class PostsController < A; before_action { b }\nend\n")
  end
  assert_includes msg, "#{SCAN_FILE}:1: gen reads before_action only at the start of a line"
  msg = assert_raises("ArgumentError") { scan_concern("Gate", "  FOO && before_action(:a)\n") }
  assert_includes msg, "gate.rb:4: a concern declares before_action in its `included do ... end` block"
  fine = scan_controller("  guard :before_action, before_action: 1\n  def show = before_action(:a)\n  X.before_action_names\n")
  assert_equal [], decl_words(fine)
  # Methods of the application's own by a declaration's name.
  gate = scan_concern("Gate", "  def y; z(rate_limit); end\n  def x\n    z(rate_limit)\n  end\n  def w = z(rate_limit)\n")
  assert_equal ["y", "x", "w"], gate.concern_defs.map { |d| d.name }
  assert_equal [], decl_words(scan_controller("  def self.allow_browser(x); super; end\n"))
  assert_includes assert_raises("ArgumentError") { scan_concern("Gate", "  def self.y; before_action :a; end\n") }, "gate.rb:4:"
  assert_includes refusal_of("  before_action :before_action_l3__posts\n"), "2: names like before_action_l3__posts are gen's"
end

test "a list of words over several lines is read" do
  posts = scan_controller("  before_action :a, only: %i[\n    show\n    edit\n  ], if: %i[x?\n    y?]\n  layout \"b\", only: %i[\n    show\n  ]\n" \
                          "  before_action :c, only: %i[\n    index # show\n  ]\n")
  assert_equal ["x?", "y?"], posts.callback_decls[0].decl_conditions
  assert_equal "a", running(posts, [posts], no_concerns, "edit")
  assert_equal "c", running(posts, [posts], no_concerns, "index")
  assert_equal ["show"], posts.layouts[0].layout_only
end

test "a closure's callbacks do not replace each other" do
  posts = scan_controller("  def self.role(**o)\n    before_action(**o) { a }\n  end\n  role only: :index\n  role only: :show\n")
  assert_equal "before_action_l3__posts_controller", running(posts, [posts], no_concerns, "index")
  assert_equal "before_action_l3__posts_controller", running(posts, [posts], no_concerns, "show")
end

test "what may not run is refused above the include whose place it counts for" do
  gate = scan_concern("Gate", "  included do\n    before_action :g\n  end\n")
  plain = scan_concern("Plain", "  included do\n    helper_method :g\n  end\n")
  concerns = [gate, plain]
  scan = Cybertrain::Gen::CallbackScan
  ["before_action :a if FOO", "if FOO\n    before_action :a\n  end", "guard if FOO", "early",
   "LIST.each do |x|\n    before_action :a\n  end"].each do |line|
    methods = "  def self.guard = before_action(:a)\n  def self.early\n    return if FOO\n\n    before_action :a\n  end\n"
    bad = scan_controller("  #{line}\n  include Gate\n#{methods}")
    msg = assert_raises("ArgumentError") { scan.check_splices(bad, [bad], concerns) }
    assert_includes msg, "this before_action may not run, and gen places what Gate declares (include, #{SCAN_FILE}:"
  end
  # What a literal, a block or a consumed line opens is closed again.
  ["LIST = {\n    a: 1,\n    b: 2,\n  }.freeze", "LIST = [{\n    a: 1,\n  }]", "LIST = Foo.new({\n    a: 1 })",
   "class_attribute :foo, default: {\n    a: 1,\n  }", "X = if FOO\n        1\n      else\n        2\n      end", "x = begin\n    1\n  end",
   "LIST.each do |n|\n    note n,\n         1\n  end", "LIST.each { |n|\n    note n }", "guard_with do |x|\n    x\n  end",
   "def x = {\n    a: 1,\n  }", "with(a,\n    b) do\n    c\n  end", "x = {\n    a: ?{ }", "class Gone < StandardError\n    X = 1\n  end"].each do |line|
    ok = scan_controller("  #{line}\n  before_action :c\n  include Gate\n  def self.guard_with = before_action(:d)\n")
    assert_nil scan.check_splices(ok, [ok], concerns)
    inside = scan_controller("  guard\n  include Gate\n  def self.guard\n    #{line}\n    before_action :c\n  end\n") unless line.start_with?("def ", "class ")
    assert_nil scan.check_splices(inside, [inside], concerns) unless inside.nil?
  end
  hashes = scan_concern("Hashes", "  included do\n    x = {\n      a: 1,\n    }\n    before_action :h\n  end\n")
  both = scan_controller("  include Hashes\n  include Gate\n")
  assert_nil scan.check_splices(both, [both], [gate, hashes])
  ["LIST.each { |n|\n    before_action :a\n  }", "with(a,\n    b) do\n    before_action :a\n  end", "x = if FOO\n        before_action :a\n      end"].each do |line|
    bad = scan_controller("  #{line}\n  include Gate\n")
    assert_includes assert_raises("ArgumentError") { scan.check_splices(bad, [bad], concerns) }, "may not run"
  end
  fine = scan_controller("  if FOO\n    x\n  end\n  before_action :b\n  include Gate\n  before_action :a if FOO\n  include Plain\n")
  assert_nil scan.check_splices(fine, [fine], concerns)
end

test "a refusal below a lifted closure names the line of the file" do
  source = "class PostsController < ApplicationController\n  before_action { load }\nend\n\nbefore_action :late\n"
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::ControllerScan.scan_source(SCAN_FILE, source) }
  assert_includes msg, "#{SCAN_FILE}:5: gen reads before_action in a class body only"
end

test "a concern's declaration outside its included block is refused, those in it are read" do
  msg = assert_raises("ArgumentError") { scan_concern("Gate", "  before_action :a\n") }
  assert_equal "app/controllers/concerns/gate.rb:4: a concern declares before_action in its `included do ... end` block", msg
  gate = scan_concern("Gate", "  included do\n    around_action :a\n    after_action { b }\n  end\n\n  class_methods do\n" \
                              "    def guard = before_action(:c, if: :d?)\n    def plain = 1\n  end\n")
  assert_equal ["around_action", "after_action", "before_action"], gate.concern_callback_decls.select { |d| d.decl_kind != "call" }.map { |d| d.decl_macro }
  assert_equal ["after_action_l6__gate", "c"], gate.concern_callbacks
  assert Cybertrain::Gen::CallbackScan.declares_in_class_methods?(gate)
  refute Cybertrain::Gen::CallbackScan.declares_in_class_methods?(scan_concern("Plain", "  class_methods do\n    def plain = 1\n  end\n"))
end

test "gen/concerns.rb counts callback lines, skips and what a called class method declares" do
  gate = scan_concern("Gate", "  included do\n    around_action :a\n    skip_before_action :b, raise: false\n    before_action :c\n  end\n")
  other = scan_concern("Other", "  included do\n    before_action :d\n  end\n")
  posts = scan_controller("  prepend_before_action :e\n  around_action :f, :g\n  guard only: :show\n  allow_unauthenticated_access\n" \
                          "  include Gate\n  include Other\n  def self.guard(**o)\n    before_action :h, **o\n    after_action :i\n  end\n")
  out = Cybertrain::Gen::ConcernsEmitter.emit([posts], [gate, other])
  assert_includes out, "  concern_insert_at(4, 0, 1)\n  around_action :a\n"
  assert_includes out, "  concern_insert_at(6, 0, 2)\n  before_action :d\n"
end

test "a class method's call hands its options on; its condition has an arm when it is a method" do
  posts = scan_controller("  guard only: :show, if: :own?\n  other if: :none?\n  def self.guard(**o) = before_action(:a, **o)\n  def own? = true\n")
  assert_equal "a", running(posts, [posts], no_concerns, "show")
  assert_equal "", running(posts, [posts], no_concerns, "index")
  assert_equal ["own?"], Cybertrain::Gen::ControllerValidation.callback_conditions(posts, [posts], no_concerns)
end

test "the callbacks that may run for an action follow the lines: skipped, declared again, a concern's at its include" do
  app = scan_controller("  before_action :a\n  before_action :b\n  around_action :r\n", "ApplicationController", "Cybertrain::Controller")
  gate = scan_concern("Gate", "  included do\n    before_action :b\n  end\n")
  posts = scan_controller("  skip_before_action :a, only: :show\n  skip_before_action :b\n  include Gate\n" \
                          "  skip_around_action :r, if: :x?\n  before_action :c, except: :show\n")
  infos = [app, posts]
  assert_equal "a b r", running(app, infos, [gate], "index")
  assert_equal "r b", running(posts, infos, [gate], "show")
  assert_equal "a r b c", running(posts, infos, [gate], "index")
end

test "a skip of a callback nothing declares is refused with its line" do
  app = scan_controller("  before_action :a\n", "ApplicationController", "Cybertrain::Controller")
  gate = scan_concern("Gate", "  included do\n    before_action :g\n  end\n")
  scan = Cybertrain::Gen::CallbackScan
  fine = scan_controller("  skip_before_action :a\n  skip_after_action :z, raise: false\n  include Gate\n  skip_before_action :g\n")
  assert_nil scan.check_skips(fine, [app, fine], [gate])
  bad = scan_controller("\n  skip_before_action :a, :typo\n")
  msg = assert_raises("ArgumentError") { scan.check_skips(bad, [app, bad], [gate]) }
  assert_equal "#{SCAN_FILE}:3: skip_before_action :typo in PostsController: no before_action :typo in the controller, " \
               "its parents or its concerns (raise: false allows it)", msg
  kind = scan_controller("  skip_after_action :a\n")
  assert_includes assert_raises("ArgumentError") { scan.check_skips(kind, [app, kind], [gate]) }, "no after_action :a"
  # Every controller has the forgery check.
  token = scan_controller("  skip_before_action :verify_authenticity_token\n")
  assert_nil scan.check_skips(token, [app, token], [gate])
  assert_nil scan.check_skip_order(token, [app, token], [gate])
  late = scan_controller("  LIST = {\n    a: 1,\n  }\n  skip_before_action :b\n  before_action :b\n")
  assert_includes assert_raises("ArgumentError") { scan.check_skip_order(late, [app, late], [gate]) }, "stands above"
  above = scan_controller("  skip_before_action :b\n  before_action :b\n")
  assert_equal "#{SCAN_FILE}:2: skip_before_action :b stands above the before_action :b it is for (#{SCAN_FILE}:3), which " \
               "raises when it runs; write it below", assert_raises("ArgumentError") { scan.check_skip_order(above, [app, above], [gate]) }
  include_below = scan_controller("  skip_before_action :g\n  include Gate\n")
  assert_includes assert_raises("ArgumentError") { scan.check_skip_order(include_below, [app, include_below], [gate]) }, "stands above"
  again = scan_controller("  skip_before_action :a\n  before_action :a\n")
  assert_nil scan.check_skip_order(again, [app, again], [gate])
  # Nothing is known of a parent gen did not scan.
  far = scan_controller("  skip_before_action :typo\n", "PostsController", "Engine::BaseController")
  assert_nil scan.check_skips(far, [far], [gate])
end

# What check_skip_order says of the class below app: "" for nothing.
def skip_order(app_lines, lines, concerns)
  app = scan_controller(app_lines, "ApplicationController", "Cybertrain::Controller")
  posts = scan_controller(lines)
  Cybertrain::Gen::CallbackScan.check_skip_order(posts, [app, posts], concerns)
  ""
rescue ArgumentError => e
  e.message.sub("#{SCAN_FILE}:", "").sub("app/controllers/application_controller.rb:3", "above").gsub(SCAN_FILE, "")
end

test "a second skip of a callback is refused once a skip took it out for every action" do
  auth = "  before_action :require_authentication\n"
  twice = "2: :require_authentication is skipped for every action already (above), and a second skip raises when it runs in " \
          "PostsController; delete this one"
  assert_equal twice, skip_order("#{auth}  allow_unauthenticated_access\n", "  allow_unauthenticated_access only: [:new, :create]\n", no_concerns)
  assert_equal twice, skip_order("#{auth}  skip_before_action :require_authentication, only: nil\n",
                                 "  skip_before_action :require_authentication\n", no_concerns)
  assert_equal twice.sub("2:", "3:").sub("above", ":2"),
               skip_order(auth, "  allow_unauthenticated_access\n  allow_unauthenticated_access only: :show\n", no_concerns)
  gate = scan_concern("Gate", "  included do\n    skip_before_action :require_authentication, raise: false\n  end\n")
  assert_includes skip_order(auth, "  include Gate\n  skip_before_action :require_authentication\n", [gate]), "delete this one"
  open = "  def self.open_all = skip_before_action(:a)\n"
  # A class method's skip is refused at its call, not in the method.
  assert_equal "2: open_all skips :a (above), which is skipped for every action already " \
               "(app/controllers/application_controller.rb:4), and a second skip raises when it runs in " \
               "PostsController; delete this call, or give the skip raise: false",
               skip_order("  before_action :a\n#{open}  open_all\n", "  open_all\n", no_concerns)
  both = "  def self.both\n    skip_before_action :a\n    skip_before_action :a\n  end\n"
  assert_equal "2: both skips :a twice in PostsController, and the second raises; skip it once",
               skip_order("  before_action :a\n#{both}", "  both\n", no_concerns)
end

test "a repeated skip of Rails 8's own concern names the lines that call it" do
  auth = scan_concern("Authentication", "  included do\n    before_action :require_authentication\n  end\n\n" \
                                        "  class_methods do\n    def allow_unauthenticated_access(**options)\n" \
                                        "      skip_before_action :require_authentication, **options\n    end\n  end\n")
  inner = "app/controllers/concerns/authentication.rb"
  said = skip_order("  include Authentication\n  allow_unauthenticated_access\n",
                    "  allow_unauthenticated_access only: :new\n", [auth])
  assert_equal "2: allow_unauthenticated_access skips :require_authentication (#{inner}:10), which is skipped for " \
               "every action already (above), and a second skip raises when it runs in PostsController; delete this " \
               "call, or give the skip raise: false", said
  # A call within another class method: the line of the class's body.
  through = "  include Authentication\n  def self.open_up = allow_unauthenticated_access\n  open_up\n"
  assert_includes skip_order(through, "  open_up\n", [auth]), "2: open_up skips :require_authentication (#{inner}:10)"
  # Above the include that declares it.
  above = skip_order("", "  allow_unauthenticated_access only: :new\n  include Authentication\n", [auth])
  assert_equal "2: allow_unauthenticated_access skips :require_authentication (#{inner}:10) above the before_action " \
               ":require_authentication it is for (#{inner}:5, included at :3), which raises when it runs; " \
               "write it below", above
end

test "a skip with if: nil never applies, as in Rails" do
  auth = "  before_action :a\n"
  ["if: nil", "unless: nil", "if: []", "only: nil, if: nil"].each do |never|
    assert_equal "", skip_order("#{auth}  skip_before_action :a, #{never}\n", "  skip_before_action :a\n", no_concerns)
  end
  whole = "#{auth}  skip_before_action :a, only: nil, except: nil\n"
  twice = skip_order(whole, "  skip_before_action :a\n", no_concerns)
  assert_includes twice, "already"
  app = scan_controller("#{auth}  skip_before_action :a, if: nil\n", "ApplicationController", "Cybertrain::Controller")
  assert_equal "a", running(app, [app], no_concerns, "show")
end

test "a skip after one that leaves something, or below a new declaration, stays" do
  auth = "  before_action :a\n"
  again = "  skip_before_action :a\n"
  ["#{again}  before_action :a, only: :edit\n", "  skip_before_action :a, only: :show\n",
   "  skip_before_action :a, except: [:edit]\n", "  skip_before_action :a, only: []\n", "  skip_before_action :a, if: :x?\n",
   "  skip_before_action(:a) if ENV[\"X\"]\n"].each do |first|
    assert_equal "", skip_order(auth, "#{first}#{again}", no_concerns)
    assert_equal "", skip_order("#{auth}#{first}", again, no_concerns)
  end
  assert_equal "", skip_order(auth, "#{again}  skip_before_action :a, raise: false\n", no_concerns)
  assert_equal "", skip_order("#{auth}  after_action :a\n", "#{again}  skip_after_action :a\n", no_concerns)
  assert_equal "", skip_order(auth, "  skip_forgery_protection\n  skip_before_action :verify_authenticity_token\n", no_concerns)
end

test "the forgery check is a before callback, its skip one of that callback" do
  info = scan_controller(<<~'RUBY')
    protect_from_forgery
    protect_from_forgery with: :null_session, store: :session, prepend: true, if: :form?
    skip_forgery_protection
    skip_forgery_protection only: :hook, unless: -> { cookie? }
    before_action :a
  RUBY
  name = "verify_authenticity_token"
  assert_equal ["protect_from_forgery #{name}|",
                "protect_from_forgery #{name}|with: :null_session, store: :session, prepend: true, if: :form?",
                "skip_forgery_protection #{name}|raise: false",
                "skip_forgery_protection #{name}|only: :hook, unless: :skip_forgery_protection_unless_l5__posts_controller, raise: false",
                "before_action a|"], decl_words(info)
  scan = Cybertrain::Gen::CallbackScan
  assert_equal [3, 2], [scan.callback_count(info.callback_decls), scan.skip_count(info.callback_decls)]
  # The controller runs it itself: no arm of run_callback, no source to read.
  assert_equal ["a"], info.callbacks
  assert_equal "a", running(info, [info], no_concerns, "index")
end

test "a declaration whose first option is if: or unless: is read" do
  info = scan_controller("  protect_from_forgery if: :a?\n  skip_forgery_protection unless: :b?\n  rate_limit if: :c?, to: 1, within: 60\n" \
                         "  allow_browser if: :d?, versions: :modern\n  protect_from_forgery if ENABLED\n")
  name = "verify_authenticity_token"
  assert_equal ["protect_from_forgery #{name}|if: :a?", "skip_forgery_protection #{name}|unless: :b?, raise: false",
                "rate_limit |if: :c?, to: 1, within: 60", "allow_browser |if: :d?, versions: :modern",
                "protect_from_forgery #{name}|"], decl_words(info)
end

# What gen says of the last of these controllers' forgery check, "" when it
# takes it.
def place_refusal(infos, concerns = no_concerns)
  Cybertrain::Gen::CallbackScan.check_forgery_place(infos.last, infos, concerns)
  ""
rescue ArgumentError => e
  e.message
end

def base_controller(body, parent = "ActionController::Base") = scan_controller(body, "ApplicationController", parent)

NULL_IF = "  protect_from_forgery with: :null_session, if: :cookie_user?\n"

test "a weak forgery check with a condition is refused below a callback" do
  assert_equal "app/controllers/application_controller.rb:3: protect_from_forgery with an if: or unless: checks the token at its " \
               "own place, and before_action :load (app/controllers/application_controller.rb:2) runs before it: it would " \
               "read the session that with: :null_session or :reset_session is to keep from a forged request; add prepend: true, " \
               "or drop the condition", place_refusal([base_controller("  before_action :load\n#{NULL_IF}")])
  reset = NULL_IF.sub("null", "reset").sub("if:", "unless:")
  assert_includes place_refusal([base_controller("  around_action :load\n#{reset}")]), "around_action :load"
  assert_includes place_refusal([base_controller("  rate_limit to: 1, within: 60\n#{NULL_IF}")]), "and rate_limit ("
  named = "  before_action :load\n  protect_from_forgery with: :null_session\n  before_action :verify_authenticity_token, if: :a?\n"
  assert_includes place_refusal([base_controller(named)]), "write prepend_before_action, or drop the condition"
end

test "a strict, a first or an unconditional forgery check is taken, and one that a skip took out" do
  ["  before_action :load\n  protect_from_forgery with: :exception, if: :cookie_user?\n",
   "  before_action :load\n  protect_from_forgery unless: :token_user?\n",
   "  before_action :load\n  protect_from_forgery with: :null_session, only: :create\n",
   "  before_action :load\n  protect_from_forgery with: :null_session, if: nil, unless: []\n",
   "  before_action :load\n#{NULL_IF.chomp}, prepend: true\n",
   "  after_action :log\n#{NULL_IF}  before_action :load\n",
   "  before_action :load\n  skip_before_action :load\n#{NULL_IF}",
   "  before_action :load\n#{NULL_IF}  skip_forgery_protection\n",
   "  before_action :load\n#{NULL_IF}  protect_from_forgery\n"].each do |body|
    assert_equal "", place_refusal([base_controller(body)])
  end
end

test "the forgery check's place counts the callbacks and the way of parents and concerns" do
  load = base_controller("  before_action :load\n")
  assert_includes place_refusal([load, scan_controller(NULL_IF)]), "#{SCAN_FILE}:2: protect_from_forgery"
  weak = base_controller("  protect_from_forgery with: :null_session\n  before_action :load\n")
  assert_equal "", place_refusal([weak])
  # The child names no way of its own: the parent's.
  assert_includes place_refusal([weak, scan_controller("  protect_from_forgery if: :cookie_user?\n")]), "#{SCAN_FILE}:2:"
  assert_equal "", place_refusal([weak, scan_controller("  protect_from_forgery with: :exception, if: :cookie_user?\n")])
  strict = base_controller("  before_action :load\n  protect_from_forgery with: :exception, if: :cookie_user?\n")
  assert_equal "", place_refusal([strict, scan_controller("  protect_from_forgery with: :null_session\n")])
  gate = scan_concern("Gate", "  included do\n    before_action :gate\n  end\n")
  assert_includes place_refusal([base_controller("  include Gate\n#{NULL_IF}")], [gate]), "before_action :gate"
  assert_equal "", place_refusal([base_controller("#{NULL_IF}  include Gate\n")], [gate])
  guard = scan_concern("Guard", "  included do\n  #{NULL_IF}  end\n")
  assert_includes place_refusal([base_controller("  before_action :load\n  include Guard\n")], [guard]),
                  "app/controllers/concerns/guard.rb:5: protect_from_forgery"
end

test "where gen cannot tell the forgery check's place, it is refused" do
  far = scan_controller(NULL_IF, "PostsController", "Engine::BaseController")
  assert_includes place_refusal([far]), "what Engine::BaseController declares runs before it"
  assert_includes place_refusal([base_controller("  include Billing::Gate\n#{NULL_IF}")]), "what Billing::Gate declares"
  assert_equal "", place_refusal([base_controller("#{NULL_IF}  include Billing::Gate\n")])
  assert_includes place_refusal([base_controller("  before_action :load if ENABLED\n#{NULL_IF}")]), "before_action :load"
  maybe = "  before_action :load\n  skip_before_action :load if ENABLED\n#{NULL_IF}"
  assert_includes place_refusal([base_controller(maybe)]), "before_action :load"
  maybe = "  before_action :load\n#{NULL_IF}  protect_from_forgery with: :exception if ENABLED\n"
  assert_includes place_refusal([base_controller(maybe)]), "before_action :load"
  assert_includes place_refusal([base_controller("  before_action :load\n  protect_from_forgery(**OPTIONS)\n")]), "before_action :load"
  called = "  before_action :load\n  guard if: :a?\n  def self.guard(**o) = protect_from_forgery(with: :null_session, **o)\n"
  assert_includes place_refusal([base_controller(called)]), "4: protect_from_forgery"
  assert_equal "", place_refusal([base_controller(called.sub("guard if: :a?", "guard only: :show"))])
end

test "what the forgery check, rate_limit, helper and wrap_parameters do not support is refused with its line" do
  assert_equal "2: protect_from_forgery using: :header_only is not supported: with: takes :exception, :null_session or " \
               ":reset_session, and the token is kept in the session",
               refusal_of("  protect_from_forgery using: :header_only, with: :exception\n")
  assert_includes refusal_of("  protect_from_forgery with: Stamp\n"), "2: protect_from_forgery with: Stamp is not supported"
  assert_includes refusal_of("  protect_from_forgery store: :cookie\n"), "store: :cookie is not supported"
  assert_includes refusal_of("  skip_forgery_protection :all\n"), "2: skip_forgery_protection takes options only (got :all)"
  assert_equal "2: rate_limit store: Rails.cache is not supported: requests are counted in Cybertrain::Cache " \
               "(store: :cache, the default) or in the process (store: :memory)",
               refusal_of("  rate_limit to: 1, within: 60, store: Rails.cache\n")
  assert_includes refusal_of("  helper do\n    def x = 1\n  end\n"), "2: helper takes no block"
  assert_includes refusal_of("  helper(:posts) { 1 }\n"), "2: helper takes no block"
  assert_includes refusal_of("  wrap_parameters :post, include: %i[ title ]\n"), "2: a JSON body's keys are not nested"
  assert_includes refusal_of("  wrap_parameters(format: [:json])\n"), "2: a JSON body's keys are not nested"
  scan_controller("  helper :all\n  helper PostsHelper, :other\n  wrap_parameters false\n  wrap_parameters(false)\n" \
                  "  def x = helper.map { |h| h }\n  def y\n    helper { 1 }\n  end\n")
end

test "a class method whose default only: [] would skip nothing is refused, not read the other way" do
  old = "  def self.open_to_all(only: [], except: [])\n    skip_before_action :login, only: only, except: except\n  end\n"
  assert_equal "2: open_to_all skips for no action when only is its default [], as in Rails (up to CyberTrain 0.6 that was " \
               "every action); write only: nil for every action", refusal_of(old)
  assert_includes refusal_of("  def self.a(list = []) = skip_before_action(:login, only: list)\n"), "2: a skips for no action when list"
  assert_includes refusal_of("  def self.a(only: [])\n    allow_unauthenticated_access only: only\n  end\n"), "2: a skips"
  scan_controller("  def self.a(only: nil) = skip_before_action(:login, only: only)\n" \
                  "  def self.b(only: []) = before_action(:login, only: only)\n")
end

def new_refusal(info, infos, concerns = no_concerns)
  assert_raises("ArgumentError") { Cybertrain::Gen::ControllerValidation.check_new_action(info, infos, concerns) }
end

def opened_by_04(head, line)
  "  before_action :require_authentication\n\n  #{head}\n    #{line}\n  end\n"
end

test "the class method 0.4's authentication generator wrote is read with nil defaults, and named" do
  head = "def self.allow_unauthenticated_access(only: [], except: [])"
  line = "skip_before_action(:require_authentication, only: only, except: except)"
  written = opened_by_04(head, line)
  nils = scan_controller(written.sub("only: [], except: []", "only: nil, except: nil"))
  info = scan_controller(written)
  assert_equal nils.lift_text, info.lift_text
  assert info.lift_changed
  refute nils.lift_changed
  assert_equal decl_words(nils), decl_words(info)
  assert_equal ["warning: #{SCAN_FILE}:4: def self.allow_unauthenticated_access(only: [], except: []), as CyberTrain 0.4 " \
                "generated it, opened every action by default, and is still read so: write (only: nil, except: nil), " \
                "since only: [] on a skip is no action now"], Cybertrain::Gen::OldOpening.warnings([info])
  assert_equal [], Cybertrain::Gen::OldOpening.warnings([nils])
  # Spacing, parentheses and comments aside.
  [["def self.allow_unauthenticated_access only: [ ],  except: []", line],
   ["def self.allow_unauthenticated_access( only: [], except: [] ) # only: []", "#{line} # all"],
   [head, "skip_before_action :require_authentication, only: only,except: except"]].each do |name, body|
    assert_equal 1, Cybertrain::Gen::OldOpening.warnings([scan_controller(opened_by_04(name, body))]).size
  end
  # Beside a closure, whose method is written below.
  both = scan_controller("#{written}  before_action { head :ok }\n")
  assert_includes both.lift_text, "access(only: nil, except: nil)\n"
  assert_includes both.lift_text, "  def before_action_l7__posts_controller\n"
  assert_equal 1, Cybertrain::Gen::OldOpening.warnings([both]).size
end

test "a method that is not 0.4's word for word stays refused" do
  head = "def self.allow_unauthenticated_access(only: [], except: [])"
  line = "skip_before_action(:require_authentication, only: only, except: except)"
  [["def self.open_access(only: [], except: [])", line],
   ["def self.allow_unauthenticated_access(only: [])", "skip_before_action(:require_authentication, only: only)"],
   ["def self.allow_unauthenticated_access(only: [], except: nil)", line],
   ["def self.allow_unauthenticated_access(only: [], except: [], extra: 1)", line],
   [head, "skip_before_action(:login, only: only, except: except)"],
   [head, "skip_before_action(:require_authentication, :login, only: only, except: except)"],
   [head, "skip_before_action(:require_authentication, only: only, except: except, raise: false)"],
   [head, "skip_before_action(:require_authentication, only: only)"],
   [head, "skip_before_action(:require_authentication, only: only, except: except) if ENV[\"X\"]"],
   [head, "#{line}\n    skip_before_action(:login, raise: false)"],
   [head, "log(\"x\")\n    #{line}"]].each do |name, body|
    assert_includes refusal_of(opened_by_04(name, body)), "skips for no action when only is its default []"
  end
end

test "both spellings of the new action in one class are refused, and a forgery check of its own" do
  validate = Cybertrain::Gen::ControllerValidation
  both = scan_controller("  def new = 1\n\n  def new_action = 2\n")
  assert_equal "#{SCAN_FILE}:2: PostsController has the `new` action twice, def new and def new_action (line 4); keep one",
               new_refusal(both, [both])
  one = scan_controller("  def new = 1\n")
  assert_nil validate.check_new_action(one, [one], no_concerns)
  hidden = scan_controller("  def new_action = 1\n\n  private\n\n  def new = 2\n")
  assert_nil validate.check_new_action(hidden, [hidden], no_concerns)
  own = scan_controller("  private\n\n  def verify_authenticity_token = nil\n")
  assert_includes new_refusal(own, [own]), "4: def verify_authenticity_token: "
end

test "a concern's new and forgery methods are judged as the class's" do
  user = scan_controller("  include Form\n")
  both = scan_concern("Form", "  def new = 1\n\n  def new_action = 2\n")
  assert_equal "app/controllers/concerns/form.rb:4: Form has the `new` action twice, def new and def new_action (line 6); " \
               "keep one", new_refusal(user, [user], [both])
  check = scan_concern("Form", "  private\n\n  def verify_authenticity_token = nil\n")
  assert_includes new_refusal(user, [user], [check]), "app/controllers/concerns/form.rb:6: def verify_authenticity_token: "
end

test "a private new over a parent's action is refused: the route would still reach it" do
  parent = scan_controller("  def new = 1\n", "ApplicationController", "ActionController::Base")
  kid = scan_controller("  private\n\n  def new = 2\n")
  assert_includes new_refusal(kid, [parent, kid]), "#{SCAN_FILE}:4: def new is private here, but"
end

test "Rails' own methods of the forgery check are refused by name, with what to write" do
  handled = scan_controller("  private\n\n  def handle_unverified_request\n    reset_session\n  end\n")
  assert_equal "#{SCAN_FILE}:4: def handle_unverified_request: the framework checks the token itself and does not call this " \
               "method; write protect_from_forgery with: :null_session (or :reset_session), or " \
               "rescue_from ActionController::InvalidAuthenticityToken", new_refusal(handled, [handled])
  ["protect_against_forgery?", "verified_request?"].each do |name|
    info = scan_controller("  def #{name} = true\n")
    assert_equal "#{SCAN_FILE}:2: def #{name}: the framework checks the token itself and does not call this method; " \
                 "write skip_forgery_protection if: :name, or protect_from_forgery if: :name", new_refusal(info, [info])
  end
end

test "rescue_from &:name is refused" do
  assert_equal "2: rescue_from takes its handler as with: :name or as a block (got &:gone)",
               refusal_of("  rescue_from KeyError, &:gone\n")
  assert_includes refusal_of("  rescue_from(KeyError, &:gone)\n"), "2: rescue_from takes its handler"
  scan_controller("  rescue_from(KeyError) { |e| head :not_found if [e].any?(&:nil?) }\n")
end

test "a String of rescue_from that names no class gen can find is warned of" do
  info = scan_controller("  rescue_from \"Gone\", \"Billing::Declined\", KeyError, 'Lost', with: :a\n" \
                         "  rescue_from \"ActiveRecord::RecordNotFound\", with: :a\n" \
                         "  rescue_from \"ActionController::RoutingError\", \"KeyError\", \"::JSON::ParserError\", with: :a\n" \
                         "  rescue_from \"Cybertrain::RecordNotFound\", with: :a\n")
  gate = scan_concern("Gate", "  included do\n    rescue_from \"Nowhere\", with: :a\n  end\n")
  assert_equal ["warning: #{SCAN_FILE}:2: rescue_from \"Lost\": gen finds no class of this name in app/, lib/ or config/, so " \
                "the line may rescue nothing",
                "warning: #{SCAN_FILE}:3: rescue_from \"ActiveRecord::RecordNotFound\": gen finds no class of this name in " \
                "app/, lib/ or config/, so the line may rescue nothing; CyberTrain's is Cybertrain::RecordNotFound",
                "warning: app/controllers/concerns/gate.rb:5: rescue_from \"Nowhere\": gen finds no class of this name in " \
                "app/, lib/ or config/, so the line may rescue nothing"],
               Cybertrain::Gen::RescueNames.warnings([info], [gate], ["Billing::Declined", "PostsController::Gone"])
end

Cybertrain::Test.run!
