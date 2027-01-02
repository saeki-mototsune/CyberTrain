require "cybertrain/test"
require "cybertrain/cli/port/scan/leftovers"
require "cybertrain/cli/port/scan/models"
require "cybertrain/cli/port/scan/ruby"
require "cybertrain/cli/port/scan/services"
require "cybertrain/generator"
require "cybertrain/generator/runner"
require "cybertrain/migration/rails"
require "cybertrain/schema"
require_relative "support/port_marks"

# The report of `cybertrain port` and gen on the same declarations: a form that
# gen reads is not reported, and one it refuses is, under a rule that says what
# to write.
module Agreement
  # Each line is a declaration of a model, with the rule it falls under after
  # `#>` when gen refuses it; `\n` begins a new line.
  FORMS = <<~'RUBY'.lines(chomp: true).freeze
    before_save :tidy
    before_save :tidy, :stamp, if: :draft?, prepend: true
    before_save -> { self.title = "a" }
    before_save { self.title = "a" }
    before_save { @seen = 1 }
    after_commit :tidy, on: %i[create update], if: [:a, :b]
    after_save :tidy, unless: proc { |post| post.draft? }
    around_save :tidy
    after_initialize :tidy
    after_validation :tidy, on: :create
    after_touch { it.tidy }
    skip_callback :save, :before, :tidy
    before_save :tidy, on: :create #> models.declaration_form
    before_save *HOOKS #> models.declaration_form
    after_save :tidy, if: "draft?" #> models.declaration_form
    validates :a, presence: true, if: -> { draft? }
    validates :a, presence: true, unless: ->(post) { post.draft? }
    validates :a, inclusion: { in: -> { LIST } }
    validates :a, inclusion: { in: :allowed }
    validates :a, length: { maximum: :most }
    validates_presence_of :a, :b
    validates_uniqueness_of :a, scope: :b
    validates_each(:a) { |record, name, value| record.errors.add(name, "x") if value }
    validates_with TitleValidator, words: 1
    validate { errors.add(:a, "x") }
    validates :a, presence: true, if: "draft?" #> models.validation_lambda
    validates :a, uniqueness: { conditions: -> { where(b: 1) } } #> models.validation_lambda
    validates :a, length: { in: -> { 1..2 } } #> models.validation_lambda
    scope :a, -> { where(b: 1) }
    scope :a, lambda { |x, limit: 3| where(b: x).limit(limit) }
    scope :a, -> x { x ? where(b: x) : all }
    scope :a, -> { count }
    scope :a, all #> models.scope_shape
    scope :preloaded, -> { all } #> models.scope_name
    enum :a, { b: 0, c: 1 }, validate: true, default: :b
    enum :a, %w[b c].index_by(&:itself), prefix: true
    enum a: [:b, :c]
    enum :a, b: 0, c: 1
    enum :a, KINDS #> models.enum_values
    enum :a, { b: 0 }, default: -> { "b" } #> models.enum_values
    normalizes :a, with: -> { it.strip }
    normalizes :a, with: :strip.to_proc
    normalizes :a, with: [:strip] #> models.declaration_form
    attribute :a
    attribute :a, :json, default: -> { {} }
    attribute :a, :point #> models.attribute
    attribute :a, :string, array: true #> models.attribute
    store_accessor :a, :b, prefix: true
    store_accessor :a, *KEYS #> models.declaration_form
    alias_attribute :a, :b
    attr_readonly :a
    with_options presence: true do\n    validates :a\n  end
    has_secure_password :pin, validations: false
    has_secure_password reset_token: { expires_in: 60 } #> models.secure_password
    has_many(:comments, dependent: :destroy)
    has_many :comments, dependent: :restrict_with_error
    has_many :comments, dependent: nil, strict_loading: false
    has_many :comments, dependent: :destroy_async #> models.association_async
    has_many :comments, dependent: :delete #> models.association_option
    has_many :comments, dependent: "destroy" #> models.association_option
    has_many :comments, inverse_of: :post, primary_key: :slug, autosave: true, validate: false
    has_many :comments, inverse_of: false
    has_many :comments, strict_loading: true #> models.association_option
    has_many :comments, before_add: :tidy #> models.association_option
    has_many :comments, extend: Tidying #> models.association_option
    has_many :comments, foreign_key: KEY #> models.association_option
    has_many :comments, source: :user #> models.association_option
    has_many :readers, through: :comments, class_name: "User"
    has_many :readers, through: :comments, source: :author, source_type: "User"
    has_many :readers, through: :comments, source_type: "Blog::User"
    has_many :readers, through: :comments, foreign_key: :reader_id #> models.association_option
    has_many :readers, -> { distinct }, through: :comments, dependent: :restrict_with_exception
    has_one :reader, through: :comments, inverse_of: :posts #> models.association_option
    has_one :cover, as: :imageable, foreign_type: :imageable_kind, dependent: :delete
    has_one :cover, touch: true #> models.association_option
    has_one :cover, foreign_type: :imageable_kind #> models.association_option
    has_and_belongs_to_many :tags
    has_and_belongs_to_many :tags, -> { order(:name) }, join_table: :labels, association_foreign_key: "label_id"
    has_and_belongs_to_many :tags, class_name: "Blog::Tag"
    has_and_belongs_to_many :tags, dependent: :destroy #> models.association_option
    has_and_belongs_to_many :tags do\n    def names = map(&:name)\n  end #> models.association_extension
    has_many :comments, class_name: "::Comment"
    has_many :comments, class_name: "Blog::Comment"
    has_many :comments, class_name: COMMENT #> models.association_class
    has_many :comments, -> { order(:id) }
    has_many :comments, ->(post) { where(kind: post.group).order(:id) }, inverse_of: :post
    has_many :comments, lambda { |post| where(kind: post.kind) }
    has_many :comments, -> { visible.readonly } #> models.association_scope
    has_many :comments, ->(post, kind) { where(kind: kind) } #> models.association_scope
    has_many :comments, :newest #> models.association_option
    has_many "comments" #> models.association_option
    belongs_to :user, default: -> { Current.user }
    belongs_to :user, default: :me #> models.association_option
    belongs_to :user, -> { active }, required: true, dependent: :destroy, touch: :seen_at
    belongs_to :user, dependent: :nullify #> models.association_option
    belongs_to :user, counter_cache: :posts #> models.association_option
    accepts_nested_attributes_for :comments, reject_if: :all_blank
    accepts_nested_attributes_for :comments, limit: 3 #> models.nested_attributes_option
    has_one_attached :a, dependent: :purge_later
    has_one_attached :a, service: :s3 #> models.attachment_option
    has_rich_text :a, encrypted: true #> models.attachment_option
    encrypts :a, deterministic: true #> models.encrypts
    default_scope { order(:id) }
    default_scope { limit(3) } #> models.default_scope
    default_scope Newest #> models.default_scope
    default_scope { order(:id) }\n  default_scope { where(a: 1) } #> models.default_scope
    connects_to database: { writing: :a } #> database.second_database
    KEYS.each { |key| after_save :"#{key}_saved" } #> models.declaration_form
    LABELS = %w[b c].freeze\n  enum :a, LABELS.index_by(&:itself)
    LABELS = { b: 0 }.freeze\n  enum :a, LABELS
    BASE = "b".freeze\n  enum :a, { b: BASE }
    enum :a, %w[b] + %w[c]
    enum :a, %w[b c].index_with(&:to_s)
    enum :a, %w[b c].each_with_index.to_h #> models.enum_values
    enum :a, { b: 0 }.merge(c: 1) #> models.enum_values
    enum :a, { b: 0, c: "1" } #> models.enum_values
    enum :a, { b: 0 }, prefix: WORD #> models.enum_values
    KEYS.each do |key|\n    has_many key\n  end #> models.association_option
    KEYS.each do |key|\n    define_method(key) { 1 }\n  end
    unless SKIP\n    has_many :comments\n  end
    NAMES = %i[b c]\n  store_accessor :a, *NAMES
    before_save Stamp.new(1)
    before_save Stamp.build #> models.declaration_form
    before_save method(:tidy) #> models.declaration_form
    after_commit :tidy, on: "create"
    validates_uniqueness_of :a, conditions: -> { all } #> models.validation_lambda
    validates :a, numericality: { in: -> { 1..2 } } #> models.validation_lambda
    validates_with TitleValidator, if: "draft?" #> models.validation_lambda
    validate TitleValidator.new #> models.validation_lambda
    attribute :a, :string, :b #> models.attribute
    normalizes :a, with: Squish.new
    normalizes :a, with: "strip" #> models.declaration_form
    scope :a, Recent.new #> models.scope_shape
    scope :a, ->(*x, **y) { all }
    scope :a, ->((x, y)) { all } #> models.scope_shape
    scope "a", -> { all } #> models.scope_shape
    with_options inverse_of: :post do\n    has_many :comments\n  end
    with_options if: :draft? do |post|\n    post.validates :a, presence: true\n  end
    belongs_to :record, optional: SKIP #> models.association_option
    with_options strict_loading: true do\n    has_many :comments\n  end #> models.association_option
    has_many :readers, through: :comments, dependent: :destroy #> models.association_option
    delegated_type :entry, types: %w[Note Link]
    delegated_type :entry, types: %w[Blog::Note]
    delegated_type :entry, types: %w[note] #> models.declaration_form
    has_secure_token "a" #> models.declaration_form
    class << self; def b = 1; end
  RUBY

  def self.gen_reads?(line)
    source = "class Post < ApplicationRecord\n  #{line}\nend\n"
    Cybertrain::Gen::ModelLift.lifted("app/models/post.rb", source)
    Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", source)
    true
  rescue ArgumentError, Cybertrain::Gen::ModelScan::Error
    false
  end

  # The rules the report has for the line, without those about a name that
  # the one file does not define.
  def self.rules(line)
    source = "class Post < ApplicationRecord\n  #{line}\nend\n"
    PortMarks.with_application("app/models/post.rb" => source) do |application|
      Cybertrain::CLI::Port::ModelScan.new(application).run.map { |found| found.rule.id } -
        %w[database.adapter_unknown models.unknown_constant]
    end
  end
end

# The class macros of Active Support, as ClassMacros writes them out.
CLASS_MACROS = [
  "delegate :a, :b?, to: :c", "delegate(:a, \"b\", to: \"c.d\", prefix: :e, allow_nil: true)", "delegate :[], :a=, to: :@c",
  "delegate *%i[a b], to: Foo::Bar", "delegate(*NAMES, to: :class, private: true)", "private delegate :a, to: :c",
  "delegate :a, to: :c, prefix: true", "delegate :a, to: Foo, prefix: true", "delegate :a, to: c(1)",
  "delegate(*OTHERS, to: :c)", "delegate :a, to: :c if x", "delegate :a, to: :c, as: Foo", "delegate :a, to: :c, private: x",
  "delegate :a, to: :@c, prefix: true",
  "class_attribute :a, :b, default: {}, instance_writer: false", "class_attribute :a, other: 1", "class_attribute(*names)",
  "mattr_accessor :a, default: 1, instance_accessor: false", "cattr_reader :a", "mattr_writer(:a) { 1 }",
  "thread_mattr_accessor :a", "delegate_missing_to :a"
].freeze

test "a class macro is reported when gen does not write it out, and only then" do
  CLASS_MACROS.each do |line|
    source = "class Post\n  NAMES = %i[x y].freeze\n  #{line}\nend\n"
    written = begin
      Cybertrain::Gen::ClassMacros.expand("app/models/post.rb", source) != source
    rescue ArgumentError
      false
    end
    found = Dir.mktmpdir do |root|
      FileUtils.mkdir_p("#{root}/app/models")
      File.write("#{root}/app/models/post.rb", source)
      scan = Cybertrain::CLI::Port::RubyScan.new(Cybertrain::CLI::Port::Source.new(root))
      scan.run.map { |finding| finding.rule.id }.grep(/delegate|class_macro/)
    end
    assert_equal [line, written], [line, found.empty?]
  end
end

test "in a concern of the jobs or the mailers gen writes delegate out alone, and the others are reported" do
  lines = ["delegate :a, to: :c", "class_attribute :a", "cattr_reader :a"]
  lines.product(%w[app/jobs/concerns app/mailers/concerns]).each do |line, dir|
    source = "module Listed\n  #{line}\nend\n"
    path = "#{dir}/listed.rb"
    refused = begin
      Cybertrain::Gen::ClassMacros.refuse_attributes(path, source)
      false
    rescue ArgumentError
      true
    end
    found = Dir.mktmpdir do |root|
      FileUtils.mkdir_p("#{root}/#{dir}")
      File.write("#{root}/#{path}", source)
      scan = Cybertrain::CLI::Port::RubyScan.new(Cybertrain::CLI::Port::Source.new(root))
      scan.run.map { |finding| finding.rule.id }.grep(/delegate|class_macro/)
    end
    assert_equal [line, dir, refused], [line, dir, found.any?]
  end
end

test "a declaration that gen refuses is reported under its rule, and one it reads is not" do
  Agreement::FORMS.each do |form|
    line, rule = form.gsub('\n', "\n").split(/ #> /)
    assert_equal [form, rule.nil?, [rule].compact], [form, Agreement.gen_reads?(line), Agreement.rules(line)]
  end
end

# What gen says only once it has every model and the schema: an inverse_of:
# whose other side has another key or class, and the `id` as a foreign key.
module Agreement
  SCHEMA = Cybertrain::Schema.define(version: "1") do |s|
    s.create_table("accounts") do |t|
      t.integer "category_id"
      t.integer "owner_id"
    end
    s.create_table("categories") do |t|
      t.integer "featured_id"
      t.string "code"
    end
    s.create_table("notes") do |t|
      t.integer "account_id"
      t.integer "writer_id"
      t.string "about_type"
      t.integer "about_id"
      t.string "about_kind"
    end
  end

  # The lines of an Account, a Category and a Note, each with its rule.
  PAIRS = [
    ["has_many :notes, inverse_of: :account", "", "belongs_to :account"],
    ["has_many :notes", "", "belongs_to :account, inverse_of: :notes"],
    ["has_many :notes, foreign_key: :writer_id", "",
     "belongs_to :account, inverse_of: :notes"],
    ["has_many :notes, foreign_key: :writer_id", "",
     "belongs_to :writer, class_name: \"Account\", inverse_of: :notes"],
    ["has_many :notes, inverse_of: :writer", "", "belongs_to :writer, class_name: \"Account\", inverse_of: :notes"],
    ["has_one :note, as: :about", "",
     "belongs_to :account, foreign_key: \"about_id\", inverse_of: :note"],
    ["has_one :note, as: :about, inverse_of: :about", "", "belongs_to :about, polymorphic: true, inverse_of: :note"],
    ["has_one :note, as: :about, foreign_type: :about_kind", "",
     "belongs_to :about, polymorphic: true, foreign_type: :about_kind"],
    ["belongs_to :category", "has_many :emojis, class_name: \"Account\", inverse_of: :category\n" \
                             "belongs_to :featured, class_name: \"Account\", inverse_of: :category", ""],
    ["belongs_to :category", "has_many :accounts, inverse_of: :category", ""],
    ["has_many :categories, foreign_key: :featured_id", "",
     "belongs_to :account, inverse_of: :categories"],
    ["has_many :notes, foreign_key: :account_id, inverse_of: :about #> models.association_option", "",
     "belongs_to :account\nbelongs_to :about, class_name: \"Account\""],
    ["has_many :notes\nhas_many :writers, through: :notes, source: :writer", "",
     "belongs_to :account\nbelongs_to :writer, class_name: \"Account\", foreign_key: :account_id, " \
     "inverse_of: :writers"],
    ["has_one :note, foreign_key: :id", "", ""],
    ["", "", "belongs_to :account, foreign_key: \"id\""]
  ].freeze

  # path => text of the three models.
  def self.files(bodies)
    %w[account category note].zip(bodies).to_h do |name, body|
      ["app/models/#{name}.rb", "class #{name.capitalize} < ApplicationRecord\n#{body}\nend\n"]
    end
  end

  # What gen says of them, nil when it reads them.
  def self.refusal(files)
    infos = files.map { |path, text| Cybertrain::Gen::ModelScan.scan_source(path, text) }
    Cybertrain::Gen::ModelValidation.validate_all(SCHEMA, infos, Cybertrain::Gen::SchemaPlaces.absent)
    nil
  rescue Cybertrain::Gen::ModelScan::Error => e
    e.message
  end

  def self.reported(files)
    PortMarks.with_application(files) do |application|
      PortMarks.of_findings(Cybertrain::CLI::Port::ModelScan.new(application).run)
               .reject { |mark| mark.include?("adapter_unknown") }
    end
  end
end

test "an association that gen refuses for the model at its other end is reported too" do
  Agreement::PAIRS.each do |bodies|
    files = Agreement.files(bodies)
    marks = PortMarks.of_files(files)
    refusal = Agreement.refusal(files)
    assert_equal [bodies, marks.size], [bodies, refusal ? 1 : 0]
    assert_equal [bodies, marks.first[/\A\S+/]], [bodies, refusal[/\A[^:]+:\d+/]] if refusal
    assert_equal [bodies, marks], [bodies, Agreement.reported(files)]
  end
end

test "a concern's inverse_of: is judged for the models that include it" do
  concern = "module Noted\n  extend ActiveSupport::Concern\n  included do\n    has_many :notes, foreign_key: :account_id, " \
            "inverse_of: :KEY\n  end\nend\n"
  found = %w[account about].map do |name|
    files = Agreement.files(["include Noted", "", "belongs_to :account\nbelongs_to :about, class_name: \"Account\""])
    Agreement.reported(files.merge("app/models/concerns/noted.rb" => concern.sub("KEY", name)))
  end
  assert_equal [[], ["app/models/concerns/noted.rb:4 models.association_option"]], found
end

# A form object: a line of its body, with its rule when gen refuses it.
module FormAgreement
  LINES = <<~'RUBY'.lines(chomp: true).freeze
    validates :a, presence: true, length: { maximum: 9 }, if: :a?
    validates :a, inclusion: { in: %w[b c] }
    NAMES = %i[a].freeze\n  NAMES.each do |name|\n    validates name, presence: true\n  end
    validate :fits
    validates_each(:a) { |form, name, value| form.errors.add(name, "x") if value }
    before_validation :fits
    attribute :b, :integer, default: 1
    attribute :b, :decimal
    attribute :b
    attribute :b, :date
    attr_accessor :c, :d
    KEYS = %i[c d].freeze\n  attr_accessor(*KEYS)
    def persisted? = true
    def to_param = "x"
    def c=(value)\n    @c = value\n  end
    attribute :b, :json #> models.active_model
    attribute :b, :text #> models.active_model
    %i[b c].each { |name| validates name, presence: true } #> models.active_model
    %i[b c].each { |name| attribute name } #> models.active_model
    %i[b c].each do |name|\n    attribute name\n  end #> models.active_model
    attribute :b, KIND #> models.active_model
    include ActiveModel::Dirty #> models.active_model
    include ActiveModel::Serialization #> models.active_model
    include ActiveModel::Conversion #> models.active_model
    extend ActiveModel::Naming #> models.active_model
    before_save :fits #> models.active_model
    after_commit :fits #> models.active_model
    has_many :comments #> models.active_model
    belongs_to :user #> models.active_model
    enum :a, { b: 0 } #> models.active_model
    scope :b, -> { all } #> models.active_model
    encrypts :a #> models.active_model
    has_one_attached :b #> models.active_model
    has_secure_password #> models.active_model
    has_secure_token #> models.active_model
    normalizes :a, with: -> { it.strip } #> models.active_model
    alias_attribute :b, :a #> models.active_model
    attr_readonly :a #> models.active_model
    store_accessor :a, :b #> models.active_model
    accepts_nested_attributes_for :b #> models.active_model
    validates :a, uniqueness: true #> models.active_model
    validates_uniqueness_of :a #> models.active_model
    validates_associated :a #> models.active_model
    def self.model_name = 1 #> models.active_model
    def self.i18n_scope = :a #> models.active_model
    class << self\n    def model_name = 1\n  end #> models.active_model
    def errors = [] #> models.active_model
    def run_validations! = true #> models.active_model
    %w[c d].each { |name| define_method(name) { 1 } } #> models.active_model
    validates :a, presence: true, if: "a?" #> models.validation_lambda
  RUBY

  BODY = "class Signup\n  include ActiveModel::Model\n  include ActiveModel::Attributes\n" \
         "  include ActiveModel::Validations::Callbacks\n  attribute :a, :string\n  %s\n" \
         "  def a? = true\n  def fits = true\nend\n".freeze

  PLACES = [
    [{ "app/forms/signup.rb" => "class Signup\n  include ActiveModel::Model\nend\n" }, []],
    [{ "app/models/admin/signup.rb" => "module Admin\n  class Signup\n    include ActiveModel::API\n  end\nend\n" }, []],
    [{ "app/forms/signup.rb" => "class Signup\n  include ActiveModel::Model\nend\n",
       "app/forms/long.rb" => "class Long < Signup\nend\n" }, []],
    [{ "app/helpers/signup.rb" => "class Signup\n  include ActiveModel::Model\nend\n" }, ["models.form_place"]],
    [{ "app/forms/signup.rb" => "class Signup\n  include ActiveModel::Model\n  class Row\n" \
                                "    include ActiveModel::Model\n  end\nend\n" }, ["models.form_place"]],
    [{ "app/models/concerns/formed.rb" => "module Formed\n  extend ActiveSupport::Concern\n  included do\n" \
                                          "    include ActiveModel::Model\n  end\nend\n" }, ["models.form_place"]],
    [{ "app/models/post.rb" => "class Post < ApplicationRecord\n  include ActiveModel::Validations\nend\n" }, []]
  ].freeze

  def self.gen_reads?(files)
    PortMarks.with_application(files) do |application|
      Cybertrain::Gen::FormScan.elsewhere(application.root)
      Cybertrain::Gen::FormsEmitter.read_forms(application.root, Cybertrain::Gen::FormScan.concerns(application.root), [])
      true
    rescue ArgumentError, Cybertrain::Gen::ModelScan::Error
      false
    end
  end

  def self.rules(files)
    PortMarks.with_application(files) do |application|
      Cybertrain::CLI::Port::ModelScan.new(application).run.map { |found| found.rule.id } -
        %w[database.adapter_unknown models.unknown_constant]
    end
  end
end

test "a line of a form object that gen refuses is reported, and one it reads is not" do
  FormAgreement::LINES.each do |form|
    line, rule = form.gsub('\n', "\n").split(/ #> /)
    files = { "app/forms/signup.rb" => format(FormAgreement::BODY, line) }
    assert_equal [form, rule.nil?, [rule].compact],
                 [form, FormAgreement.gen_reads?(files), FormAgreement.rules(files)]
  end
end

test "a form object where gen reads none is reported, and one in its place is not" do
  FormAgreement::PLACES.each do |files, rules|
    assert_equal [files, rules.empty?, rules], [files, FormAgreement.gen_reads?(files), FormAgreement.rules(files)]
  end
end

test "the report's lists of exceptions are the framework's" do
  own = Cybertrain::CLI::Port::Constants::OWN.flat_map { |root, names| names.map { |name| "#{root}::#{name}" } }
  assert_equal Cybertrain::RailsErrorNames::OWN.keys.sort, (own - ["ActiveModel::ForbiddenAttributesError", "ActiveJob::Base"]).sort
  missing = Cybertrain::CLI::Port::Constants::MISSING.map { |name| "ActiveRecord::#{name}" }
  assert_equal Cybertrain::Gen::RailsErrors::MISSING.keys.grep(/\AActiveRecord/).sort, missing.sort
  Cybertrain::Gen::RailsErrors::MISSING.each_key do |name|
    assert_equal [name, "models.error_class"], [name, Cybertrain::CLI::Port::Constants.rule(name, [])]
  end
end

test "an exception that nothing raises is reported in config/, in the tasks and in a mailer" do
  places = { "config/initializers/a.rb" => 1, "lib/tasks/a.rake" => 1, "app/mailers/a_mailer.rb" => 1, "lib/a.rb" => 1 }
  places.each do |path, count|
    text = "begin\n  1\nrescue ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid\n  2\nend\n"
    rules = PortMarks.with_application(path => text) do |application|
      Cybertrain::CLI::Port::LeftoverScan.new(application, []).run.map { |found| found.rule.id }
    end
    assert_equal [path, ["models.error_class"] * count], [path, rules]
  end
end

# The steps of a Rails migration: a line of `change`, with its rule when
# ActiveRecord::Migration refuses it.
module MigrationAgreement
  LINES = <<~'RUBY'.lines(chomp: true).freeze
    create_table(:a) { |t| t.string :b, null: false, limit: 20; t.jsonb :c; t.references :d, foreign_key: true }
    create_table(:a, id: :bigint) { |t| t.timestamptz :b }
    create_table(:a, id: false) { |t| t.integer :b }
    create_join_table :a, :b
    change_table(:a) { |t| t.integer :b; t.remove :c, type: :string }
    add_column :a, :b, :string, comment: "x"
    add_column :a, :b, "bigint", default: 0
    add_columns :a, :b, :c, type: :integer
    add_index :a, :b, using: :btree, algorithm: :concurrently
    add_index :a, %i[b c], unique: true, where: "b > 1"
    rename_index :a, "x", "y"
    add_timestamps :a, null: true
    add_reference :a, :b, type: :bigint
    add_foreign_key :a, :b, on_delete: :cascade
    add_check_constraint :a, "b > 1", name: "c"
    change_column_default :a, :b, from: 0, to: 1
    drop_table(:a, id: :uuid) { |t| t.uuid :b }
    safety_assured { remove_column :a, :b, :string }
    reversible { |dir| dir.up { execute "SELECT 1" } }
    enable_extension "citext" #> database.migration_step
    create_view :a, version: 1 #> database.migration_step
    select_value("SELECT 1") #> database.migration_step
    with_options(if_exists: true) { remove_index :a, :b } #> database.migration_step
    add_column :a, :b, :text, default: [].to_yaml #> database.migration_step
    add_column :a, :b, :uuid
    add_column :a, :b, :string, array: true #> database.migration_step
    add_index :a, :b, using: :gin #> database.migration_step
    add_reference :a, :b, type: :uuid
    create_table(:a) { |t| t.uuid :b }
    create_table(:a) { |t| t.time :b } #> database.migration_step
    create_table(:a, id: :uuid) { |t| t.string :b }
    create_table(:a, primary_key: :b) { |t| t.string :c }
    create_table(:a, id: false) { |t| t.string :b, primary_key: true }
    create_table(:a, id: { type: :string, limit: 20 }) { |t| t.string :b }
    create_table(:a, id: :inet) { |t| t.string :b } #> database.migration_step
    create_table(:a, primary_key: %i[b c]) { |t| t.string :b } #> database.migration_step
    add_column :a, :b, :string, primary_key: true #> database.migration_step
    add_reference :a, :b, type: :inet #> database.migration_step
    Post.update_all(b: 1) #> database.migration_code
    say Rails.env #> database.migration_code
  RUBY

  def self.source(line, name) = "class #{name} < ActiveRecord::Migration[7.1]\n  def change\n    #{line}\n  end\nend\n"

  # Whether the migration's steps can be noted, without a database.
  def self.runs?(line, name)
    PortMarks.with_application("db/migrate/20260101000000_#{Cybertrain::Inflector.underscore(name)}.rb" =>
                                 source(line, name)) do |application|
      path = Dir["#{application.root}/db/migrate/*.rb"].first
      eval(Cybertrain::Gen::RailsMigration.copy(application.root, path), TOPLEVEL_BINDING, path)
      migration = Object.const_get(name).new
      migration.attach__migration("1", nil, true)
      migration.forward__migration
      true
    rescue ArgumentError, NameError, Cybertrain::Migration::Error
      false
    end
  end

  def self.rules(line)
    PortMarks.with_application("db/migrate/20260101000000_a_step.rb" => source(line, "AStep")) do |application|
      Cybertrain::CLI::Port::MigrationScan.new(application).run.map { |found| found.rule.id }
    end
  end
end

test "a step that ActiveRecord::Migration refuses is reported, and one it takes is not" do
  MigrationAgreement::LINES.each_with_index do |form, at|
    line, rule = form.split(/ #> /)
    assert_equal [form, rule.nil?, [rule].compact],
                 [form, MigrationAgreement.runs?(line, "AgreedStep#{at}"), MigrationAgreement.rules(line)]
  end
end

test "the versions a migration may name are gen's" do
  assert_equal Cybertrain::Gen::RailsMigration::VERSIONS.keys, Cybertrain::CLI::Port::MigrationScan::VERSIONS
end

# The same of a job's declarations and of config/recurring.yml.
module Agreement
  JOB_FORMS = <<~'RUBY'.lines(chomp: true).freeze
    queue_as :low
    queue_as { arguments.first.urgent? ? :high : :low }
    queue_with_priority 5
    retry_on IOError
    retry_on Refused, EOFError, wait: 5.minutes, attempts: :unlimited, jitter: 0.1, queue: :low, priority: 3
    retry_on Refused, wait: ->(executions) { executions * 2 }
    retry_on(Refused) { |job, error| job.give_up(error) }
    retry_on(*ERRORS) #> jobs.retry_options
    retry_on Refused, wait: :exponentially_longer #> jobs.retry_options
    retry_on Refused, times: 3 #> jobs.retry_options
    retry_on Net::ReadTimeout #> jobs.error_class
    retry_on Timeout::Error, Refused #> jobs.error_class
    retry_on Cybertrain::HttpClient::TimeoutError
    retry_on ActiveRecord::Deadlocked
    discard_on ActiveJob::DeserializationError, report: true
    discard_on Refused, wait: 3 #> jobs.retry_options
    rescue_from Refused, with: :refused
    rescue_from(Refused) { |error| refused(error) }
    after_discard { |job, error| job.give_up(error) }
    limits_concurrency to: 2, key: ->(room) { room }, group: "a", duration: 5.minutes, on_conflict: :discard
    limits_concurrency key: "a", on_limit: :block #> jobs.concurrency
    before_perform :tidy, :stamp, if: :ready?
    around_perform(if: [:a, -> { b }]) { |_job, block| block.call }
    after_enqueue { tidy }
    after_perform Tidying.new #> jobs.callbacks
    before_enqueue :tidy, if: READY #> jobs.callbacks
    self.enqueue_after_transaction_commit = true
  RUBY

  RECURRING_FORMS = <<~'YAML'.lines(chomp: true).freeze
    class: TidyJob\n  schedule: every day at 4am
    command: "Post.tidy"\n  schedule: "*/5 * * * *"
    class: TidyJob\n  args: [1, { a: b }]\n  schedule: every hour
    class: TidyJob #> jobs.recurring
    class: TidyJob\n  schedule: every 90 minutes #> jobs.recurring
    class: TidyJob\n  at: 4am #> jobs.recurring
    command: SolidQueue::Job.clear_finished_in_batches\n  schedule: every hour
    command: SolidQueue::Process.prune\n  schedule: every hour #> jobs.recurring
    class: <%= A %>\n  schedule: every hour #> jobs.recurring
  YAML

  def self.job_files(line)
    { "app/jobs/tidy_job.rb" => "class TidyJob < ApplicationJob\n  class Refused < StandardError\n  end\n\n  " \
                                "#{line}\n\n  def perform(*args)\n  end\nend\n",
      "app/jobs/application_job.rb" => "class ApplicationJob < ActiveJob::Base\nend\n" }
  end

  def self.recurring_files(line) = job_files("").merge("config/recurring.yml" => "a:\n  #{line}\n")

  # Whether gen reads the application's jobs and recurring tasks, and the rules
  # the report has for them.
  def self.jobs(files)
    PortMarks.with_application(files) do |application|
      [gen_reads_jobs?(application), Cybertrain::CLI::Port::JobScan.new(application).run.map { |found| found.rule.id }]
    end
  end

  def self.gen_reads_jobs?(application)
    infos = Cybertrain::Gen::JobScan.scan_dir("#{application.root}/app/jobs")
    Cybertrain::Gen::JobsEmitter.emit(infos)
    text = application.exist?("config/recurring.yml") ? File.read("#{application.root}/config/recurring.yml") : ""
    Cybertrain::Gen::RecurringEmitter.recurring_source(text, Cybertrain::Gen::JobScan.queued_names(infos))
    true
  rescue ArgumentError, Cybertrain::Gen::JobScan::Error
    false
  end
end

test "a job's declaration and a recurring task that gen refuses are reported, and the ones it reads are not" do
  Agreement::JOB_FORMS.each do |form|
    line, rule = form.split(" #> ")
    assert_equal [form, rule.nil?, [rule].compact], [form, *Agreement.jobs(Agreement.job_files(line))]
  end
  Agreement::RECURRING_FORMS.each do |form|
    line, rule = form.gsub('\n', "\n").split(" #> ")
    assert_equal [form, rule.nil?, [rule].compact], [form, *Agreement.jobs(Agreement.recurring_files(line))]
  end
end

test "the exception classes the report knows are the ones gen does" do
  assert_equal Cybertrain::Gen::JobScan::CORE_ERRORS, Cybertrain::CLI::Port::JobScan::CORE_ERRORS
end

Cybertrain::Test.run!
