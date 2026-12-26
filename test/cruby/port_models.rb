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
      create_table "active_storage_blobs", id: :uuid, force: :cascade do |t|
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
      create_table "events", id: :uuid, force: :cascade do |t| #> database.key_type
        t.string "kind"
      end
      create_table "posts_tags", id: false, force: :cascade do |t| #> database.no_id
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
    class CreatePosts < ActiveRecord::Migration[8.1] #> database.migration
      def change
        create_table :posts do |t|
          t.string :title
        end
        change_table :posts do |t| #> database.migration_step
          t.integer :views
        end
        add_index :posts, :title
        execute "CREATE VIRTUAL TABLE post_index USING fts5(title)"
        execute "CREATE TRIGGER posts_ai AFTER INSERT ON posts BEGIN SELECT 1; END" #> database.trigger
      end
    end
  RUBY
  "config/initializers/functions.rb" => <<~'RUBY',
    connection.create_function("fold", 1) { |f, text| f.result = text.downcase } #> database.sql_function
  RUBY
  "app/models/application_record.rb" => <<~'RUBY',
    class ApplicationRecord < ActiveRecord::Base #> models.base_class
      primary_abstract_class
      scope :newest, -> { order(id: :desc) } #> models.base_class_body
    end
  RUBY
  "app/models/post.rb" => <<~'RUBY',
    class Post < ApplicationRecord #> models.superclass
      def self.import(rows)
        transaction do #> database.immediate
          rows.each { |row| create!(row) }
        end
        connection.raw_connection.transaction { nil } #> models.connection
        transaction(isolation: :serializable) { nil } #> database.immediate models.transaction_option
        transaction(requires_new: true) { nil } #> database.immediate
        current_transaction.after_commit { nil } #> models.transaction_hook
      end
    end
  RUBY
}.freeze

PORT_DECLARATIONS = {
  "app/models/application_record.rb" => <<~'RUBY',
    class ApplicationRecord < ActiveRecord::Base #> models.base_class
      primary_abstract_class
    end
  RUBY
  "app/models/account.rb" => <<~'RUBY',
    class Account < ApplicationRecord #> models.superclass
      self.table_name = "tenants" #> models.table_name
      self.primary_key = "code" #> models.primary_key
      self.ignored_columns = ["old"] #> models.class_setting
      self.locking_column = "version"

      class << self #> models.class_self
        def x = 1
      end

      include Comparable
      include Named
      include Pagy::Backend #> models.foreign_module
      include ActionText::Attachable #> models.embedded_content
      acts_as_tenant :owner #> models.foreign_macro
      named_by :title

      has_many :rooms
      has_many :rooms_open, -> { where(open: true) }, class_name: "Room" #> models.association_scope
      has_many :memberships do #> models.association_extension
        def x = 1
      end
      has_many :users, through: :memberships
      has_many :posts, through: :users #> models.nested_through
      has_many :logs, dependent: :destroy
      has_many :notes, dependent: :restrict_with_error #> models.association_restrict
      has_many :tags, inverse_of: :account #> models.association_option
      has_many :keys, class_name: "Api::Key" #> models.association_class
      has_many :bills, #> models.declaration_shape
        dependent: :destroy
      has_many(:cards) #> models.declaration_shape
      has_and_belongs_to_many :plans #> models.many_to_many
      has_one :profile
      belongs_to :owner, class_name: "User", default: -> { Current.user } #> models.association_default
      belongs_to :subject, polymorphic: true #> models.polymorphic
      belongs_to :record, polymorphic: true
      has_many :remarks, as: :record
      accepts_nested_attributes_for :logs, allow_destroy: true, reject_if: :all_blank
      accepts_nested_attributes_for :notes, reject_if: :empty_note? #> models.nested_attributes_option

      def add
        create_profile(name: "x") #> models.association_builder
        build_report
      end

      def build_report = 1
    end
  RUBY
  "app/models/concerns/named.rb" => <<~'RUBY',
    module Named
      def self.included(base) #> models.included_hook
        base.extend(ClassMethods)
      end

      module ClassMethods #> models.class_methods_module
        def named_by(name) = name
      end
    end
  RUBY
  "app/models/user.rb" => <<~'RUBY',
    class User < ApplicationRecord #> models.superclass
      validates :name, presence: true, uniqueness: { scope: :account_id },
        length: { maximum: 10 }
      validates :name, presence: true, if: :named?
      validates :name, presence: true, if: -> { named? } #> models.validation_lambda
      validate :name_is_free, if: -> { named? } #> models.validation_lambda
      validates_presence_of :name #> models.validates_of
      validates :avatar, presence: true #> models.attachment_validation
      validate :name_is_free, on: :create
      validate do #> models.validate_block
        errors.add(:name, "x")
      end

      before_save { |user| user.name = user.name.strip }
      before_save { self.name = name.strip } #> models.callback_self
      after_save :notify #> models.callback_method
      after_create -> { notify } #> models.callback_lambda
      after_save if: :named? do |user| #> models.callback_condition
        user.notify
      end
      after_commit(on: :create) { |user| user.notify }
      after_save :notify #> models.callback_method models.callback_twice
      around_save :timed #> models.callback_missing

      scope :recent, ->(n) { order(id: :desc).limit(n) }
      scope :by, -> name { where(name: name) } #> models.scope_shape
      scope :old, -> { #> models.scope_shape
        order(:id)
      }
      scope :newest_name, -> { recent(1).pick(:name) } #> models.scope_result models.typed_reader
      default_scope { order(:id) } #> models.default_scope

      enum :status, { active: 0, banned: 1 }
      enum :kind, %w[a b].index_by(&:itself) #> models.enum_values
      enum role: [:member, :admin] #> models.enum_keywords
      normalizes :name, with: ->(name) { name.strip }
      normalizes :email, with: -> { it.strip } #> models.normalizes
      attribute :imported, :boolean, default: false
      attribute :meta, :json #> models.attribute
      store_accessor :settings, :theme
      store :options, coder: JSON #> models.store
      has_json :flags, admin: false #> models.has_json
      encrypts :ssn, deterministic: true #> models.encrypts
      has_secure_token
      has_secure_password
      has_secure_password :pin, validations: false, reset_token: false
      has_secure_password :code, reset_token: { expires_in: 1.hour } #> models.secure_password
      generates_token_for :reset
      generates_token_for(:email, expires_in: 1.day) { |user| user.email }
      generates_token_for :login do #> models.token_block
        last_login_at
      end
      with_options presence: true do #> models.with_options
        validates :city
      end
      alias_attribute :nick, :name #> models.alias_attribute
      attr_readonly :email #> models.other_macro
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
      after_save :notify #> models.callback_method models.callback_twice
      scope :first_ones, -> { limit(3) }
      belongs_to :boss #> models.sti_declaration
      validates :name, presence: true
      validates :name, presence: true, if: :named? #> models.sti_declaration
    end
  RUBY
  "app/models/rooms/open.rb" => <<~'RUBY',
    class Rooms::Open < Room #> models.sti
    end
  RUBY
  "app/models/room.rb" => <<~'RUBY',
    class Room < ApplicationRecord #> models.superclass
      scope :opens, -> { where(type: "Rooms::Open") } #> models.sti
      scope :named, -> { where(name: "Other::Open") }
    end
  RUBY
  # Ruby looks a superclass up from the module around the class, and
  # `class Rooms::Export < Export` names another class than itself.
  "app/models/export.rb" => <<~'RUBY',
    class Export < ApplicationRecord #> models.superclass
    end
  RUBY
  "app/models/rooms/export.rb" => <<~'RUBY',
    class Rooms::Export < Export #> models.sti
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
      include ::Eventable #> models.concern_include
    end
  RUBY
  "app/models/push.rb" => <<~'RUBY',
    module Push
      def self.table_name_prefix #> models.table_name
        "push_"
      end
    end
  RUBY
  "app/models/push/subscription.rb" => <<~'RUBY',
    class Push::Subscription < ApplicationRecord #> models.superclass models.namespaced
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
      include ActiveModel::Model #> models.active_model
      attr_accessor :name
    end
  RUBY
  "app/validators/name_validator.rb" => <<~'RUBY',
    class NameValidator < ActiveModel::EachValidator #> models.validator_class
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
    class User < ActiveRecord::Base #> models.superclass
      has_many :posts
      has_one_attached :avatar
      has_rich_text :bio
      scope :active, -> { where(active: true) }

      def self.names = active.map(&:name) #> models.relation_as_array
    end
  RUBY
  "app/models/room.rb" => <<~'RUBY',
    class Room < ActiveRecord::Base #> models.superclass
    end
  RUBY
  "app/models/current.rb" => <<~'RUBY',
    class Current < ActiveSupport::CurrentAttributes #> models.current
    end
  RUBY
  "app/models/post.rb" => <<~'RUBY',
    class Post < ActiveRecord::Base #> models.superclass
      belongs_to :user
      LIMIT = 3

      def conditions(from, ids, words)
        Post.where(user_id: user.id, views: 1..10)
        Post.where(user: user) #> models.where_record
        Post.where(published_at: 2.days.ago..) #> models.where_range
        Post.where(published_at: from..) #> models.where_range
        Post.where(views: from..)
        Post.where(id: from..)
        Post.where(other: from..) #> models.where_range_type
        Post.where(user_id: User.active) #> models.where_subquery
        Post.where(user_id: User.active.pluck_int(:id))
        Post.where("views > :n", n: 1) #> models.where_binds
        Post.where("id IN (?)", ids) #> models.where_binds
        Post.where("views > ? AND title = ?", 1, "a:b")
        Post.exists?(views: 1)
        Post.exists?(["views > ?", 1]) #> models.exists_condition models.where_binds
        Post.find_by_token_for(:edit, token)
        Post.where(views: 1).find_by_token_for(:edit, token) #> models.token
        Post.where(views: 1).exists?
        File.exists?("x")
      end

      def reading(list, hash)
        Post.pluck(:id) #> models.typed_reader
        Post.pluck(:id, :title)
        Post.maximum(:views) #> models.typed_reader
        list.sum
        Post.where(views: 1).pick(:title) #> models.typed_reader
        Post.pick(:id, :title)
        Post.where(views: 1).count(:title) #> models.count_column
        Post.count
        list.count(1)
        Post.where(views: 1).take #> models.relation_nth
        Post.order(:id).second #> models.relation_nth
        Post.where(views: 1).first! #> models.relation_nth
        list.second
        list.take(2)
        Post.find(1, 2) #> models.find_several
        Post.find([1, 2]) #> models.find_several
        Post.find(1)
        list.find(1, 2)
        Post.with(old: Post.where(views: 1)).from("old") #> models.query_missing
        Post.where(views: 1).strict_loading #> models.query_missing
        list.from(2)
        Post.group(:user_id) #> models.group
        match.group
        Post.order(:id)
        Post.order("views DESC, id")
        Post.order(views: :asc, id: :desc)
        Post.order("LOWER(title)") #> models.order
        Post.order(:views, :id) #> models.order
        Post.where_sql(arel_table) #> models.sql_builder
        Post.joins(:user).merge(User.active) #> models.merge
        hash.merge({ a: 1 })
        Post.where(id: 1).excluding(self) #> models.excluding
        Post.order(:id).reorder(:views) #> models.reorder
        Post.uncached { nil } #> models.uncached
        Post.find_each { |post| post }
        Post.find_each(batch_size: 10) { |post| post } #> models.batches
        Post.where(id: 1).sole #> models.query_missing
        Post.sanitize_sql_like("x") #> models.sanitize_sql
        Post.connection.execute("SELECT 1") #> models.connection
        Post.limit(3).first
        Post.limit(3).first(2) #> models.relation_first
        list.first(2)
        user.posts.map(&:id) #> models.relation_as_array
        user.posts.to_a.map(&:id)
        user.posts.each { |post| post }
        list.map(&:id)
        User.preload(:rich_text_bio) #> models.rich_text_preload
        User.includes(:avatar_attachment) #> models.attachment_preload
        User.includes(:posts)
      end

      def reused(old)
        base = Post.where(views: 1)
        base.where(id: 1)
        base.where(id: 2) #> models.relation_reused
        other = Post.where(views: 1)
        other = other.where(id: 1) if old
        other.where(id: 2)
      end

      def writing
        update(views: 1)
        update!(views: 1)
        Post.destroy_by(views: 1) #> models.record_write
        save!
        save(touch: false) #> models.save_option
        Post.destroy(1) #> models.class_write
        Post.insert({ views: 1 }) #> models.class_write
        Post.insert_all([{ views: 1 }])
        Post.where(id: 1).update_all("views = views + 1") #> models.update_all_sql
        Post.where(id: 1).update_all(views: 1)
        Post.upsert({ id: 1 }, unique_by: :id) #> models.upsert
        Post.upsert({ id: 1 }, conflict: [:id])
        Post.no_touching { nil } #> models.no_touching
        becomes(Room) #> models.becomes
        value = with_lock { 1 } #> models.with_lock_value
        with_lock { value }
        title_changed?
        title_changed?(from: "a") #> models.dirty
        association(:user) #> models.reflection
        Current.set(user: nil) { nil } #> models.current_set
        broadcast_append_to :posts #> models.broadcast
      rescue ActiveRecord::RecordNotFound #> models.error_class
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
        ActiveModel::Type::Boolean.new.cast("1") #> models.type_cast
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
        @posts = Post.where(user: @user) #> models.where_record
        @names = @posts.map(&:title) #> models.relation_as_array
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
  text = "# encoding: %s\nclass A < ApplicationRecord\n  scope :a, -> { reorder(\"\u00E9\") }\nend\n"
  %w[binary euc-jp none].each do |name|
    PortMarks.with_application("app/models/a.rb" => format(text, name)) do |source|
      found = ModelScan.new(source).run.find { |finding| finding.rule.id == "models.reorder" }
      assert_equal [{}, "reorder(\"\u00E9\")"], [source.unread, found.text]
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
  assert_equal 5, facts[:tables]
  assert_equal "sqlite3", facts[:adapter]
  assert_equal %w[action_text_rich_texts active_storage_blobs], facts[:framework_tables]
  assert_equal 3, facts[:transactions]
  assert_equal [{ path: "app/models/post.rb", name: "Post", table: "posts", sti: false }], facts[:models]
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

Cybertrain::Test.run!
