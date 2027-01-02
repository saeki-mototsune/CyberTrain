require "cybertrain/test"
require "tmpdir"
require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/scan/models"
require_relative "support/port_marks"

# What `cybertrain port` says about models and the database. A line of the
# applications below ends in `#> rule` for each rule that must be found on it,
# and every other line must stay silent.

ModelScan = Cybertrain::CLI::Port::ModelScan

PORT_DATABASE = {
  "Gemfile" => "source \"https://rubygems.org\"\ngem \"sqlite3\"\n",
  "config/database.yml" => <<~'YAML',
    default: &default
      adapter: sqlite3 # one file
      default_transaction_mode: immediate
      pragmas: #> database.pragmas
        cache_size: 2000

    production:
      <<: *default
      database: <%= ENV["DATABASE"] %>
  YAML
  "db/schema.rb" => <<~'RUBY',
    ActiveRecord::Schema[8.1].define(version: 2026_01_01_000000) do
      create_table "action_text_rich_texts", force: :cascade do |t|
        t.string "name", null: false
      end
      create_table "active_storage_blobs", id: :uuid, force: :cascade do |t| #> database.key_type
        t.string "key", null: false
      end
      create_table "posts", force: :cascade do |t|
        t.string "title", null: false
        t.integer "views", default: 0
        t.datetime "published_at"
        t.decimal "price", precision: 8, scale: 2 #> database.decimal
        t.time "opens_at" #> database.time_column
        t.json "tags", default: [] #> database.json_root
        t.json "settings", default: {}
        t.string "hash" #> database.column_name
        t.integer "user_id"
        t.integer "score"
        t.index ["user_id"], name: "index_posts_on_user_id"
      end
      create_table "users", force: :cascade do |t|
        t.string "name"
        t.float "score"
      end
      create_table "visits", primary_key: ["day", "path"], force: :cascade do |t| #> database.key_type
        t.string "path"
      end
      create_table "events", id: :uuid, force: :cascade do |t|
        t.string "kind"
      end
      create_table "events_posts", id: false, force: :cascade do |t| #> database.no_id
        t.integer "post_id"
      end
      create_table "posts_users", id: false, force: :cascade do |t|
        t.integer "post_id"
      end
      create_table "blog_labels_tags", id: false, force: :cascade do |t|
        t.integer "tag_id"
      end
      create_table "blog_labels", force: :cascade do |t|
        t.string "name"
      end
      create_table "fans", id: false, force: :cascade do |t|
        t.integer "post_id"
      end
      create_table "big_ones", id: :bigint, force: :cascade do |t|
        t.integer "post_id"
      end
      create_virtual_table "post_index", "fts5", ["title"] #> database.virtual_table
    end
  RUBY
  "db/queue_schema.rb" => <<~'RUBY',
    ActiveRecord::Schema[8.1].define(version: 1) do
      create_table "solid_queue_jobs", force: :cascade do |t|
        t.string "queue_name"
      end
    end
  RUBY
  "db/audit_schema.rb" => <<~'RUBY',
    ActiveRecord::Schema[8.1].define(version: 1) do
      create_table "audits", force: :cascade do |t| #> database.second_database
        t.string "name"
      end
    end
  RUBY
  "db/migrate/20260101000000_create_posts.rb" => <<~'RUBY',
    class CreatePosts < ActiveRecord::Migration[8.1]
      def change
        create_table :posts do |t|
          t.string :title
          t.uuid :key
          t.inet :address #> database.migration_step
          t.string :words, array: true #> database.migration_step
        end
        change_table :posts do |t|
          t.integer :views
        end
        enable_extension "citext" #> database.migration_step
        drop_table(:olds, id: :uuid) { |t| t.uuid :key }
        reversible { |dir| dir.up { Post.update_all(views: 0) } } #> database.migration_code
        add_index :posts, :title
        execute "CREATE VIRTUAL TABLE post_index USING fts5(title)"
        execute "CREATE TRIGGER posts_ai AFTER INSERT ON posts BEGIN SELECT 1; END" #> database.trigger
      end
    end
  RUBY
  "db/migrate/20160101000000_create_users.rb" => <<~'RUBY',
    class CreateUsers < ActiveRecord::Migration #> database.migration
      def change
        create_table(:users) { |t| t.string :name }
      end
    end
  RUBY
  "config/initializers/functions.rb" => <<~'RUBY',
    connection.create_function("fold", 1) { |f, text| f.result = text.downcase } #> database.sql_function
  RUBY
  "app/models/application_record.rb" => <<~'RUBY',
    class ApplicationRecord < ActiveRecord::Base
      primary_abstract_class
      scope :newest, -> { order(id: :desc) }
      connects_to database: { writing: :primary } #> database.second_database
      connects_to(database: { writing: :a }) if ENV["REPLICA"] #> database.second_database
    end
  RUBY
  "app/models/blog_label.rb" => <<~'RUBY',
    class BlogLabel < ApplicationRecord
      has_and_belongs_to_many :blog_tags
    end
  RUBY
  "app/models/post.rb" => <<~'RUBY',
    class Post < ApplicationRecord
      has_and_belongs_to_many :users
      has_and_belongs_to_many :fans, class_name: "User", join_table: "fans"

      def self.import(rows)
        transaction do #> database.immediate
          rows.each { |row| create!(row) }
        end
        connection.raw_connection.transaction { nil } #> models.connection
        transaction(isolation: :serializable) { nil } #> database.immediate
        transaction(requires_new: true) { nil } #> database.immediate
        current_transaction.after_commit { nil } #> models.transaction_hook
      end
    end
  RUBY
}.freeze

PORT_DECLARATIONS = {
  "app/models/application_record.rb" => <<~'RUBY',
    class ApplicationRecord < ActiveRecord::Base
      primary_abstract_class
    end
  RUBY
  "app/models/account.rb" => <<~'RUBY',
    class Account < ApplicationRecord
      self.table_name = "tenants"
      self.primary_key = CODE #> models.primary_key
      self.ignored_columns = ["old"] #> models.class_setting
      self.locking_column = "version"

      class << self
        def x = 1
      end

      include Comparable
      include Named
      include Traced
      include Pagy::Backend #> models.foreign_module
      include ActionText::Attachable #> models.embedded_content
      acts_as_tenant :owner #> models.foreign_macro
      named_by :title

      has_many :rooms
      has_many :rooms_open, -> { where(open: true) }, class_name: "Room"
      has_many :kinds, -> { group(:kind) }, class_name: "Room"
      has_many :kept, -> { group(:kind).readonly }, class_name: "Room" #> models.association_scope
      has_many :memberships do #> models.association_extension
        def x = 1
      end
      has_many :users, through: :memberships
      has_many :posts, through: :users
      has_many :logs, dependent: :destroy
      has_many :notes, dependent: :restrict_with_error
      has_many :drafts, dependent: :destroy_async #> models.association_async
      has_many :tags, inverse_of: :account
      has_many :labels, before_add: :named #> models.association_option
      has_many :keys, class_name: "Api::Key"
      has_many :decks, class_name: "::Card"
      has_many :piles, class_name: CARD #> models.association_class
      has_many :guests, through: :memberships, class_name: "User"
      with_options primary_key: :code do
        has_many :codes
        has_many :bars, through: :codes #> models.association_option
      end
      has_many :bills,
        dependent: :destroy
      has_many(:cards)
      has_and_belongs_to_many :plans
      delegated_type :item, types: %w[Card Note]
      has_one :profile
      belongs_to :boss, counter_cache: true, primary_key: :code #> models.association_option
      belongs_to :owner, class_name: "User", default: -> { Current.user }
      belongs_to :subject, polymorphic: true #> models.polymorphic
      belongs_to :record, polymorphic: true
      has_many :remarks, as: :record
      accepts_nested_attributes_for :logs, allow_destroy: true, reject_if: :all_blank
      accepts_nested_attributes_for :notes, reject_if: :empty_note? #> models.nested_attributes_option
      accepts_nested_attributes_for :profile
      accepts_nested_attributes_for :owner, :users #> models.nested_attributes_option

      def add
        create_profile(name: "x")
        owner.reload_profile
        build_item(name: "x") #> models.delegated_type
        item_class.name #> models.delegated_type
        build_report
      end

      def build_report = 1
    end
  RUBY
  "app/models/concerns/named.rb" => <<~'RUBY',
    module Named
      def self.included(base)
        base.extend(ClassMethods)
      end

      module ClassMethods
        def named_by(name) = name
      end
    end
  RUBY
  "app/models/user.rb" => <<~'RUBY',
    class User < ApplicationRecord
      validates :name, presence: true, uniqueness: { scope: :account_id },
        length: { maximum: 10 }
      validates :name, presence: true, if: :named?
      validates :name, presence: true, if: -> { named? }
      validates :name, presence: true, if: "named?" #> models.validation_lambda
      validates :name, uniqueness: { conditions: -> { active } } #> models.validation_lambda
      validates_length_of :name, in: -> { 1..2 } #> models.validation_lambda
      validate :name_is_free, if: -> { named? }
      validates_presence_of :name
      validates :avatar, :account, :pin, presence: true
      validates :avatar, attached: true, content_type: "image/png" #> models.attachment_validation
      validate :name_is_free, on: :create
      validate do
        errors.add(:name, "x")
      end

      before_save { |user| user.name = user.name.strip }
      before_save { self.name = name.strip }
      after_save :notify
      after_create -> { notify }
      after_save if: :named? do |user|
        user.notify
      end
      after_commit(on: :create) { |user| user.notify }
      after_save :notify
      around_save :timed
      set_callback :save, :before, :notify #> models.callback_missing
      before_save :notify, on: :create #> models.declaration_form
      KINDS.each { |kind| after_save :"#{kind}_saved" } #> models.declaration_form

      scope :recent, ->(n) { order(id: :desc).limit(n) }
      scope :by, -> name { where(name: name) }
      scope :paged, -> { limit(3) } do #> models.scope_shape
        def page = 1
      end
      scope :named, method(:x) #> models.scope_shape
      scope :preloaded, -> { includes(:rooms) } #> models.scope_name
      scope :old, -> {
        order(:id)
      }
      scope :newest_name, -> { recent(1).pick(:name) }
      default_scope { order(:id) }
      default_scope { limit(3) } #> models.default_scope

      enum :status, { active: 0, banned: 1 }
      enum :kind, %w[a b].index_by(&:itself)
      LEVELS = { low: 0, high: 1 }.freeze
      enum :level, LEVELS
      enum :mood, Mood.names #> models.enum_values models.unknown_constant
      enum role: [:member, :admin]
      normalizes :name, with: ->(name) { name.strip }
      normalizes :email, with: -> { it.strip }
      normalizes :city, with: [Squish] #> models.declaration_form models.unknown_constant
      attribute :imported, :boolean, default: false
      attribute :meta, :json
      attribute :opens_at, :time #> models.attribute
      store_accessor :settings, :theme, prefix: true
      store :options, coder: JSON #> models.store
      has_json :flags, admin: false #> models.has_json
      encrypts :ssn, deterministic: true #> models.encrypts
      has_secure_token
      has_secure_password
      has_secure_password :pin, validations: false, reset_token: false
      has_secure_password :code, reset_token: { expires_in: 1.hour } #> models.secure_password
      generates_token_for :reset #> models.token_key
      generates_token_for(:email, expires_in: 1.day) { |user| user.email } #> models.token_key
      generates_token_for :login do #> models.token_key
        last_login_at
      end
      with_options presence: true do
        validates :city
      end
      alias_attribute :nick, :name
      attr_readonly :email
      composed_of :address #> models.composed_of
      broadcasts_refreshes #> models.broadcasts

      has_one_attached :avatar do |file| #> models.attachment_variants
        file.variant :small, resize_to_limit: [10, 10]
      end
      has_one_attached :cover, service: :s3 #> models.attachment_option
      has_one_attached :banner, dependent: :purge_later
      has_rich_text :bio
    end
  RUBY
  "app/models/admin.rb" => <<~'RUBY',
    class Admin < User
      after_save :notify
      scope :first_ones, -> { limit(3) }
      belongs_to :boss #> models.sti_declaration
      validates :name, presence: true
      validates :name, presence: true, if: :named?
      validates :name, uniqueness: true #> models.sti_declaration
      validates_confirmation_of :name #> models.sti_declaration
      validate :named?
      attribute :imported, :boolean
    end
  RUBY
  "app/models/rooms/open.rb" => <<~'RUBY',
    class Rooms::Open < Room
    end
  RUBY
  "app/models/room.rb" => <<~'RUBY',
    class Room < ApplicationRecord
      scope :opens, -> { where(type: "Rooms::Open") }
      scope :named, -> { where(name: "Other::Open") }
    end
  RUBY
  # Ruby looks a superclass up from the module around the class, and
  # `class Rooms::Export < Export` names another class than itself.
  "app/models/export.rb" => <<~'RUBY',
    class Export < ApplicationRecord
    end
  RUBY
  "app/models/rooms/export.rb" => <<~'RUBY',
    class Rooms::Export < Export
      include Eventable
      include Rails.application.routes.url_helpers #> models.url_helpers
    end
  RUBY
  "app/models/concerns/eventable.rb" => <<~'RUBY',
    module Eventable
      extend ActiveSupport::Concern
    end
  RUBY
  "app/models/rooms/eventable.rb" => <<~'RUBY',
    module Rooms::Eventable
      extend ActiveSupport::Concern
      include ::Eventable
    end
  RUBY
  "app/models/push.rb" => <<~'RUBY',
    module Push
      def self.table_name_prefix
        "push_"
      end

      def self.table_name_suffix = "_x" #> models.table_name
    end
  RUBY
  "app/models/push/subscription.rb" => <<~'RUBY',
    class Push::Subscription < ApplicationRecord
      self.table_name = "push_#{KIND}" #> models.table_name
    end
  RUBY
  "app/models/current.rb" => <<~'RUBY',
    class Current < ActiveSupport::CurrentAttributes #> models.current
      attribute :user
      resets { nil } #> models.current_set

      def account #> models.current_method
        user.account
      end

      def self.name = user.name
    end
  RUBY
  "app/models/signup.rb" => <<~'RUBY',
    class Signup
      include ActiveModel::Model
      include ActiveModel::Attributes
      include ActiveModel::Dirty #> models.active_model
      attr_accessor :name
      attribute :age, :integer
      normalizes :name, with: -> { it.strip } #> models.active_model
      validates :name, presence: true

      def self.model_name = ActiveModel::Name.new(self, nil, "User") #> models.active_model
    end
  RUBY
  "app/forms/long_signup.rb" => <<~'RUBY',
    class LongSignup < Signup
      validates :age, presence: true

      class Step #> models.form_place
        include ActiveModel::Validations
      end
    end
  RUBY
  "app/services/importer.rb" => <<~'RUBY',
    class Importer
      include ActiveModel::Model #> models.form_place
    end
  RUBY
  "app/validators/name_validator.rb" => <<~'RUBY',
    class NameValidator < ActiveModel::EachValidator
    end
  RUBY
  "app/validators/filled_validator.rb" => <<~'RUBY',
    class FilledValidator < ActiveModel::Validations::PresenceValidator #> models.validator_class
    end
  RUBY
  "app/models/concerns/traced.rb" => <<~'RUBY',
    module Traced
      def self.included(base) #> models.included_hook
        base.before_save { nil }
      end
    end
  RUBY
  "app/models/searched.rb" => <<~'RUBY',
    class Searched < ApplicationRecord
      include Search[:title] #> models.module_call
      include ::Eventable
    end
  RUBY
}.freeze

PORT_CODE = {
  "db/schema.rb" => <<~'RUBY',
    ActiveRecord::Schema[8.1].define(version: 1) do
      create_table "posts", force: :cascade do |t|
        t.datetime "published_at"
        t.integer "views"
      end
    end
  RUBY
  "app/models/user.rb" => <<~'RUBY',
    class User < ActiveRecord::Base
      has_many :posts
      has_one_attached :avatar
      has_rich_text :bio
      scope :active, -> { where(active: true) }

      def self.names = active.map(&:name)
    end
  RUBY
  "app/models/hidden.rb" => <<~'RUBY',
    class Hidden < ApplicationRecord
      default_scope { where(shown: false) }

      def self.every = unscoped { count } #> models.reorder
    end
  RUBY
  "lib/figures.rb" => <<~'RUBY',
    module Figures
      def self.rows = Post.group(:user_id).pluck(:user_id) #> models.group
      def self.counts = Post.group(:user_id).count
      def self.every = Post.unscoped { Post.count } #> models.reorder
    end
  RUBY
  "app/models/room.rb" => <<~'RUBY',
    class Room < ActiveRecord::Base
    end
  RUBY
  "app/models/current.rb" => <<~'RUBY',
    class Current < ActiveSupport::CurrentAttributes #> models.current
    end
  RUBY
  "app/models/post.rb" => <<~'RUBY',
    class Post < ActiveRecord::Base
      belongs_to :user
      LIMIT = 3
      LIMITS = [1, 2].freeze
      scope :with_users, -> { includes(:user) }

      def conditions(from, ids, words)
        Post.where(user_id: user.id, views: 1..10)
        Post.where(user: user, published_at: 2.days.ago..)
        Post.where(published_at: Date.current.all_month)
        Post.where(published_at: [nil, ..from])
        Post.where(published_at: [Date.current.all_day])
        Post.where(users: { id: [1..3, 5] })
        Post.where(user_id: User.active)
        Post.where(user_id: User.active.select(:id), views: ids)
        Post.where(title: Arel.sql("'a'")) #> models.sql_builder
        Post.where("views > :n", n: 1)
        Post.where("id IN (?)", ids)
        Post.where(["views > ? AND title = ?", 1, "a:b"])
        Post.exists?(["views > ?", 1])
        Post.find_by_token_for(:edit, token)
        Post.where(views: 1).find_by_token_for(:edit, token) #> models.token
        Post.where(views: 1).exists?
        File.exists?("x")
      end

      def reading(list, hash, ids)
        Post.pluck(:id)
        Post.pluck(:id, :title)
        Post.pluck(:id, Arel.sql("LENGTH(title)"))
        Post.pluck(Arel.sql("COALESCE(title, ',')"))
        Post.pluck(Arel.sql("id, title")) #> models.sql_builder
        Post.where(views: 1).pick(Arel.sql("COUNT(*), MAX(views)")) #> models.sql_builder
        Post.sum(Arel.sql("views * 2"))
        Post.sum("views * 2") #> models.sql_builder
        Post.where(id: 1).maximum("COALESCE(views, 0)") #> models.sql_builder
        Post.group("strftime('%Y', created_at)").count #> models.sql_builder
        Post.group("kind, a").minimum(:views) #> models.sql_builder
        Post.where(id: 1).pluck(:id, "title AS t") #> models.sql_builder
        Post.pick("DISTINCT title") #> models.sql_builder
        Post.group("DATE_TRUNC('#{part}', created_at)").count #> models.sql_builder
        Post.average("views / 1.0") #> models.sql_builder
        Post.average("ABS(views)") #> models.sql_builder
        Post.sum("ABS(views)") + Post.sum("posts.views") + Post.average("views")
        Post.group("DATE(created_at)", "posts.kind", "LOWER(#{column})").average("ABS(views)")
        Post.pluck("LOWER(TRIM(title))", "random()", "#{column}", column)
        words.sum("") + lists.sum("a, b")
        rows.pluck("first name")
        [{ id: 1 }].pluck(:id)
        tags.to_a.pluck(:tag_name)
        hash.values.pluck(1)
        list.select { |row| row[:id] }.pluck(:id)
        list.pluck(:id)
        [{ id: 1 }].pick(:id) #> models.list_pluck
        Post.where(views: 1).to_set #> models.relation_set
        user.posts.to_set { |post| post.id } #> models.relation_set
        Post.where(views: 1).pluck(:id).to_set + Post.where(views: 1).ids.to_set + list.to_set
        Post.where(views: 1).to_a.to_set
        Post.average(Arel.sql("views * 2")) #> models.sql_builder
        Post.group(:user_id).average(Arel.sql("views * 2"))
        Post.maximum(:views)
        list.sum
        Post.where(views: 1).pick(:title)
        Post.pick(:id, :title)
        Post.where(views: 1).count(:title)
        Post.where(views: 1).count("posts.title")
        Post.where(views: 1).count("DISTINCT title")
        Post.count
        Post.where(views: 1).count("views + 1") #> models.count_column
        list.count("a b")
        Post.where(views: 1).take
        Post.where(views: 1).take(2)
        Post.where(views: 1).first!
        Post.order(:id).second
        Post.order(:id).fourth
        Post.order(:id).second_to_last
        list.fourth
        Post.find(1, 2)
        Post.find([1, 2])
        list.find(1, 2)
        Post.with(old: Post.where(views: 1)).from("old")
        Post.where(views: 1).strict_loading #> models.query_missing
        Post.where(views: 1).load
        user.posts.reload
        user.posts.new(title: "a")
        current_user.posts.new(title: "a")
        @current_user.posts.new(title: "a")
        current_user.letters.new(title: "a")
        user.posts.build([{ title: "a" }]) #> models.query_missing
        user.posts.create!([{ title: "a" }]) #> models.query_missing
        user.posts.build(title: "a")
        user.reload
        list.from(2)
        Post.includes(:user).references(:users)
        Post.eager_load(:user).references(:users)
        Post.where(views: 1).references(:users)
        Post.includes(:user).where(user: { name: "x" })
        Post.where.not("users.name" => "x").includes(:user).order(:id)
        Post.includes(:user).where(users: { name: "x" }).references(:users)
        Post.includes(:user).where(user: { name: "x" }).joins(:user)
        Post.includes(:user).where(user: user, views: 1)
        Post.where(user: { name: "x" })
        Room.includes(rooms: :memberships).where(memberships: { id: 1 }) #> models.includes_condition
        Post.create_with(views: 1).find_or_create_by!(title: "x")
        user.posts.create_with(views: 1).create_or_find_by(title: "x")
        Post.select("posts.*, users.name")
        user.posts.select("title AS x")
        Post.select(:id, "title")
        list.select("a b")
        Post.group(:user_id).count
        Post.where(views: 1).group("LOWER(title)", :id).having("COUNT(*) > ?", 1).order(count_all: :desc).limit(3).sum(:views)
        Post.joins(:user).group(:user).maximum(:views).each { |user, views| puts user, views }
        Post.group(:user_id)
        Post.group(:user_id).pluck(:user_id)
        Post.where(views: 1).group(:id).order(:id).limit(2).to_a
        Post.group(:id).with_users.count
        Post.select(:id).group(*ids).having("COUNT(*) > 1").first
        counts = Post.group(:user_id)
        counts = counts.having("COUNT(*) > 1") if list
        counts.count
        rows = Post.group(:id)
        rows.each { |post| post }
        match.group
        Post.uncached { nil }
        Post.find_each { |post| post }
        Post.find_each(batch_size: 10, start: 5, &:touch)
        Post.find_each.with_index { nil }
        Post.find_each.lazy #> models.batches
        Post.find_in_batches(cursor: :views) { nil } #> models.batches
        Post.in_batches.delete_all
        Post.in_batches(of: 10) { nil }
        Post.in_batches.with_index { nil } #> models.batches
        Post.where(id: 1).sole
        Post.sanitize_sql_like("x")
        ActiveRecord::Base.sanitize_sql_like("x")
        Post.sanitize_sql_array(["title = '%s'", "x"]) #> models.sanitize_sql
        sanitize_sql_array(["title LIKE '%s' OR id = ?", 1])
        Post.connection.execute("SELECT 1")
        Post.connection.raw_connection #> models.connection
        ActiveRecord::Base.connection_pool.with_connection { nil } #> models.connection
        ActiveRecord::Base.with_connection { |own| own.select_value("SELECT 1") }
        Post.find_by_sql(["SELECT * FROM posts WHERE id = ?", 1])
        Post.count_by_sql("SELECT COUNT(*) FROM posts")
        Post.limit(3).first
        Post.limit(3).first(2)
        Post.first(2)
        Post.last(2)
        Post.last
        list.first(2)
        user.posts.map(&:id)
        user.posts.in_order_of(:id, [1]).map(&:id)
        user.posts.to_a.map(&:id)
        user.posts.each { |post| post }
        list.map(&:id)
        User.preload(:rich_text_bio) #> models.rich_text_preload
        User.includes(:avatar_attachment) #> models.attachment_preload
        User.includes(:posts)
      end

      def ordering(sort)
        Post.order(:views, id: :desc)
        Post.order("views DESC, posts.id", "LOWER(title) NULLS LAST")
        Post.order(users: { name: :asc }, "posts.id" => :desc)
        Post.order(Arel.sql("views * 2 DESC"))
        Post.order(sort)
        Post.order("#{sort} DESC")
        Post.order("views * 2 DESC") #> models.order
        Post.order("COALESCE(title, '')") #> models.order
        Post.order("FIELD(id, #{sort})") #> models.order
        Post.order("LOWER(title)" => :desc) #> models.order
        Post.order(:views, [:id, "views + 1"]) #> models.order
        Post.reorder(Arel.sql("title").desc)
        Post.order(Arel.star.count.desc)
        Post.select(Arel.sql("LENGTH(title)"))
        Post.where(Post.arel_table[:views].gt(3).or(arel_table[:title].matches("a%")))
        Post.where(Post.where(id: 1).arel.exists)
        Post.select(:id, Post.where(id: 1).select(:id).arel.as("own"))
        Post.arel_table.project(Arel.star) #> models.sql_builder
        Post.where(arel_table[:data].contains("a")) #> models.sql_builder
        Post.joins(Arel.sql("x")) #> models.sql_builder
        Post.order(Arel::Nodes::Case.new) #> models.order models.sql_builder
        Post.where(id: 1).arel.join_sources #> models.sql_builder
      end

      def rewriting(list, hash)
        Post.joins(:user).merge(User.active)
        User.joins(:posts).merge(Post.with_users) #> models.merge
        User.joins(:posts).merge(Post.where(views: 1).select(:id)) #> models.merge
        Post.where(views: 1).merge(Post.with_users)
        Post.where(views: 1).merge(list.except(:order))
        hash.merge({ a: 1 })
        hash.merge(hash.except(:a))
        Post.where(id: 1).excluding(self)
        user.posts.without(self)
        hash.without("a")
        LIMITS.excluding(list)
        Post.order(:id).reorder(:views)
        Post.where(id: 1).rewhere(id: 2).unscope(:order, where: :id)
        Post.unscoped.where(id: 1)
        Post.unscoped { nil }
        Post.reselect(:id)
        Post.where(id: 1).unscope(:group)
        Post.where(id: 1).unscope(:nothing) #> models.reorder
      end

      def reused(old)
        base = Post.where(views: 1)
        base.where(id: 1)
        base.where(id: 2)
        other = Post.where(views: 1)
        other = other.where(id: 1) if old
        other.where(id: 2)
      end

      def writing
        update(views: 1)
        update!(views: 1)
        Post.destroy_by(views: 1)
        Post.where(views: 1).first_or_create!(title: "x")
        save!
        save(touch: false) #> models.save_option
        Post.destroy(1)
        Post.update(1, views: 2)
        Post.update(views: 2) #> models.class_write
        Post.update([1, 2], [{ views: 1 }, { views: 2 }]) #> models.class_write
        Post.update!(1, views: 2) #> models.class_write
        Post.insert({ views: 1 })
        Post.insert({ views: 1 }, unique_by: :id) #> models.class_write
        Post.insert_all([{ views: 1 }])
        Post.where(id: 1).update_all("views = views + 1")
        Post.where(id: 1).update_all(["views = ?", 1])
        Post.upsert({ id: 1 }, unique_by: :id)
        Post.upsert({ id: 1 })
        Post.upsert({ id: 1 }, returning: :id)
        user.posts.upsert({ id: 1 })
        user.drafts.upsert({ id: 1 }, unique_by: :id)
        Post.no_touching { nil } #> models.no_touching
        becomes(Room) #> models.becomes
        value = with_lock { 1 }
        with_lock("FOR UPDATE NOWAIT") { value } #> models.transaction_option
        title_changed?
        title_changed?(from: "a") #> models.dirty
        association(:user).target = nil
        association(:user).loaded?
        association(:user).klass #> models.reflection
        Current.set(user: nil) { nil } #> models.current_set
        broadcast_append_to :posts #> models.broadcast
      rescue ActiveRecord::RecordNotFound, ActiveRecord::SoleRecordExceeded
        nil
      rescue ActiveRecord::QueryCanceled #> models.error_class
        nil
      end

      def files(path)
        user.avatar.attach(io: File.open(path), filename: "a") #> models.attachment_io
        user.avatar.attach(path)
        user.avatar.open { nil } #> models.attachment_io
        File.open(path) { nil }
        user.avatar.variant(:small) #> models.attachment_variants
        user.avatar.variant(resize_to_limit: [1, 1])
        user.avatar.previewable? #> models.attachment_preview
        ActiveStorage::Blob.new #> models.storage_class
      end

      def calls
        ActiveModel::Type::Boolean.new.cast("1")
        ActiveModel::Type::Decimal.new.cast("1") #> models.type_cast
        BCrypt::Password.new("x") #> models.bcrypt
        Nokogiri::HTML("x") #> models.gem_class
        Stamps::Client.new #> models.unknown_constant
        SVG::Graph.new #> models.unknown_constant
        Set.new
        Tool.new
        LIMIT
        Net::HTTP.get("a", "/") #> models.http
        ApplicationController.render("x") #> models.render
        Rails.application.routes.url_helpers.root_path #> models.url_helpers
        Rails.logger.info("x")
        Rails.cache.fetch("x") { 1 } #> models.rails_cache
        Rails.env.production?
        Rails.configuration.x #> models.rails_config
        Rails.root.join("x") #> models.rails_root
        Rails.application.message_verifier(:a) #> models.message_verifier
        Mime::Type.lookup("text/html") #> models.mime_type
      end
    end
  RUBY
  "extras/tool.rb" => "class Tool\nend\n",
  "app/controllers/posts_controller.rb" => <<~'RUBY',
    class PostsController < ApplicationController
      def index
        @posts = Post.where(user: @user)
        @names = @posts.map(&:title)
        @post.update!(title: "x")
        Rails.logger.info("x")
      rescue ActiveRecord::RecordNotFound
        head :not_found
      end
    end
  RUBY
}.freeze

APPLICATIONS = { database: PORT_DATABASE, declarations: PORT_DECLARATIONS, code: PORT_CODE }.freeze

# The findings about +files+ as marks, and the facts.
def scan_application(files)
  PortMarks.with_application(files) do |source|
    scan = ModelScan.new(source)
    marks = PortMarks.of_findings(scan.run)
    raise "unread: #{source.unread}" if source.unread.any?

    [marks, scan.facts]
  end
end

test "names that are not UTF-8, and a join table whose name is computed" do
  files = { "app/models/a.rb" => <<~'MODEL', "db/schema.rb" => <<~'SCHEMA' }
    class A < ApplicationRecord
      has_one_attached :b
      after_create :"\xff"
      scope :c, -> { includes(:"\xff") }
    end
  MODEL
    ActiveRecord::Schema[8.0].define do
      create_join_table :a, NAME
      create_join_table :b, :a
      create_join_table :a, NAME, table_name: "named"
      create_table("\xff") { |t| t.string "\xff" }
    end
  SCHEMA
  PortMarks.with_application(files) do |source|
    scan = ModelScan.new(source)
    scan.run
    assert_equal 3, scan.facts[:tables]
    # Prism 1.0 and later refuse such a Symbol, as Ruby does.
    assert_equal [], source.unread.values.grep_v(/invalid symbol\z/)
  end
end

test "a source is UTF-8, whatever its first comment says" do
  text = "# encoding: %s\nclass A < ApplicationRecord\n  scope :a, -> { unscope(:\"\u00E9\") }\nend\n"
  %w[binary euc-jp none].each do |name|
    PortMarks.with_application("app/models/a.rb" => format(text, name)) do |source|
      found = ModelScan.new(source).run.find { |finding| finding.rule.id == "models.reorder" }
      assert_equal [{}, "unscope(:\"\u00E9\")"], [source.unread, found.text]
    end
  end
end

test "SQL objects are at their own lines, after text outside ASCII too" do
  sql = (1..5_000).map { |n| "-- \u00E9\nCREATE TRIGGER t#{n} ON x;\n" }.join
  PortMarks.with_application("db/structure.sql" => sql) do |source|
    found = ModelScan.new(source).run.select { |finding| finding.rule.id == "database.trigger" }
    assert_equal [5_000, 2, 10_000], [found.size, found.first.line, found.last.line]
  end
end

ADAPTER_RULES = /database\.adapter|database\.postgresql/

APPLICATIONS.each do |name, files|
  test "#{name}: each line gets the rules it is marked with, and no other line gets one" do
    found = scan_application(files).first.grep_v(ADAPTER_RULES)
    marked = PortMarks.of_files(files)
    assert_equal [], marked - found
    assert_equal [], found - marked
  end
end

test "facts: tables, models, adapter and transactions" do
  _, facts = scan_application(PORT_DATABASE)
  assert_equal 10, facts[:tables]
  assert_equal "sqlite3", facts[:adapter]
  assert_equal %w[action_text_rich_texts active_storage_blobs], facts[:framework_tables]
  assert_equal 3, facts[:transactions]
  assert_equal [{ path: "app/models/blog_label.rb", name: "BlogLabel", table: "blog_labels", sti: false },
                { path: "app/models/post.rb", name: "Post", table: "posts", sti: false }], facts[:models]
end

test "facts: the table of a model with a prefix, a name of its own or a parent" do
  _, facts = scan_application(PORT_DECLARATIONS)
  tables = facts[:models].to_h { |model| [model[:name], [model[:table], model[:sti]]] }
  assert_equal ["tenants", false], tables["Account"]
  assert_equal ["push_subscriptions", false], tables["Push::Subscription"]
  assert_equal ["users", true], tables["Admin"]
  assert_equal ["rooms", true], tables["Rooms::Open"]
  assert_equal true, tables["Rooms::Export"].last
end

# What the adapter's rules say of an application with these files.
def adapter_of(files)
  marks, facts = scan_application(files)
  [facts[:adapter], marks.grep(ADAPTER_RULES)]
end

test "the adapter comes from the production section, a sample, or the Gemfile" do
  config = "development:\n  adapter: sqlite3\nproduction:\n  adapter: "
  assert_equal ["mysql2", []], adapter_of("config/database.yml" => "#{config}trilogy\n")
  assert_equal ["postgresql", ["config/database.yml:4 database.postgresql"]],
               adapter_of("config/database.yml" => "#{config}postgresql\n")
  assert_equal ["oracle", ["config/database.yml:4 database.adapter"]],
               adapter_of("config/database.yml" => "#{config}oracle\n")
  assert_equal ["mysql2", []], adapter_of("config/database.yml.sample" => "production:\n  adapter: mysql2\n")
  assert_equal ["postgresql", ["Gemfile:1 database.postgresql"]], adapter_of("Gemfile" => "gem \"pg\"\n")
  assert_equal ["", ["Gemfile:1 database.adapter_unknown"]],
               adapter_of("Gemfile" => "gem \"pg\"\ngem \"sqlite3\"\n")
end

test "a transaction is told to be immediate only where Rails begins it so" do
  model = "class Post < ApplicationRecord\n  def x\n    transaction { 1 }\n  end\nend\n"
  sqlite = { "config/database.yml" => "production:\n  adapter: sqlite3\n", "app/models/post.rb" => model }
  told = ["app/models/post.rb:3 database.immediate"]
  immediate = ->(files) { scan_application(files).first.grep(/immediate/) }
  assert_equal [], immediate.call(sqlite.merge("Gemfile.lock" => "    rails (7.2.1)\n"))
  assert_equal told, immediate.call(sqlite.merge("Gemfile.lock" => "    rails (8.0.1)\n"))
  mysql = { "config/database.yml" => "production:\n  adapter: mysql2\n" }
  assert_equal [], immediate.call(sqlite.merge("Gemfile.lock" => "    rails (8.0.1)\n").merge(mysql))
end

test "the tables come from structure.sql or the migrations when there is no schema.rb" do
  sql = "CREATE TABLE `posts` (\n  id integer\n);\nCREATE TABLE schema_migrations (version text);\n" \
        "CREATE TRIGGER posts_ai AFTER INSERT ON posts BEGIN SELECT 1; END;\n"
  marks, facts = scan_application("db/structure.sql" => sql)
  assert_equal [1, :structure], facts.values_at(:tables, :tables_from)
  assert_equal ["db/structure.sql:1 database.structure_sql", "db/structure.sql:5 database.trigger"],
               marks.grep(/structure/)

  migration = <<~'RUBY'
    class CreatePosts < ActiveRecord::Migration[8.1]
      def up
        create_table :posts do |t|
          t.string :title
        end
        create_table :drafts
        drop_table :drafts
        rename_table :posts, :articles
      end

      def down
        drop_table :articles
      end
    end
  RUBY
  _, facts = scan_application("db/migrate/20260101000000_create_posts.rb" => migration,
                              "app/models/article.rb" => "class Article < ApplicationRecord\nend\n")
  assert_equal [1, :migrations], facts.values_at(:tables, :tables_from)
  assert_equal :none, scan_application({}).last[:tables_from]
  assert_equal :schema, scan_application(PORT_DATABASE).last[:tables_from]
  assert_equal "articles", facts[:models].first[:table]
end

test "every rule about models and the database has a line in the applications above" do
  tested = %w[database.postgresql database.adapter database.adapter_unknown database.structure_sql]
  assert_equal tested, PortMarks.missing("database.", *APPLICATIONS.values)
  assert_equal [], PortMarks.missing("models.", *APPLICATIONS.values)
end

test "a join table goes by the model that declares it, and by the class of class_name:" do
  joins = %w[articles_posts articles_tags drafts_posts labels_posts notes_tags posts_related posts_tags]
  tables = joins.map { |name| "  create_table \"#{name}\", id: false do |t|\n    t.integer \"post_id\"\n  end\n" }
  files = {
    "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n#{tables.join}end\n",
    "app/models/post.rb" => "class Post < ApplicationRecord\n  include Tagged\n" \
                            "  has_and_belongs_to_many :related, class_name: \"Article\"\n" \
                            "  has_and_belongs_to_many :labels\nend\n",
    "app/models/article.rb" => "class Article < ApplicationRecord\nend\n",
    "app/models/note.rb" => "class Note < ApplicationRecord\nend\n",
    "app/models/concerns/tagged.rb" => "module Tagged\n  extend ActiveSupport::Concern\n  included do\n" \
                                       "    has_and_belongs_to_many :tags\n  end\nend\n"
  }
  PortMarks.with_application(files) do |application|
    found = Cybertrain::CLI::Port::ModelScan.new(application).run.select { |f| f.rule.id == "database.no_id" }
    named = found.map { |finding| joins[(finding.line - 2) / 3] }
    assert_equal %w[articles_tags drafts_posts notes_tags posts_related], named
  end
end

test "self.primary_key is reported when it is not the key gen would read" do
  files = {
    "db/schema.rb" => <<~'RUBY',
      ActiveRecord::Schema[8.1].define(version: 1) do
        create_table "codes", primary_key: "code", id: :string, force: :cascade do |t|
          t.string "name"
        end
        create_table "settings", id: false, force: :cascade do |t|
          t.string "key"
        end
        create_table "counts", id: false, force: :cascade do |t|
          t.integer "number"
        end
        create_table "orders", force: :cascade do |t|
          t.string "number"
        end
      end
    RUBY
    "app/models/code.rb" => "class Code < ApplicationRecord\n  self.primary_key = :code\n  self.implicit_order_column = \"name\"\nend\n",
    "app/models/setting.rb" => "class Setting < ApplicationRecord\n  self.primary_key = \"key\"\nend\n",
    "app/models/count.rb" => "class Count < ApplicationRecord\n  self.primary_key = \"number\"\nend\n",
    "app/models/order.rb" => "class Order < ApplicationRecord\n  self.primary_key = \"number\"\nend\n"
  }
  PortMarks.with_application(files) do |application|
    found = Cybertrain::CLI::Port::ModelScan.new(application).run.map { |f| [f.rule.id, f.path, f.line] }
    found.reject! { |id, _| id == "database.adapter_unknown" }
    assert_equal [["database.no_id", "db/schema.rb", 8], ["models.primary_key", "app/models/count.rb", 2],
                  ["models.primary_key", "app/models/order.rb", 2]], found.sort
  end
end

Cybertrain::Test.run!
