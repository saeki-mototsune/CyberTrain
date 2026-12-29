require "cybertrain/test"
require "cybertrain/cli/port/scan/models"
require "cybertrain/generator"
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
    has_many :readers, through: :comments, source_type: "Blog::User" #> models.association_class
    has_many :readers, through: :comments, foreign_key: :reader_id #> models.association_option
    has_many :readers, -> { distinct }, through: :comments, dependent: :restrict_with_exception
    has_one :reader, through: :comments, inverse_of: :posts #> models.association_option
    has_one :cover, as: :imageable, foreign_type: :imageable_kind, dependent: :delete
    has_one :cover, touch: true #> models.association_option
    has_one :cover, foreign_type: :imageable_kind #> models.association_option
    has_and_belongs_to_many :tags
    has_and_belongs_to_many :tags, -> { order(:name) }, join_table: :labels, association_foreign_key: "label_id"
    has_and_belongs_to_many :tags, class_name: "Blog::Tag" #> models.association_class
    has_and_belongs_to_many :tags, dependent: :destroy #> models.association_option
    has_and_belongs_to_many :tags do\n    def names = map(&:name)\n  end #> models.association_extension
    has_many :comments, class_name: "::Comment" #> models.association_class
    has_many :comments, class_name: "Blog::Comment" #> models.association_class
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
    default_scope { order(:id) } #> models.default_scope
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
    delegated_type :entry, types: %w[Blog::Note] #> models.declaration_form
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
     "belongs_to :account, inverse_of: :notes #> models.association_option"],
    ["has_many :notes, foreign_key: :writer_id", "",
     "belongs_to :writer, class_name: \"Account\", inverse_of: :notes"],
    ["has_many :notes, inverse_of: :writer", "", "belongs_to :writer, class_name: \"Account\", inverse_of: :notes"],
    ["has_one :note, as: :about", "",
     "belongs_to :account, foreign_key: \"about_id\", inverse_of: :note #> models.association_option"],
    ["has_one :note, as: :about, inverse_of: :about", "", "belongs_to :about, polymorphic: true, inverse_of: :note"],
    ["has_one :note, as: :about, foreign_type: :about_kind", "",
     "belongs_to :about, polymorphic: true, foreign_type: :about_kind"],
    ["belongs_to :category", "has_many :emojis, class_name: \"Account\", inverse_of: :category\n" \
                             "belongs_to :featured, class_name: \"Account\", inverse_of: :category " \
                             "#> models.association_option", ""],
    ["belongs_to :category", "has_many :accounts, inverse_of: :category", ""],
    ["has_many :categories, foreign_key: :featured_id", "",
     "belongs_to :account, inverse_of: :categories #> models.association_option"],
    ["has_many :notes, foreign_key: :account_id, inverse_of: :about #> models.association_option", "",
     "belongs_to :account\nbelongs_to :about, class_name: \"Account\""],
    ["has_many :notes\nhas_many :writers, through: :notes, source: :writer", "",
     "belongs_to :account\nbelongs_to :writer, class_name: \"Account\", foreign_key: :account_id, " \
     "inverse_of: :writers #> models.association_option"],
    ["has_one :note, foreign_key: :id #> models.association_option", "", ""],
    ["", "", "belongs_to :account, foreign_key: \"id\" #> models.association_option"]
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

Cybertrain::Test.run!
