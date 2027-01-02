# The form objects of an application (docs/design.md D274): which classes gen
# finds, what it writes in gen/forms and gen/app.rb, and what it refuses.
require "cybertrain/test"
require "cybertrain/generator/runner"
require "tmpdir"
require "fileutils"

FORMS_FIXTURE = "test/fixtures/gen_forms"

# An application of these files.
def with_app(files)
  dir = Dir.mktmpdir("cybertrain-gen-forms")
  files.each do |path, source|
    FileUtils.mkdir_p(File.dirname("#{dir}/#{path}"))
    File.write("#{dir}/#{path}", source)
  end
  yield dir
  FileUtils.rm_rf(dir)
  nil
end

def forms_in(dir)
  Cybertrain::Gen::FormsEmitter.read_forms(dir, Cybertrain::Gen::FormScan.concerns(dir), Array.new(0) { "" })
end

# The names of the forms.
def found(files)
  out = Array.new(0) { "" }
  with_app(files) { |dir| forms_in(dir).each { |form| out << form.name } }
  out
end

# The file gen writes for the form `name`.
def emitted(files, name)
  out = ""
  with_app(files) do |dir|
    forms = forms_in(dir)
    forms.each { |form| out = Cybertrain::Gen::FormsEmitter.emit(form, forms) if form.name == name }
  end
  out
end

# What gen refuses in the files, without the directory; "" for nothing.
def refusal(files)
  text = ""
  with_app(files) do |dir|
    Cybertrain::Gen::FormScan.elsewhere(dir)
    forms_in(dir)
  rescue ArgumentError, Cybertrain::Gen::ModelScan::Error => e
    text = e.message.delete_prefix("#{dir}/")
  end
  text
end

# The refusal of a form with this body, whose first line is line 3.
def refused(body, marker = "Model")
  text = refusal({ "app/forms/signup.rb" => "class Signup\n  include ActiveModel::#{marker}\n#{body}end\n" })
  text.delete_prefix("app/forms/signup.rb:")
end

# gen/app.rb of the files.
def manifest(files)
  out = ""
  with_app(files) { |dir| out = Cybertrain::Gen::Manifest.emit_with_models(dir, Array.new(0) { "" }) }
  out
end

PLAIN = "class Tool\nend\n"
SIGNUP = "class Signup\n  include ActiveModel::Model\n  attr_accessor :email\nend\n"

test "the checked-in gen/ files match the emitter (fixture stale otherwise)" do
  Cybertrain::Gen::ValidatedRead.use_root(FORMS_FIXTURE)
  forms = forms_in(FORMS_FIXTURE)
  outputs = Cybertrain::Gen::FormsEmitter.outputs(FORMS_FIXTURE, forms)
  assert_equal Cybertrain::Gen::Manifest.rb_files(FORMS_FIXTURE, "gen/forms").map { |f| f + ".rb" },
               outputs.map { |pair| pair[0] }.sort
  outputs.each { |pair| assert_equal File.read("#{FORMS_FIXTURE}/#{pair[0]}"), pair[1] }
  assert_equal File.read("#{FORMS_FIXTURE}/gen/concerns.rb"), Cybertrain::Gen::Runner.concerns_source(FORMS_FIXTURE)
  concerns = Cybertrain::Gen::FormScan.concerns(FORMS_FIXTURE)
  sources = Cybertrain::Gen::LiftedFiles.sources(FORMS_FIXTURE, Array.new(0) { Cybertrain::Gen::ControllerInfo.new("", "") },
                                                 forms.map { |form| form.form_info }, concerns)
  copies = Cybertrain::Gen::LiftedFiles.copies_by_path(sources, concerns)
  assert_equal %w[gen/lifted/forms/fo_checkout.rb gen/lifted/forms/fo_listed.rb gen/lifted/models/fo_rules.rb], copies.keys.sort
  copies.each { |path, source| assert_equal File.read("#{FORMS_FIXTURE}/#{path}"), source }
end

test "a class with one of the modules is a form object, in app/models and app/forms" do
  ["Model", "API", "Validations", "Attributes", "Validations::Callbacks"].each do |marker|
    source = "class Signup\n  include ActiveModel::#{marker}\nend\n"
    assert_equal ["Signup"], found({ "app/models/signup.rb" => source })
    assert_equal ["Signup"], found({ "app/forms/signup.rb" => source })
  end
  assert_equal ["Signup"], found({ "app/forms/signup.rb" => "class Signup\n  include ::ActiveModel::Model, Comparable\nend\n" })
  assert_equal ["Form::Import"],
               found({ "app/models/form/import.rb" => "class Form::Import\n  include ActiveModel::Model\nend\n" })
  assert_equal ["Admin::Users::Signup"],
               found({ "app/forms/admin/users/signup.rb" =>
                       "module Admin\n  module Users\n    class Signup\n      include ActiveModel::Model\n    end\n  end\nend\n" })
  # A model has the modules already.
  assert_equal [], found({ "app/models/post.rb" => "class Post < ApplicationRecord\n  include ActiveModel::Model\nend\n" })
  # A comment, and a text.
  assert_equal [], found({ "app/models/tool.rb" => "# include ActiveModel::Model\nclass Tool\n  X = \"ActiveModel::Model\"\nend\n" })
end

test "a class under a form is one, and comes after it" do
  files = { "app/forms/a_signup.rb" => "class ASignup < Signup\n  validates :email, presence: true\nend\n",
            "app/forms/signup.rb" => SIGNUP }
  assert_equal %w[Signup ASignup], found(files)
  source = emitted(files, "ASignup")
  assert_includes source, "class ASignup < ::Signup\n"
  assert_includes source, "def model_names__sti = [\"Signup\", \"ASignup\"]"
  assert_includes source, "I18n.add_form__i18n([\"a_signup\", \"signup\"])"
  assert_includes emitted(files, "Signup"), "class Signup < Cybertrain::FormObject\n"
end

test "the scopes around a form are opened as the application opens them" do
  inner = "class Form::Import\n  include ActiveModel::Model\nend\n"
  assert_includes emitted({ "app/models/form/import.rb" => inner }, "Form::Import"), "module Form\n  class Import <"
  assert_includes emitted({ "app/models/form/import.rb" => inner, "app/models/form.rb" => "class Form\nend\n" }, "Form::Import"),
                  "class Form\n  class Import <"
end

test "gen/app.rb: the base, the generated files, the others of app/forms, the forms" do
  source = manifest({ "app/forms/signup.rb" => SIGNUP, "app/forms/tool.rb" => PLAIN, "app/models/m.rb" => PLAIN })
  order = ["require \"cybertrain/form_object\"\n", "require_relative \"forms/signup\"\n", "require_relative \"../app/models/m\"\n",
           "require_relative \"../app/forms/tool\"\n", "require_relative \"../app/forms/signup\"\n"]
  places = order.map { |line| source.index(line) || -1 }
  assert places.none?(-1), source
  assert_equal places.sort, places
end

test "app/forms without a form object stays as it was, and so does an application with its own ActiveModel" do
  source = manifest({ "app/forms/tool.rb" => PLAIN })
  refute source.include?("forms")
  refute source.include?("form_object")
  ["module ActiveModel\n  module Model\n  end\nend\n", "module ActiveModel::Model\nend\n", "ActiveModel::Model = Shim\n"].each do |own|
    files = { "app/forms/signup.rb" => SIGNUP, "lib/active_model.rb" => own }
    assert_equal [], found(files)
    refute manifest(files).include?("form")
  end
end

test "a form object in a folder that gen does not read" do
  [["app/services/signup.rb", { "app/controllers/a_controller.rb" => "require_relative \"../services/signup\"\n" }],
   ["app/helpers/signup.rb", { "app/models/m.rb" => PLAIN }]].each do |pair|
    text = refusal(pair[1].merge({ pair[0] => SIGNUP }))
    assert_includes text, "#{pair[0]}:2: gen makes a form object of a class with ActiveModel::Model in app/forms or app/models"
  end
  # Nothing loads it: a warning.
  with_app({ "app/services/signup.rb" => SIGNUP }) do |dir|
    warnings = Cybertrain::Gen::FormScan.elsewhere(dir)
    assert_equal 1, warnings.size
    assert_includes warnings[0].to_s, "app/services/signup.rb:2: "
  end
end

BELOW = "class Below < Signup\n  validates :email, presence: true\nend\n"

# What gen warns of.
def warned(files)
  out = Array.new(0) { "" }
  with_app(files) { |dir| Cybertrain::Gen::FormScan.elsewhere(dir).each { |line| out << line.delete_prefix("#{dir}/") } }
  out
end

test "a class below a form object in a folder that gen does not read" do
  form = { "app/forms/signup.rb" => SIGNUP }
  text = "gen makes a form object of a class below another one in app/forms or app/models alone"
  %w[app/jobs/below.rb app/helpers/below.rb app/controllers/below.rb db/seeds.rb lib/tasks/below.rake].each do |path|
    assert_includes refusal(form.merge({ path => BELOW })), "#{path}:1: #{text}, and the rules of Below would not run"
  end
  inner = "class XController < Cybertrain::Controller\n  class Inner < Signup\n    validates :email, presence: true\n  end\nend\n"
  assert_includes refusal(form.merge({ "app/controllers/x_controller.rb" => inner })), "app/controllers/x_controller.rb:2: #{text}"
  required = form.merge({ "app/services/below.rb" => BELOW, "config/app.rb" => "require_relative \"../app/services/below\"\n" })
  assert_includes refusal(required), "app/services/below.rb:1: #{text}"
  # Nothing that gen reads loads it: a warning, and so is a test's.
  %w[app/services/below.rb test/below_test.rb].each do |path|
    lines = warned(form.merge({ path => BELOW }))
    assert_equal 1, lines.size
    assert_includes lines[0].to_s, "#{path}:1: #{text}"
  end
  # Two steps below, through a class of the same folder.
  again = form.merge({ "app/services/below.rb" => BELOW, "app/services/lower.rb" => "class Lower < Below\nend\n" })
  assert_equal 2, warned(again).size
  # Another class of the name, and one that is no form's.
  others = { "app/jobs/a.rb" => "module Other\n  class Signup\n  end\n\n  class Below < Signup\n  end\nend\n",
             "app/jobs/b.rb" => "class Tool < Struct\nend\n" }
  assert_equal "", refusal(form.merge(others))
  assert_equal [], warned(form.merge(others))
end

test "Class.new of a form object" do
  form = { "app/forms/signup.rb" => SIGNUP }
  made = "class Tool\n  Quick = Class.new(Signup) do\n    validates :email, presence: true\n  end\nend\n"
  assert_includes refusal(form.merge({ "app/forms/tool.rb" => made })), "app/forms/tool.rb:2: gen makes no form object of Class.new(Signup)"
  assert_includes refusal(form.merge({ "app/jobs/tool.rb" => made })), "app/jobs/tool.rb:2: gen makes no form object of"
  assert_equal 1, warned(form.merge({ "app/services/tool.rb" => made })).size
  assert_equal "", refusal(form.merge({ "app/forms/tool.rb" => "class Tool\n  Gone = Class.new(StandardError)\nend\n" }))
  # The module's own class of that name.
  own = "module Admin\n  class Signup\n  end\n  Quick = Class.new(Signup)\n  Form = Class.new(::Signup)\nend\n"
  assert_includes refusal(form.merge({ "app/jobs/quick.rb" => own })), "app/jobs/quick.rb:5: gen makes no form object"
  assert_equal "", refusal(form.merge({ "app/jobs/quick.rb" => own.lines.reject { |l| l.include?("::") }.join }))
  assert_includes refusal(form.merge({ "app/jobs/quick.rb" => "module Admin\nend\nQuick = Class.new(Signup)\n" })), "quick.rb:3:"
end

test "the concerns of app/forms are read as those of app/models" do
  named = "module Named\n  extend ActiveSupport::Concern\n\n  included do\n    attr_accessor :nick\n" \
          "    validates :nick, presence: true\n  end\nend\n"
  files = { "app/forms/signup.rb" => SIGNUP.sub("  attr", "  include Named\n  attr"), "app/forms/concerns/named.rb" => named }
  assert_includes emitted(files, "Signup"), "when :nick then self.nick = value"
  with_app(files) do |dir|
    assert_includes Cybertrain::Gen::Runner.concerns_source(dir), "class Signup\n  # Named"
    assert_equal ["gen/concerns/forms/concerns/named.rb"], Cybertrain::Gen::Runner.concern_modules(dir).keys
  end
  source = manifest(files)
  assert_includes source, "require_relative \"concerns/forms/concerns/named\"\n"
  refute source.include?("../app/forms/concerns")
end

test "a form object in a module is loaded once" do
  inner = "module Form\n  class Import\n    include ActiveModel::Model\n  end\nend\n"
  %w[models forms].each do |folder|
    source = manifest({ "app/#{folder}/form/import.rb" => inner })
    assert_equal ["require_relative \"forms/form/import\"\n", "require_relative \"../app/#{folder}/form/import\"\n"],
                 source.lines.select { |line| line.include?("import") }
  end
end

test "gen leaves a file of gen/forms that it did not write" do
  with_app({ "app/models/tool.rb" => PLAIN, "gen/forms/mine.rb" => "# mine\n", "gen/forms/old.rb" => "# Generated by `spin run gen` from x\n",
             "config/routes.rb" => "Cybertrain::Routes.draw do\nend\n" }) do |dir|
    assert_equal 0, Cybertrain::Gen::Runner.run(dir, [])
    assert File.file?("#{dir}/gen/forms/mine.rb")
    refute File.exist?("#{dir}/gen/forms/old.rb")
  end
end

test "a whole run without a schema, its --check, and a form that is gone" do
  with_app({ "app/forms/signup.rb" => SIGNUP, "config/routes.rb" => "Cybertrain::Routes.draw do\nend\n" }) do |dir|
    assert_equal 0, Cybertrain::Gen::Runner.run(dir, [])
    assert File.file?("#{dir}/gen/forms/signup.rb")
    assert_equal 0, Cybertrain::Gen::Runner.run(dir, ["--check"])
    File.write("#{dir}/app/forms/signup.rb", SIGNUP.sub("email", "mail"))
    assert_equal 1, Cybertrain::Gen::Runner.run(dir, ["--check"])
    File.write("#{dir}/app/forms/signup.rb", PLAIN)
    assert_equal 0, Cybertrain::Gen::Runner.run(dir, [])
    refute File.exist?("#{dir}/gen/forms")
  end
end

test "refused: a macro that needs a table" do
  assert_equal "3: scope :recent needs a table, which a form object has not",
               refused("  scope :recent, -> { all }\n")
  assert_includes refused("  belongs_to :account\n"), "needs a table, which a form object has not; write attr_accessor :account"
  assert_includes refused("  has_many :posts\n"), "3: "
  assert_includes refused("  enum :status, %w[a b]\n"), "enum :status needs a table"
  assert_includes refused("  has_secure_password\n"), "has_secure_password needs a table"
  assert_includes refused("  has_one_attached :file\n"), "needs a table"
  assert_includes refused("  encrypts :name\n"), "encrypts :name needs a table"
  assert_includes refused("  attr_accessor :a\n  validates :a, uniqueness: true\n"), "4: uniqueness of :a needs a table"
  assert_includes refused("  attr_accessor :a\n  normalizes :a, with: ->(v) { v.strip }\n"), "normalizes is a model's"
  assert_includes refused("  before_save :x\n  def x = 1\n"), "before_save needs a table"
  assert_includes refused("  accepts_nested_attributes_for :posts\n"), "needs a table"
end

test "refused: a line whose module the class has not, and a module CyberTrain has not" do
  assert_includes refused("  attribute :a, :string\n"), "3: attribute needs include ActiveModel::Attributes in the class"
  assert_includes refused("  before_validation :x\n  def x = 1\n"),
                  "3: before_validation needs include ActiveModel::Validations::Callbacks in the class"
  assert_includes refused("  attr_accessor :a\n  validates :a, presence: true\n", "Attributes"), "4: a rule needs include ActiveModel::Model"
  assert_includes refused("  include ActiveModel::Dirty\n"), "3: ActiveModel::Dirty: CyberTrain does not have it"
  assert_includes refused("  extend ActiveModel::Naming\n"), "3: ActiveModel::Naming: a form object has it already"
end

test "refused: a name no method has" do
  assert_includes refused("  validates :mail, presence: true\n"),
                  "3: validates :mail: Signup has no attribute or method of this name; declare it with attr_accessor"
  assert_includes refused("  attr_accessor :a\n  validates :a, presence: true, if: :on?\n"), "if: / unless: :on? names no method"
  assert_includes refused("  validate :gone\n"), "validate :gone names no method of Signup"
  assert_includes refused("  include ActiveModel::Validations::Callbacks\n  before_validation :gone\n"),
                  "4: before_validation :gone names no method"
end

test "refused: names gen cannot read" do
  assert_equal "", refused("  KEYS = %i[a b].freeze\n  attr_accessor(*KEYS)\n  validates :a, presence: true\n")
  assert_equal "", refused("  MAP = {\n    a: [1, 2],\n    b: { c: 1 }\n  }.freeze\n\n  class Gone < StandardError; end\n\n" \
                           "  attr_accessor :a\n  validates :a, presence: true\n  %w[b c].each { |n|\n    n.size\n  }\n\n" \
                           "  validates :d, presence: true\n  def d = 1\n")
  assert_includes refused("  attr_accessor(*Other::KEYS)\n"), "3: gen cannot read the names of attr_accessor *Other::KEYS"
  assert_includes refused("  KEYS = OTHER.map(&:to_sym)\n  attr_accessor(*KEYS)\n"), "4: gen cannot read the names"
  assert_includes refused("  %w[a b].each do |n|\n    define_method(n) { 1 }\n  end\n"), "4: gen cannot read the names define_method gets"
end

test "the names of a block of another class, and what is taken away" do
  body = "  attr_accessor :a, :b, :c\n  Row = Struct.new(:l) do\n    def inner=(value)\n      self.l = value\n    end\n  end\n" \
         "  undef_method :a=\n  private :b=\n  def d=(value); @d = value; end; def e=(value); @e = value; end\n" \
         "  private def f=(value) = @f = value\n  public :f=\n"
  source = emitted({ "app/forms/signup.rb" => "class Signup\n  include ActiveModel::Model\n#{body}end\n" }, "Signup")
  written = source.scan(/then self\.(\w+) = value/).map { |found| found[0].to_s }
  assert_equal %w[c d e f], written.sort
end

test "a splat in an option stays, and its constant may hold anything" do
  body = "  MAX = 3\n  KINDS = %w[a b].freeze\n  attr_accessor :a\n  validates :a, length: { maximum: 2 *MAX }\n" \
         "  validates :a,\n            inclusion: { in: [*KINDS], message: \"none of *KINDS\" }\n"
  assert_equal "", refused(body)
  source = "class Signup\n  include ActiveModel::Model\n#{body}end\n"
  assert_equal source, Cybertrain::Gen::FormScan.with_names("app/forms/signup.rb", source)
  names = "  KEYS = %i[a b].freeze\n  attr_accessor(\n    *KEYS, :c # *KEYS\n  )\n  validates *KEYS, :c, inclusion: { in: [*KEYS] }\n"
  assert_equal "  KEYS = %i[a b].freeze\n  attr_accessor(\n    :a, :b, :c # *KEYS\n  )\n" \
               "  validates :a, :b, :c, inclusion: { in: [*KEYS] }\n",
               Cybertrain::Gen::FormScan.with_names("app/forms/signup.rb", names)
end

test "refused: attr_accessor in a block of one line" do
  assert_includes refused("  KEYS = %i[a b].freeze\n  KEYS.each { |key| attr_accessor key }\n"),
                  "4: gen cannot read the names attr_accessor gets here"
end

test "refused: a method or a variable of the validations, and an initialize without super" do
  assert_includes refused("  attr_reader :errors\n"), "3: errors belongs to the validations"
  assert_includes refused("  def initialize\n    @errors = []\n  end\n"), "4: a form object keeps its validation in this variable"
  assert_includes refused("  def self.model_name\n    1\n  end\n"), "3: a form object is named after its class"
  assert_includes refused("  class << self\n    def model_name = ActiveModel::Name.new(self, nil, \"User\")\n  end\n"),
                  "4: a form object is named after its class"
  assert_includes refused("  class << self\n    def i18n_scope\n      :activerecord\n    end\n  end\n"),
                  "4: the texts of a form object are under activemodel; leave i18n_scope out"
  assert_includes refused("  def run_validations!\n    super\n  end\n"), "3: run_validations! belongs to the validations"
  %w[read_attribute_for_validation(name) read_attribute(name) write_attribute(name,\ value)].each do |head|
    assert_includes refused("  def #{head}\n    1\n  end\n"), "3: #{head[0, head.index("(").to_i]} belongs to the validations"
  end
  assert_includes refused("  include ActiveModel::Attributes\n  attribute :a, :string\n  def initialize(a)\n    self.a = a\n  end\n"),
                  "5: initialize has to call super first"
end

test "a class in the body of a form has names of its own" do
  row = "    attr_reader :errors\n    def initialize\n      @errors = []\n    end\n    def self.model_name = \"Row\"\n" \
        "    class << self\n      def i18n_scope = :rows\n    end\n"
  struct = "    def errors\n      @errors ||= []\n    end\n    def self.model_name = \"Row\"\n"
  ["  class Row\n#{row}  end\n", "  Row = Struct.new(:l) do\n#{struct}  end\n", "  Row = Struct.new(:l) {\n#{struct}  }\n",
   "  Row = Struct.new(\n    :l\n  ) do\n#{struct}  end\n", "  class Row; def x; @errors = 1; end; end\n",
   "  Row = Struct.new(:l) { def x = @errors = 1 }\n",
   "  module Rows\n    def self.model_name = 1\n  end\n"].each do |inner|
    assert_equal "", refused(inner)
    after = inner.lines.size + 3
    assert_includes refused("#{inner}  attr_reader :errors\n"), "#{after}: errors belongs to the validations"
    assert_includes refused("#{inner}  def a\n    @errors = []\n  end\n"), "#{after + 1}: a form object keeps its validation"
    assert_includes refused("#{inner}  def self.model_name = 1\n"), "#{after}: a form object is named after its class"
  end
  attribute = "  include ActiveModel::Attributes\n  attribute :a\n"
  inner = "  class Row\n    def initialize\n      @a = 1\n    end\n  end\n"
  assert_equal "", refused(attribute + inner)
  assert_includes refused("#{attribute}#{inner.sub("@a = 1", "super")}  def initialize\n    @b = 1\n  end\n"),
                  "10: initialize has to call super first"
  assert_equal "", refused("#{attribute}#{inner}  def initialize(*)\n    super\n  end\n")
  assert_equal "", refused("#{attribute}#{inner}  private def initialize(*)\n    super\n  end\n")
  naming = "module Naming\n  extend ActiveSupport::Concern\n  class_methods do\n    def model_name = 1\n  end\nend\n"
  assert_includes refusal({ "app/forms/concerns/naming.rb" => naming,
                            "app/forms/signup.rb" => "class Signup\n  include ActiveModel::Model\n  include Naming\nend\n" }),
                  "app/forms/signup.rb:1: a form object is named after its class"
end

test "refused: a type and a name of attribute" do
  assert_includes refused("  include ActiveModel::Attributes\n  attribute :a, :json\n"), "a form object has no type :json, as in Rails"
  assert_includes refused("  include ActiveModel::Attributes\n  attribute :errors\n"), "is a method of every form object"
  assert_includes refused("  include ActiveModel::Attributes\n  attribute :a\n  attribute :a\n"), "4: attribute :a is declared twice"
end

test "refused: a file with two forms, a superclass that is none, one class in two folders" do
  two = "#{SIGNUP}class Other\n  include ActiveModel::Model\nend\n"
  assert_includes refusal({ "app/forms/signup.rb" => two }), "5: gen reads one form object a file"
  nested = "class Admin\n  class Signup\n    include ActiveModel::Model\n  end\nend\n"
  assert_equal "app/models/admin/signup.rb:2: gen reads no form object in the body of another class; write class " \
               "Admin::Signup outside of it, as the file's one class", refusal({ "app/models/admin/signup.rb" => nested })
  under = "class Signup < Tool\n  include ActiveModel::Model\nend\n"
  assert_includes refusal({ "app/forms/signup.rb" => under, "app/models/tool.rb" => PLAIN }), "Tool is none"
  assert_equal "app/forms/signup.rb:1: Signup is a form object of app/models/signup.rb already; keep one of them",
               refusal({ "app/forms/signup.rb" => SIGNUP, "app/models/signup.rb" => SIGNUP })
end

Cybertrain::Test.run!
