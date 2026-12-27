require "tmpdir"
require "fileutils"
require "cybertrain/test"
require "cybertrain/generator/source_view"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/mailer_scan"
require "cybertrain/generator/helper_scan"
require "cybertrain/generator/component_scan"
require "cybertrain/generator/current_scan"
require "cybertrain/generator/mailbox_scan"
require_relative "support/file_tree"

# The declaration grammar of docs/guide/how-it-works.md ("What the generator
# reads", docs/design.md D190), scanner by scanner: what is read, what is
# plain Ruby and left alone, and what is refused with its file and line
# where the scan would once have passed over it in silence.
DECLARATIONS_TMP = Dir.mktmpdir("cybertrain-gen-declarations")

at_exit { FileTree.remove(DECLARATIONS_TMP) }

def declared_controller(body)
  source = "class PostsController < ApplicationController\n#{body}\nend\n"
  Cybertrain::Gen::ControllerScan.scan_source("app/controllers/posts_controller.rb", source)
end

# The instance variables of a method whose body is `code`.
def declared_ivars(code)
  info = declared_controller("  def show\n    #{code}\n  end")
  info.nil? ? Array.new(0) { "" } : info.ivars
end

# The message the scan of a controller with `body` stops with, without its
# "app/controllers/posts_controller.rb:".
def controller_refusal(body)
  msg = ""
  begin
    declared_controller(body)
  rescue ArgumentError => e
    msg = e.message
  end
  msg.delete_prefix("app/controllers/posts_controller.rb:")
end

def declared_model(body)
  Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", "class Post < ApplicationRecord\n#{body}\nend\n")
end

def source_refusal(source)
  msg = ""
  begin
    Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", source)
  rescue Cybertrain::Gen::ModelScan::Error => e
    msg = e.message
  end
  msg.delete_prefix("app/models/post.rb:")
end

def model_refusal(body) = source_refusal("class Post < ApplicationRecord\n#{body}\nend\n")

# A directory under DECLARATIONS_TMP holding one file.
def declared_tree(rel, source)
  root = Dir.mktmpdir("app", DECLARATIONS_TMP)
  path = File.join(root, rel)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, source)
  root
end

ONLY_AT_START = "only at the start of a line of its own in the class body"

test "an assignment inside a string, a regexp, a heredoc or a comment is no assignment" do
  assert_equal [], declared_ivars("log \"@x = 1\"")
  assert_equal [], declared_ivars("log '@x = 1', %q(@y = 2)")
  assert_equal [], declared_ivars("ok = line =~ /@x = 1/")
  assert_equal [], declared_ivars("ok = 1 # @x = 1")
  assert_equal [], declared_ivars("sql = <<~SQL\n      @x = 1\n    SQL")
  assert_equal [], declared_ivars("ok = 1\n=begin\n@x = 1\n=end")
  assert_equal ["x"], declared_ivars("log \"\#{@x = 1}\"")
end

test "every target of a multiple assignment is read, nested, split over lines or behind a keyword" do
  assert_equal ["a", "b", "c"], declared_ivars("@a, (@b, @c) = list")
  assert_equal ["a", "b", "c", "d"], declared_ivars("(@a, (@b, *@c)), @d = list")
  assert_equal ["a", "b"], declared_ivars("@a,\n      @b = 1, 2")
  assert_equal ["a", "b"], declared_ivars("tap { @a, @b = 1, 2 }")
  assert_equal ["a", "b"], declared_ivars("list.each { |v| @a, @b = v }")
  assert_equal ["a", "b"], declared_ivars("if ready then @a, @b = 1, 2 end")
  assert_equal ["a", "b"], declared_ivars("if (@a, @b = pair)\n    end")
  assert_equal ["a"], declared_ivars("@a, b.c, h[:d] = list")
  assert_equal ["a"], declared_ivars("@a, = list")
  assert_equal ["rest"], declared_ivars("*@rest = list")
  assert_equal ["error"], declared_ivars("load\n  rescue Gone => @error\n    1")
end

test "a variable an assignment only reads is not one it assigns" do
  assert_equal ["b"], declared_ivars("foo(@a, @b = 1)")
  assert_equal ["b"], declared_ivars("foo @a, @b = 1")
  assert_equal ["b"], declared_ivars("x = @a, @b = 1, 2")
  assert_equal ["b"], declared_ivars("x = [@a, @b = 1]")
  assert_equal [], declared_ivars("foo(@a, b = 1)")
  assert_equal [], declared_ivars("@a.b = 1; @c[@d] = 2; h = { @e => 1 }; @f == 1; @g != 2; @h <= 3; @i >= 4; @@j = 5")
  assert_equal ["a", "b", "c", "d"], declared_ivars("@a ||= 1; @b <<= 2; @c **= 3; @d %= 4")
end

test "a controller's declaration may run over several lines and carry a comment" do
  info = declared_controller("  before_action :a, # first\n                only: [:show]\n" \
                             "  rescue_from Gone,\n              with: :gone\n" \
                             "  helper_method :b,\n                :c\n" \
                             "  layout \"admin\",\n         only: :show\n" \
                             "  rescue_from Lost, :with => :lost")
  assert_equal ["a", "gone", "lost"], info.callbacks
  assert_equal ["b", "c"], info.helper_methods
  assert_equal ["show"], info.layouts[0].layout_only
end

test "a controller's declaration gen cannot read is refused with its line" do
  callback = "before_action takes a method's name as a Symbol, or a block: before_action :name, only: [:show]"
  assert_equal "2: #{callback}", controller_refusal("  before_action \"a\"")
  assert_equal "3: #{callback}", controller_refusal("\n  before_action(*NAMES)")
  assert_equal "2: #{callback}", controller_refusal("  before_action %i[a b]")
  assert_equal "2: #{callback}", controller_refusal("  before_action :a, \"b\"")
  assert_equal "2: rescue_from takes a class and a method's name as a Symbol, or a block: rescue_from Klass, with: :name",
               controller_refusal("  rescue_from Gone, with: \"gone\"")
  assert_equal "2: helper_method takes the methods' names as Symbols: helper_method :name, :other",
               controller_refusal("  helper_method \"a\"")
  assert_includes controller_refusal("  layout admin_layout"), "2: layout takes a name"
  assert_equal "2: gen reads before_action #{ONLY_AT_START}", controller_refusal("  before_action :a; before_action :b")
  assert_equal "2: gen reads before_action #{ONLY_AT_START}", controller_refusal("  %i[a b].each { |n| before_action n }")
end

test "a declaration the indentation puts elsewhere is refused with its line" do
  assert_includes controller_refusal("def show\n  1\nend\n  helper_method :a"),
                  "5: gen reads helper_method in a class body only, and reads this line as outside one"
  assert_includes controller_refusal("  def show\n    1\n   end\n  layout \"a\""),
                  "5: gen reads this layout as part of the method or class above it"
end

test "one controller a file: another that needs gen is refused, a plain class is not" do
  file = "app/controllers/posts_controller.rb"
  both = "class PostsController < A\nend\n\nclass TagsController < ApplicationController\n  def show\n    @tag = 1\n  end\nend\n"
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::ControllerScan.scan_source(file, both) }
  assert_equal "#{file}:4: gen reads one controller a file; move TagsController to a file named after it", msg
  plain = "class Gone < StandardError\n  def initialize\n    @code = 1\n  end\nend\nclass PostsController < A\n  helper_method :b\nend\n"
  assert_equal ["b"], Cybertrain::Gen::ControllerScan.scan_source(file, plain).helper_methods
  one_line = "class PostsController < A; helper_method :b; end\n"
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::ControllerScan.scan_source(file, one_line) }
  assert_equal "#{file}:1: gen reads helper_method #{ONLY_AT_START}", msg
end

test "class X < ::Y names the top-level class" do
  source = "module Admin\n  class ApplicationController < ::ApplicationController\n    before_action :a\n  end\nend\n"
  info = Cybertrain::Gen::ControllerScan.scan_source("app/controllers/admin/application_controller.rb", source)
  Cybertrain::Gen::ControllerScan.resolve_superclasses([info])
  assert_equal "Admin::ApplicationController", info.class_name
  assert_equal "ApplicationController", info.superclass_name
end

test "Ruby that only looks like a controller's declaration passes" do
  body = <<~'RUBY'
    NOTE = "before_action \"x\"; layout nil"
    HELP = <<~TEXT
    COLUMN 0 end
      helper_method "x"
    TEXT
    LAYOUTS = { layout: 1 }
    include Comparable if RUBY_VERSION
    before_action only: [:show] do |c|
      c.load
    end
    before_action { |c| c.load }
    before_action :gate, **OPTIONS
    rescue_from(Gone) { |c, e| c.head :gone }
    private def viewer = 1
    helper_method :viewer
    def self.gated(names)
      before_action :gate, only: names
    end
    def show
      layout = 1
      layout ||= 2
      half = total /2
      sum = list.reduce(:/)
      rows <<ROW
      @done = half + sum
    end
  RUBY
  indented = body.lines.map { |l| l == "COLUMN 0 end\n" ? "end\n" : "  #{l}" }.join
  info = declared_controller(indented)
  assert_equal ["before_action_l9__posts_controller", "before_action_l12__posts_controller", "gate",
                "rescue_from_l14__posts_controller"], info.callbacks
  assert_equal ["viewer"], info.helper_methods
  assert_equal ["done"], info.ivars
  assert_equal 0, info.layouts.size
end

test "a literal that never closes is refused where it opens" do
  assert_equal "2: the heredoc <<~SQL is not closed; gen cannot read the declarations after it",
               controller_refusal("  A = <<~SQL\n    x")
  assert_equal "3: =begin is not closed; gen cannot read the declarations after it", controller_refusal("\n=begin\n")
end

test "a concern's include is read in one form; another is refused when it names a concern" do
  gate = "module Gate\n  extend ActiveSupport::Concern\n  included do\n    before_action :gate\n  end\nend\n"
  root = declared_tree("app/controllers/concerns/gate.rb", gate)
  path = "#{root}/app/controllers/posts_controller.rb"
  Cybertrain::Gen::ControllerScan.use_root(root)
  ["include(Gate)", "include ::Gate", "include Gate if ENV[\"GATE\"]", "include Comparable,\n          Gate"].each do |line|
    File.write(path, "class PostsController < ApplicationController\n  #{line}\nend\n")
    msg = assert_raises("ArgumentError") { Cybertrain::Gen::ControllerScan.scan_dir("#{root}/app/controllers") }
    assert_includes msg, "app/controllers/posts_controller.rb:2: include"
    assert_includes msg, "gen reads the include of a concern (Gate) only as `include Name` or `include Name, Other`"
  end
  File.write(path, "class PostsController < ApplicationController\n  include(Comparable)\n  include Gate # the gate\nend\n")
  assert_equal ["Gate"], Cybertrain::Gen::ControllerScan.scan_dir("#{root}/app/controllers")[0].includes
end

def declared_concern(source)
  Cybertrain::Gen::ConcernScan.scan_source("app/controllers/concerns/gate.rb", source)
end

test "a concern's blocks are read in one form; the others are refused" do
  own_lines = "write the block as `included do`, its body on the lines below and `end` on a line of its own at the " \
              "indentation of `included`"
  { "included { before_action :a }" => own_lines, "included do; before_action :a; end" => own_lines,
    "prepended do" => "a concern's prepended block is not supported" }.each do |line, why|
    msg = assert_raises("ArgumentError") { declared_concern("module Gate\n  #{line}\n  end\nend\n") }
    assert_equal "app/controllers/concerns/gate.rb:2: #{why}", msg
  end
  methods = "module Gate\n  extend ActiveSupport::Concern\n  module ClassMethods\n    def a = 1\n  end\nend\n"
  msg = assert_raises("ArgumentError") { declared_concern(methods) }
  assert_equal "app/controllers/concerns/gate.rb:3: gen does not read a concern's module ClassMethods; write its " \
               "methods in class_methods do ... end", msg
  text = "module Gate\n  included do\n    helper_method \"a\"\n  end\nend\n"
  assert_includes assert_raises("ArgumentError") { declared_concern(text) }, "gate.rb:3: helper_method takes"
end

test "a concern's blocks keep their text, comments and heredocs included; a class method's callback is read" do
  body = "    NOTE = <<~TEXT\n  end\n    TEXT\n    before_action :a # first\n"
  info = declared_concern("module Gate\n  included do\n#{body}  end\n\n  class_methods do\n    def gated(names)\n" \
                          "      before_action :gate, only: names\n    end\n  end\n\n  def gate\n" \
                          "    @a, (@b, @c) = \"@d = 1\"\n  end\nend\n")
  assert_equal body, info.included_body.join
  assert_equal ["a", "gate"], info.concern_callbacks
  assert_equal ["a", "b", "c"], info.concern_ivars
end

test "a model's macro gen cannot read is refused with its line and its spelling" do
  { "scope \"recent\", -> { limit(1) }" => "gen cannot read this scope; write it as scope :name, ->(args) { ... }",
    "has_many \"comments\"" => "gen cannot read this has_many; write it as has_many :name, option: value",
    "belongs_to(\n    :blog)" => "gen cannot read this belongs_to; write it as belongs_to :name, option: value",
    "validate \"check\"" => "gen cannot read this validate; write it as validate :method",
    "self.has_one :cover" => "gen cannot read this has_one; write it as has_one :name, option: value",
    "%w[a b].each { |n| scope n, -> { limit(1) } }" => "gen reads scope #{ONLY_AT_START}",
    "validates :a, presence: true; validates :b, presence: true" => "gen reads validates #{ONLY_AT_START}",
    "validates(*NAMES, acceptance: true)" => "gen needs the attributes of acceptance: by name; write them as Symbols: " \
                                             "validates :name, :other, acceptance: true" }.each do |line, why|
    assert_equal "2: #{why}", model_refusal("  #{line}")
  end
  assert_includes model_refusal("  def x\n    1\n    end\n  has_many :comments"), "5: gen reads this has_many as part of"
  assert_includes model_refusal("def x\n  1\nend\n  has_many :comments"), "5: gen reads has_many in a class body only"
end

test "a validates call is read whatever its literals hold" do
  info = declared_model("  validates :slug, format: { with: /[\"'({,]/ }, uniqueness: true, if: :named?\n" \
                        "  validates(\n    :title, # shown\n    confirmation: true)\n" \
                        "  validates(*NAMES, presence: true, unless: :draft?)\n  has_many :comments")
  assert_equal ["slug"], info.unique_columns
  assert_equal ["named?", "draft?"], info.condition_methods
  assert_equal ["title_confirmation"], info.virtual_attributes
  assert_equal ["comments"], info.associations.map { |a| a.name }
end

test "a model file's model is the class named after it; another model with declarations is refused" do
  source = "class PostError < StandardError; end\nclass Post < ApplicationRecord\n  has_many :comments\nend\n"
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", source)
  assert_equal "Post", info.class_name
  assert_equal 1, info.associations.size
  other = "class Post < ApplicationRecord\nend\nclass Tag < ApplicationRecord\n  scope :a, -> { limit(1) }\nend\n"
  assert_equal "3: gen reads one model a file; move Tag to a file named after it in app/models", source_refusal(other)
  assert_equal "", source_refusal(other.sub("  scope :a, -> { limit(1) }\n", "  def a = 1\n"))
  root = declared_tree("app/models/admin/post.rb", "class Admin::Post < ApplicationRecord\n  has_many :comments\nend\n")
  msg = assert_raises("ModelScan::Error") { Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models") }
  assert_equal "#{root}/app/models/admin/post.rb:1: gen reads the models of app/models/*.rb, not of its directories; " \
               "move Admin::Post to app/models", msg
end

test "Ruby that only looks like a model's macro passes" do
  info = declared_model(<<~'RUBY'.lines.map { |l| "  #{l}" }.join)
    MACROS = %w[scope has_many]
    NOTE = <<~TEXT
      has_many "comments"
    TEXT
    before_save { |record| record.title = record.title.strip }
    validates_each(:a) { |record, attr, value| record.errors.add(attr, "x") if value.nil? }
    def validate(value) = value
    def scope
      scope = Post.all
      scope.limit(1)
      attribute "x"
    end
    private def secret = 1
    public def shown = 2
  RUBY
  assert_equal ["scope", "shown"], info.view_methods
  assert_includes info.defined_methods, "secret"
  assert_equal 0, info.associations.size
end

test "jobs and mailers: a macro behind a statement, on a class line or below a crooked end is refused" do
  job = "class XJob < Cybertrain::Job::Base"
  { "#{job}; retry_on KeyError; def perform(a) = 1; end\n" => "x_job.rb:1: gen reads retry_on #{ONLY_AT_START}",
    "#{job}\n  def perform(a) = 1; retry_on KeyError\nend\n" => "x_job.rb:2: gen reads retry_on #{ONLY_AT_START}",
    "#{job}\n  def perform(a)\n    1\n   end\n  retry_on KeyError\nend\n" => "x_job.rb:5: gen reads this retry_on as part of",
    "#{job}\ndef perform(a)\n  1\nend\n  retry_on KeyError\nend\n" => "x_job.rb:5: gen reads retry_on in a class body only" }.each do |source, why|
    root = declared_tree("app/jobs/x_job.rb", source)
    assert_includes assert_raises("JobScan::Error") { Cybertrain::Gen::JobScan.scan_dir("#{root}/app/jobs") }, why
  end
  mailer = "class XMailer < Cybertrain::Mailer::Base"
  { "#{mailer}\n  default from: \"a@example.com\"; layout \"m\"\nend\n" => "x_mailer.rb:2: gen reads layout #{ONLY_AT_START}",
    "#{mailer}\n  def a\n    1\n   end\n  layout \"m\"\nend\n" => "x_mailer.rb:5: gen reads this layout as part of" }.each do |source, why|
    root = declared_tree("app/mailers/x_mailer.rb", source)
    assert_includes assert_raises("MailerScan::Error") { Cybertrain::Gen::MailerScan.scan_dir("#{root}/app/mailers") }, why
  end
  root = declared_tree("app/mailers/x_mailer.rb",
                       "#{mailer}\n=begin\n  layout \"old\"\n=end\n  def a\n    @a, (@b, @c) = \"@d = 1\"\n  end\nend\n")
  info = Cybertrain::Gen::MailerScan.scan_dir("#{root}/app/mailers")[0]
  assert_equal ["a", "b", "c"], info.mailer_ivars
  assert_equal false, info.mailer_layout_declared
end

def declared_helpers(source)
  Cybertrain::Gen::HelperScan.scan_source("app/helpers/x_helper.rb", source)[0].defs.map { |d| d.name }
end

test "helpers: public def is one, a heredoc's text is none, a def out of sight is refused" do
  assert_equal ["a", "b"], declared_helpers("module XHelper\n  T = <<~X\n  def old\nend\n  X\n  public def a = 1\n" \
                                            "  private def c = 3\n  def b = 2 # two\nend\n")
  start = "gen reads a helper only when its def starts a line of its own"
  { "module XHelper; def a = 1; end\n" => "1: #{start}", "module XHelper\n  def a = 1; def b = 2\nend\n" => "2: #{start}",
    "module XHelper\n  def a\n    1\n   end\n  def b = 2\nend\n" => "5: gen reads this def as part of" }.each do |source, why|
    assert_includes assert_raises("HelperScan::Error") { declared_helpers(source) }, "app/helpers/x_helper.rb:#{why}"
  end
end

test "components, Current and mailboxes read the same lines" do
  source = "class XComponent < Cybertrain::Component\n  def initialize(a:)\n    @a, (@b, @c) = a, \"@d = 1\"\n  end\n\n" \
           "  private def hidden = 1\nend\n"
  info = Cybertrain::Gen::ComponentScan.scan_source("app/components/x_component.rb", "x_component.rb", source)
  assert_equal ["a", "b", "c"], info.ivars
  assert_equal [], info.view_methods
  helper = "class Gone < StandardError\n  def code = 1\nend\n"
  info = Cybertrain::Gen::ComponentScan.scan_source("app/components/x_component.rb", "x_component.rb", helper + source)
  assert_equal "XComponent", info.class_name
  assert_equal [], info.view_methods
  second = source + "class YComponent < Cybertrain::Component; end\n"
  msg = assert_raises("ComponentScan::Error") do
    Cybertrain::Gen::ComponentScan.scan_source("app/components/x_component.rb", "x_component.rb", second)
  end
  assert_equal "app/components/x_component.rb:8: gen reads one component a file; move YComponent to a file named " \
               "after it, beside its template", msg
  current = "class Current < Cybertrain::CurrentAttributes\n  attribute :user, # who\n            :account\nend\n"
  assert_equal ["user", "account"], Cybertrain::Gen::CurrentScan.scan_source("app/models/current.rb", current).current_names
  boxes = Array.new(0) { Cybertrain::Gen::MailboxInfo.new("", "", "") }
  Cybertrain::Gen::MailboxScan.scan_file("app/mailboxes/application_mailbox.rb",
                                         "class ApplicationMailbox < Cybertrain::Mailbox::Base\n  routing(all: :inbox)\nend\n", boxes)
  assert_equal "inbox", boxes[0].routes[0].route_mailbox
  msg = assert_raises("MailboxScan::Error") do
    Cybertrain::Gen::MailboxScan.scan_file("app/mailboxes/application_mailbox.rb",
                                           "class ApplicationMailbox < Cybertrain::Mailbox::Base\n    routing all: :inbox\nend\n", boxes)
  end
  assert_equal "app/mailboxes/application_mailbox.rb:2: gen reads routing only in the body of a top-level class, " \
               "indented by two spaces", msg
end

Cybertrain::Test.run!
