require "cybertrain/cli/port/rule"

module Cybertrain
  module CLI
    module Port
      # Models and the database. What a declaration may look like is what
      # cybertrain/generator/model_scan.rb accepts: it reads each as text.
      module Rules
        models = "docs/guide/models.md"
        associations = "docs/guide/associations.md"
        attachments = "docs/guide/attachments.md"

        # --- the database

        define "database.postgresql", :unsupported, :L,
               found: "a PostgreSQL database",
               write: "move the data to SQLite or MySQL 8.0 first; neither path can share or take over PostgreSQL",
               decide: "SQLite, MySQL 8.0, or keep what needs PostgreSQL in Rails",
               doc: "docs/guide/migrating-from-rails.md"
        define "database.adapter", :unsupported, :L,
               found: "a database that is neither SQLite nor MySQL",
               write: "move the data to SQLite or MySQL 8.0 first",
               decide: "SQLite or MySQL 8.0",
               doc: models
        define "database.adapter_unknown", :check, :S,
               found: "the database adapter is not written out in config/database.yml or the Gemfile",
               write: "SQLite and MySQL 8.0 are supported, one per application",
               doc: models
        define "database.second_database", :unsupported, :L,
               found: "a second database (`connects_to`, a schema file of its own)",
               write: "move its tables into the application's one database, or read it with a client of your own",
               decide: "one database, or keep this part in Rails",
               doc: models
        define "database.pragmas", :unsupported, :S,
               found: "`pragmas:` in config/database.yml",
               write: "drop them: the framework sets SQLite's pragmas itself (WAL, `synchronous = NORMAL`)",
               doc: "docs/guide/how-it-works.md"
        define "database.migration", :rewrite, :S,
               found: "`ActiveRecord::Migration[8.1]`",
               write: "`Cybertrain::Migration::Base`, same file name: `cybertrain test` builds its database from " \
                      "the migrations. In a database taken over from Rails their versions do not run again",
               doc: models
        define "database.migration_step", :rewrite, :M,
               found: "a migration step that is not offered (`change_table`, `create_join_table`, ...)",
               write: "`add_column` and `add_index` for each, or `execute` with the SQL",
               doc: models, marks: false
        define "database.structure_sql", :rewrite, :S,
               found: "db/structure.sql",
               write: "`cybertrain db schema` writes db/schema.rb from the database itself; triggers and views stay " \
                      "in the database and are not in that file",
               doc: models
        define "database.virtual_table", :rewrite, :L,
               found: "a virtual table (FTS5)",
               write: "keep it and query with SQL (`Cybertrain::DB.with`); leave the models of its helper tables " \
                      "unused. A new database needs `execute` in a migration",
               doc: "cybertrain/db/sqlite/dialect.rb"
        define "database.trigger", :rewrite, :M,
               found: "a trigger",
               write: "it stays in a database that is taken over; a new one needs `execute` in a migration, as " \
                      "db/schema.rb does not hold it",
               doc: models
        define "database.sql_function", :unsupported, :M,
               found: "an SQL function written in Ruby (`create_function`)",
               write: "compute the value in Ruby and keep it in a column",
               doc: "cybertrain/db/sqlite/connection.rb"
        define "database.key_type", :unsupported, :L,
               found: "a table whose `id` is not an integer (`id: :uuid`)",
               write: "an integer `id`, with the old key in a column of its own; without one the table gets no model",
               decide: "Convert the keys at the switch, or keep these tables in Rails",
               doc: models
        define "database.no_id", :rewrite, :M,
               found: "a table without an `id` column (`id: false`, `primary_key:`)",
               write: "it gets no model: reach it with `Cybertrain::DB.with`, or add an `id`",
               doc: models
        define "database.decimal", :check, :S,
               found: "a `decimal` column",
               write: "keep money in an integer column of minor units, or use `t.exact_decimal` (SQLite)",
               silent: "it reads as a Float, exact to 15 digits, not as a BigDecimal",
               doc: models
        define "database.time_column", :rewrite, :S,
               found: "a `time` column",
               write: "read it as text: `Time.iso8601`, or keep minutes in an integer column",
               silent: "it reads as the String Rails stored, `2000-01-01 09:30:00`",
               doc: models
        define "database.json_root", :rewrite, :M,
               found: "a json column that holds an Array",
               write: "`Cybertrain::Cast.array(Cybertrain::Cast.json_value(x.tags_before_type_cast))`, or an object " \
                      "with the Array under a key",
               silent: "its reader answers `{}`",
               doc: models
        define "database.column_name", :rewrite, :S,
               found: "a column named like a method of every record (`hash`, `errors`) or a keyword",
               write: "`record.hash_column` in Ruby; queries keep the column's name",
               silent: "`record.hash` answers Ruby's own method",
               doc: models
        define "database.immediate", :rewrite, :S,
               found: "a `transaction` that relies on `default_transaction_mode: immediate`",
               write: "`transaction(immediate: true)`",
               silent: "a transaction that reads first can fail with \"database is locked\" under load",
               doc: models

        # --- classes

        define "models.base_class", :rewrite, :S,
               found: "`class ApplicationRecord`", write: "delete the file",
               doc: "docs/guide/migrating-from-rails.md"
        define "models.base_class_body", :rewrite, :M,
               found: "code in `ApplicationRecord` or another abstract class",
               write: "a concern in app/models/concerns that each model includes",
               doc: associations
        define "models.superclass", :rewrite, :S,
               found: "`class Article < ApplicationRecord`", write: "`class Article`",
               doc: "docs/guide/migrating-from-rails.md"
        define "models.namespaced", :rewrite, :M,
               found: "a model in a namespace (`Push::Subscription`)",
               write: "the class of the table's name, in app/models itself: `PushSubscription` for " \
                      "`push_subscriptions`; rename its callers",
               doc: "cybertrain/generator/model_scan.rb"
        define "models.sti", :rewrite, :M,
               found: "an STI class in a namespace (`Rooms::Open < Room`)",
               write: "`OpenRoom` in app/models itself, and one `UPDATE rooms SET type`; from then on Rails cannot " \
                      "share the table",
               silent: "every row reads as a plain `Room`",
               doc: associations
        define "models.sti_declaration", :rewrite, :M,
               found: "an association, `validate`, `enum` or another declaration in an STI subclass",
               write: "move it to the table's model; a subclass takes scopes, callbacks, plain `validates` and methods",
               doc: associations
        define "models.table_name", :rewrite, :M,
               found: "`self.table_name =`, `table_name_prefix`",
               write: "delete it: the class is named after the table (`people` is `Person`); rename its callers",
               silent: "gen writes the model under the table's own name, and this line sets nothing",
               doc: "cybertrain/generator/model_naming.rb"
        define "models.primary_key", :unsupported, :L,
               found: "`self.primary_key =`",
               write: "an integer `id`; a table without one gets no model",
               decide: "Add an `id`, or keep the table in Rails",
               doc: models
        define "models.class_setting", :rewrite, :S,
               found: "`self.ignored_columns =`, `inheritance_column` and other class settings",
               write: "delete it: columns come from db/schema.rb, the STI column is `type`, and an order is written " \
                      "in the query",
               doc: associations
        define "models.current", :rewrite, :S,
               found: "`class Current < ActiveSupport::CurrentAttributes`",
               write: "`class Current < Cybertrain::CurrentAttributes`, `attribute` lines without `default:`",
               doc: "cybertrain/generator/current_scan.rb"
        define "models.current_method", :rewrite, :M,
               found: "an instance method of `Current`",
               write: "`def self.account`; a writer that sets a second attribute becomes a method that sets both",
               doc: "docs/design.md"
        define "models.current_set", :unsupported, :S,
               found: "`Current.set`, `resets`, `before_reset`",
               write: "assign, and set the old value back in `ensure`",
               doc: "docs/design.md"
        define "models.class_self", :rewrite, :S,
               found: "`class << self` in a model", write: "`def self.x`",
               silent: "the generator does not read the block",
               doc: "cybertrain/generator/model_scan.rb"
        define "models.class_methods_module", :rewrite, :S,
               found: "`module ClassMethods` in a concern", write: "`class_methods do`",
               doc: "cybertrain/generator/concern_scan.rb"
        define "models.included_hook", :rewrite, :S,
               found: "`def self.included(base)`", write: "`extend ActiveSupport::Concern` and `included do`",
               silent: "the generator does not read the hook's declarations",
               doc: "cybertrain/generator/concern_scan.rb"
        define "models.active_model", :unsupported, :M,
               found: "`ActiveModel::Model`, `Validations` and others on a plain class",
               write: "by hand: `attr_accessor`, `initialize`, and `valid?` with an Array of errors",
               doc: "docs/guide/how-it-works.md"
        define "models.foreign_module", :check, :M,
               found: "an `include` or `extend` of a module that a gem or Rails defines",
               write: "gems do not load here: write out the methods the model uses",
               doc: "docs/guide/migrating-from-rails.md"
        define "models.foreign_macro", :check, :M,
               found: "a class-level call that neither CyberTrain nor the application defines",
               write: "a gem's macro, most likely: write out what it adds to the model",
               doc: "docs/guide/migrating-from-rails.md"

        # --- associations

        define "models.association_scope", :rewrite, :M,
               found: "a scope lambda on an association",
               write: "chain on the relation, in a method: `def latest_comments = comments.order(:id)`",
               doc: associations
        define "models.association_extension", :rewrite, :M,
               found: "a block of methods on an association",
               write: "methods of the owner: `room.grant_to(users)`, not `room.memberships.grant_to(users)`",
               doc: associations
        define "models.association_default", :rewrite, :S,
               found: "`belongs_to ..., default:`",
               write: "`before_validation { |r| r.creator_id = Current.user.id if r.creator_id.to_i == 0 }`",
               doc: associations
        define "models.association_restrict", :rewrite, :M,
               found: "`dependent: :restrict_with_error`, `:restrict_with_exception`, `:destroy_async`",
               write: "without `dependent:` a foreign key refuses the delete; a check in the action gives the message",
               doc: associations
        define "models.association_option", :rewrite, :S,
               found: "an association option that is not offered (`inverse_of:`, `autosave:`, `primary_key:`, ...)",
               write: "drop it, or write a method for what it did; the generator names the options it takes",
               doc: associations
        define "models.association_class", :rewrite, :S,
               found: "`class_name:` with a namespace",
               write: "the flat class name: `class_name: \"PushSubscription\"`",
               doc: "cybertrain/generator/model_scan.rb"
        define "models.declaration_shape", :rewrite, :S,
               found: "a declaration over several lines or in parentheses",
               write: "one line: `has_many :comments, dependent: :destroy`",
               doc: "cybertrain/generator/model_scan.rb"
        define "models.nested_through", :rewrite, :M,
               found: "`has_many through:` an association that is itself a `through:`",
               write: "a method: `Message.where(\"messages.room_id IN (SELECT room_id FROM memberships WHERE " \
                      "user_id = ?)\", id)`",
               doc: associations
        define "models.polymorphic", :rewrite, :M,
               found: "a polymorphic `belongs_to` that no model answers with `as:`",
               write: "`has_many ..., as: :record` or `has_one` in every model it can point to; the generator stops " \
                      "without one",
               doc: associations
        define "models.many_to_many", :rewrite, :L,
               found: "`has_and_belongs_to_many`",
               write: "a join model with an `id` column, and `has_many ..., through:`",
               doc: associations
        define "models.nested_attributes_option", :rewrite, :M,
               found: "`accepts_nested_attributes_for` with a lambda, a method or `limit:`",
               write: "`reject_if: :all_blank`, or drop the entries in the action",
               doc: associations
        define "models.association_builder", :rewrite, :S,
               found: "`create_profile`, `build_profile` of a `has_one` or `belongs_to`",
               write: "`Profile.create!(user_id: id, ...)`",
               doc: associations

        # --- validations and callbacks

        define "models.validates_of", :rewrite, :S,
               found: "`validates_presence_of` and its kin", write: "`validates :title, presence: true`",
               doc: models
        define "models.validation_lambda", :rewrite, :S,
               found: "a lambda or a list in `if:`, `unless:`, `in:` of a validation",
               write: "name one method: `validates ..., if: :published?`",
               doc: models
        define "models.validate_block", :rewrite, :S,
               found: "`validate do ... end`", write: "`validate :name`, and the method",
               doc: models
        define "models.concern_include", :rewrite, :S,
               found: "`include ::Name` in a concern", write: "`include Name`; a concern of the same name in a " \
                                                              "namespace gets another one first",
               doc: "cybertrain/generator/concern_scan.rb"
        define "models.validator_class", :rewrite, :S,
               found: "`ActiveModel::Validator`, `ActiveModel::EachValidator`",
               write: "`Cybertrain::RecordValidator`, `Cybertrain::EachValidator`, in app/validators",
               doc: models
        define "models.attachment_validation", :check, :S,
               found: "`validates` on an attached file",
               write: "`validate :cover_attached`, and a method that adds the error: no guide shows a rule on an " \
                      "attachment",
               doc: models
        define "models.callback_method", :rewrite, :S,
               found: "a callback that names a method (`after_save :notify`)",
               write: "`after_save { |r| r.notify }`, and `notify` public",
               doc: "docs/compatibility.md"
        define "models.callback_lambda", :rewrite, :S,
               found: "a callback given a lambda or an object",
               write: "`after_create_commit { |message| message.room.push_later }`",
               doc: "docs/compatibility.md"
        define "models.callback_self", :rewrite, :S,
               found: "a callback block that uses `self`",
               write: "`before_create { |r| r.code = Code.new }`",
               silent: "in the compiled program the block's `@x` reads nil",
               doc: "docs/compatibility.md"
        define "models.callback_condition", :rewrite, :S,
               found: "`if:`, `unless:` on a callback, or `on:` on another than `after_commit`",
               write: "test inside the block; `on: :create` of a validation callback is `if r.new_record?`",
               doc: models
        define "models.callback_twice", :rewrite, :S,
               found: "a callback declared again, in the class or in a subclass",
               write: "declare it once",
               silent: "it runs twice: Rails keeps the last declaration alone",
               doc: associations
        define "models.callback_missing", :rewrite, :M,
               found: "`around_save`, `after_initialize`, `after_find`, `skip_callback` and others",
               write: "a `before_` and an `after_` callback, or a method that callers use in place of `new` or `save`",
               doc: "cybertrain/model.rb"

        # --- the other declarations

        define "models.scope_shape", :rewrite, :S,
               found: "a scope over several lines, with keywords or with `lambda`",
               write: "one line, `scope :recent, ->(n) { ... }`, or a class method",
               doc: models
        define "models.scope_result", :check, :M,
               found: "a scope that answers something other than a relation",
               write: "a class method",
               doc: models
        define "models.default_scope", :rewrite, :M,
               found: "`default_scope`", write: "a scope that the callers name",
               doc: "cybertrain/model.rb"
        define "models.enum_values", :rewrite, :S,
               found: "an `enum` whose labels are computed or over several lines",
               write: "one line of literals: `enum :role, { member: 0, admin: 1 }`",
               doc: models
        define "models.enum_keywords", :rewrite, :S,
               found: "`enum role: [...]`", write: "`enum :role, [...]`",
               doc: models
        define "models.normalizes", :rewrite, :S,
               found: "`normalizes` with `it`, a method or several lines",
               write: "`normalizes :email, with: -> email { email.strip.downcase }`",
               doc: models
        define "models.attribute", :rewrite, :S,
               found: "`attribute` without a type, with another type or a lambda default",
               write: "`attribute :name, :integer, default: 0`; an override of a column's type becomes a method",
               doc: models
        define "models.store", :rewrite, :M,
               found: "`store`, `serialize`, `store_accessor` with a prefix",
               write: "a json column and `store_accessor :settings, :theme`; data stored as YAML is converted first",
               doc: models
        define "models.has_json", :rewrite, :M,
               found: "`has_json`",
               write: "`store_accessor :settings, :theme`, and a reader for each key with its default",
               doc: models
        define "models.encrypts", :rewrite, :L,
               found: "`encrypts`",
               write: "the same line without options, after Rails has decrypted the values; a migration encrypts " \
                      "them again. There is no `deterministic: true`, so the column cannot be searched",
               doc: models
        define "models.secure_password", :rewrite, :S,
               found: "`has_secure_password` with a computed option, or `reset_token: { expires_in: }`",
               write: "`validations:` and `reset_token:` take true or false; for a reset link of another life, " \
                      "`reset_token: false` and `generates_token_for :password_reset, expires_in: 3600`",
               doc: "docs/guide/authentication.md"
        define "models.bcrypt", :rewrite, :S,
               found: "`BCrypt::Password`", write: "`Cybertrain::Password.verify?(password, digest)`",
               doc: models
        define "models.token_block", :rewrite, :S,
               found: "`generates_token_for` whose block reads the record as `self`",
               write: "a block that takes it: `generates_token_for(:email) { |user| user.email }`",
               silent: "links that Rails sent stop working: CyberTrain signs with a key of its own",
               doc: "docs/guide/authentication.md"
        define "models.token", :rewrite, :M,
               found: "`signed_id`, `find_signed`, `find_by_token_for` on a relation",
               write: "`Cybertrain::Token.issue(purpose, id, seconds, bound_to)` and `Token.valid?`; links sent by " \
                      "Rails stop working",
               doc: "cybertrain/token.rb"
        define "models.with_options", :rewrite, :S,
               found: "`with_options`", write: "the options on each line",
               silent: "the generator does not read the lines inside it",
               doc: "cybertrain/generator/model_scan.rb"
        define "models.alias_attribute", :rewrite, :S,
               found: "`alias_attribute`", write: "`def subject = title`; queries take the column",
               doc: "cybertrain/model.rb"
        define "models.other_macro", :rewrite, :M,
               found: "`attr_readonly`, `composed_of` and others", write: "methods of the model",
               doc: "cybertrain/model.rb"
        define "models.broadcasts", :rewrite, :S,
               found: "`broadcasts_refreshes`, `broadcasts_to`",
               write: "`after_commit { |r| Cybertrain::Stream.broadcast_refresh_to(...) }`",
               doc: "docs/guide/realtime.md"

        # --- attached files and rich text

        define "models.attachment_variants", :rewrite, :S,
               found: "named variants (`has_one_attached :avatar do |a|`)",
               write: "a method: `def avatar_square = avatar.variant(resize_to_limit: [512, 512])`; change " \
                      "`variant(:square)` where it is called",
               doc: attachments
        define "models.attachment_option", :rewrite, :S,
               found: "an option of `has_one_attached` or `has_rich_text` other than `dependent:`",
               write: "drop it: one service holds every file",
               doc: attachments
        define "models.attachment_io", :rewrite, :M,
               found: "an attachment read or written as an IO (`attach(io: file)`, `blob.open`, `purge_later`)",
               write: "bytes in a String: `attach(io: File.binread(path), filename: ...)`, `download`, `purge`",
               doc: attachments
        define "models.attachment_preview", :unsupported, :L,
               found: "previews and other analysis of videos and PDFs",
               write: "drop it, or run ffmpeg from a job",
               decide: "Run ffmpeg from a job, or drop",
               doc: attachments
        define "models.storage_class", :rewrite, :M,
               found: "a class of Active Storage",
               write: "`Cybertrain::Storage::Blob`, or the attachment's own methods",
               doc: attachments
        define "models.embedded_content", :unsupported, :L,
               found: "content embedded in rich text (`ActionText::Attachable`, `attachables`, `to_trix_html`)",
               write: "drop it, or write it in plain text and look it up when it is shown",
               decide: "Plain text (mentions as `@name`), or keep the composer in Rails; stored messages are converted",
               doc: attachments
        define "models.rich_text_preload", :rewrite, :S,
               found: "`with_rich_text_body`", write: "drop it: each record reads its text with one query",
               doc: attachments
        define "models.attachment_preload", :rewrite, :S,
               found: "`includes(avatar_attachment: :blob)`",
               write: "`with_attached_avatar` on the model that has the file",
               doc: attachments

        # --- queries

        define "models.typed_reader", :rewrite, :S,
               found: "`pluck(:id)`, `pick(:id)`, `sum(:x)`, `maximum(:x)` of one column",
               write: "`pluck_int`, `pluck_str` or `ids`, with `limit(1)` and `.first` for `pick`; `sum_int`, " \
                      "`maximum_int`, `maximum_time`; `map` on an Array",
               doc: models
        define "models.group", :rewrite, :M,
               found: "`group`, `having`",
               write: "`count_by(:kind)`, `sum_int_by(:kind, :value)` with `having_sql`, or SQL with " \
                      "`Cybertrain::DB.with`",
               doc: models
        define "models.where_range", :rewrite, :S,
               found: "`where` with a Range of anything but Integers",
               write: "`where_between(:created_at, from, to)`, nil for an open end",
               doc: models
        define "models.where_range_type", :check, :S,
               found: "`where` with a Range whose column type is not known here",
               write: "the same for Integer ends; `where_between` for a time, a date, a Float or a String",
               doc: models
        define "models.where_record", :rewrite, :S,
               found: "`where(user: user)`", write: "`where(user_id: user.id)`",
               doc: associations
        define "models.where_subquery", :rewrite, :S,
               found: "`where(id: relation)`",
               write: "`where(id: relation.pluck_int(:user_id))`, or the subquery in a String condition",
               doc: "cybertrain/relation.rb"
        define "models.where_binds", :rewrite, :S,
               found: "`where(\"x = :x\", x: 1)`, `where(\"id IN (?)\", ids)`",
               write: "`?` with one scalar each, and `where(id: ids)`",
               doc: models
        define "models.order", :rewrite, :S,
               found: "`order` with SQL, a joined table or several arguments",
               write: "`order_sql(\"LOWER(name)\")`; several columns are one Hash: `order(done: :asc, id: :desc)`",
               doc: models
        define "models.sql_builder", :rewrite, :M,
               found: "Arel", write: "`where_sql`, `order_sql`, or SQL with `Cybertrain::DB.with`",
               doc: models
        define "models.sanitize_sql", :rewrite, :S,
               found: "`sanitize_sql_array`, `sanitize_sql_like`",
               write: "`?` binds; `where_like(:name, text)` or `Cybertrain::Cast.like_escape(text)`",
               doc: models
        define "models.connection", :rewrite, :S,
               found: "`connection.execute`, `select_all`, `find_by_sql`",
               write: "`Cybertrain::DB.with { |c| c.execute(sql, binds) }`",
               doc: models
        define "models.merge", :rewrite, :M,
               found: "`merge` with another model's scope",
               write: "repeat the condition: `where(memberships: { active: true })`",
               doc: models
        define "models.excluding", :rewrite, :S,
               found: "`excluding`, `without`", write: "`where.not(id: ids)`, or `reject` on an Array",
               doc: models
        define "models.reorder", :rewrite, :S,
               found: "`reorder`, `unscope`, `rewhere`, `unscoped`",
               write: "build the relation without the first order or condition",
               doc: "cybertrain/relation/typed.rb"
        define "models.uncached", :rewrite, :S,
               found: "`uncached { }`", write: "remove it: there is no query cache",
               doc: "cybertrain/relation.rb"
        define "models.batches", :rewrite, :S,
               found: "`in_batches`, `find_in_batches`, `find_each(batch_size:)`",
               write: "`find_each(batch: 500)`; a bound goes into a `where`",
               doc: models
        define "models.record_write", :rewrite, :S,
               found: "`destroy_by`, `find_or_create_by!`, `create_or_find_by`, `first_or_create`",
               write: "`where(...).destroy_all`; `find_or_create_by`",
               doc: "cybertrain/model.rb"
        define "models.query_missing", :rewrite, :M,
               found: "`eager_load`, `from`, `with`, `sole`, `touch_all`, `strict_loading` and other query methods",
               write: "the methods of the relation (`includes`, `joins`, `update_all`), or SQL with " \
                      "`Cybertrain::DB.with`",
               doc: "cybertrain/relation/typed.rb"
        define "models.relation_nth", :rewrite, :S,
               found: "`take`, `second`, `first!` and the like of a relation",
               write: "`first`, which answers nil for no row; `offset(1).first` for `second`",
               doc: "cybertrain/relation/typed.rb"
        define "models.find_several", :rewrite, :S,
               found: "`find` with several ids", write: "`where(id: ids).to_a`",
               silent: "an id without a row is left out, where `find` raises",
               doc: "cybertrain/relation/typed.rb"
        define "models.count_column", :rewrite, :S,
               found: "`count(:x)`", write: "`count`; `where.not(x: nil).count` where the column can be NULL",
               doc: "cybertrain/relation/typed.rb"
        define "models.class_write", :rewrite, :S,
               found: "`Article.destroy(id)`, `delete(id)`, `update(id, ...)`, `insert(...)`",
               write: "`Article.find(id).destroy`, `where(id: id).delete_all`, `insert_all([...])`",
               doc: "cybertrain/model.rb"
        define "models.update_all_sql", :rewrite, :S,
               found: "`update_all` with SQL",
               write: "a Hash of values; for an expression the UPDATE itself, with `Cybertrain::DB.with`",
               doc: "cybertrain/relation.rb"
        define "models.save_option", :rewrite, :S,
               found: "`save(touch: false)`", write: "`update_columns`, which leaves `updated_at` alone",
               doc: "cybertrain/model.rb"
        define "models.upsert", :rewrite, :S,
               found: "`upsert` without `conflict:`",
               write: "`upsert({ key: key, value: 1 }, conflict: [:key], update: { value: \"excluded.value\" })`; " \
                      "it answers the number of rows written",
               doc: models
        define "models.exists_condition", :rewrite, :S,
               found: "`exists?` with SQL", write: "`where(\"views > ?\", 1).exists?`",
               doc: "cybertrain/relation.rb"
        define "models.relation_first", :rewrite, :S,
               found: "`first(n)`, `last(n)` of a relation", write: "`limit(n).to_a`",
               doc: "cybertrain/relation/typed.rb"
        define "models.relation_as_array", :rewrite, :S,
               found: "`map`, `sort_by`, `reject` and others on a relation",
               write: "`.to_a.map`",
               doc: "cybertrain/relation/typed.rb"
        define "models.relation_reused", :check, :S,
               found: "a relation kept in a variable and narrowed more than once",
               write: "`base.dup.where(...)`",
               silent: "every query method changes the relation it is called on, so the first condition stays",
               doc: "docs/compatibility.md"
        define "models.no_touching", :unsupported, :M,
               found: "`no_touching`, `ActiveRecord::Base.suppress`",
               write: "an attribute that the callback tests, or `insert_all`",
               doc: models
        define "models.becomes", :rewrite, :M,
               found: "`becomes`, `becomes!`",
               write: "`room.update_columns(type: \"ClosedRoom\")`, then `Room.find(room.id)`",
               doc: associations
        define "models.transaction_hook", :rewrite, :M,
               found: "`current_transaction.after_commit`, `after_all_transactions_commit`",
               write: "an `after_commit` block of the model, or the work after the `transaction` call",
               doc: models
        define "models.transaction_option", :rewrite, :S,
               found: "`transaction(isolation:)`, `joinable:`",
               write: "`immediate: true`, `durable: true` and `requires_new: true` are the options",
               doc: models
        define "models.with_lock_value", :check, :S,
               found: "the value of `with_lock`",
               write: "assign the result to a variable inside the block",
               silent: "`with_lock` answers nil, not the block's value",
               doc: models
        define "models.error_class", :rewrite, :S,
               found: "an error class of Active Record",
               write: "`Cybertrain::RecordNotFound`, `RecordInvalid`, `StaleObjectError`, and " \
                      "`Cybertrain::DB::UniqueViolation`, `Rollback`, `Deadlock`",
               doc: models
        define "models.type_cast", :rewrite, :S,
               found: "`ActiveModel::Type::Boolean.new.cast(value)`",
               write: "`Cybertrain::Cast.bool(value)`, `Cast.int`, `Cast.time_or_nil`",
               doc: "cybertrain/cast.rb"
        define "models.dirty", :rewrite, :S,
               found: "`x_changed?(from:, to:)`, `x_will_change!`, `previously_new_record?`",
               write: "compare `x_was` and `x` (`x_change`, `saved_change_to_x`); `after_create` for a new record",
               doc: models
        define "models.reflection", :unsupported, :M,
               found: "`association(:x)`, `reflect_on_association`, `instantiate` and other internals",
               write: "drop it, or name the association",
               doc: "docs/design.md"

        # --- what a model calls

        define "models.gem_class", :unsupported, :L,
               found: "a class of a gem with no counterpart",
               write: "drop it, write the part you need in plain Ruby, or keep this part in Rails",
               decide: "Keep in Rails, or drop",
               doc: "docs/guide/migrating-from-rails.md"
        define "models.unknown_constant", :check, :M,
               found: "a class that the application does not define (a gem's)",
               write: "gems do not load here: plain Ruby, or a class of the framework",
               doc: "docs/guide/migrating-from-rails.md"
        define "models.http", :check, :M,
               found: "`Net::HTTP`",
               write: "`Cybertrain::HttpClient`, which limits the whole request and refuses private addresses; " \
                      "`Net::HTTP` compiles too",
               doc: "docs/guide/how-it-works.md"
        define "models.broadcast", :rewrite, :S,
               found: "`broadcast_append_to` and others on a record",
               write: "`Cybertrain::Stream.broadcast_append_to(stream, target:, partial:, locals:)`, with one String " \
                      "for the stream",
               doc: "docs/guide/realtime.md"
        define "models.render", :rewrite, :M,
               found: "`ApplicationController.render`, `helpers` outside a view",
               write: "`Cybertrain::Views.render_partial(name, locals)`",
               doc: "docs/guide/realtime.md"
        define "models.url_helpers", :check, :S,
               found: "`Rails.application.routes.url_helpers`",
               write: "pass the path in from the controller: no guide shows a path helper in a model",
               doc: "docs/guide/realtime.md"
        define "models.rails_logger", :rewrite, :S,
               found: "`Rails.logger`", write: "`Cybertrain.logger`",
               doc: "docs/guide/logs-and-errors.md"
        define "models.rails_cache", :rewrite, :M,
               found: "`Rails.cache`", write: "`Cybertrain::Cache.fetch`, whose values are Strings",
               doc: "docs/guide/background-and-operations.md"
        define "models.rails_config", :rewrite, :S,
               found: "`Rails.configuration`, `Rails.env`, credentials",
               write: "`Cybertrain.env` for `Rails.env`; for the others a setting in config/app.rb " \
                      "(`c.setting_string`), read from `Cybertrain.config`",
               doc: "docs/guide/configuration.md"
        define "models.rails_root", :rewrite, :S,
               found: "`Rails.root`", write: "a path relative to the working directory",
               doc: "docs/guide/configuration.md"
        define "models.message_verifier", :rewrite, :M,
               found: "`Rails.application.message_verifier`",
               write: "`Cybertrain::Token`, which holds an Integer id: keep other data in a column",
               doc: "cybertrain/token.rb"
        define "models.mime_type", :rewrite, :S,
               found: "`Mime::Type`", write: "a small Hash",
               doc: "cybertrain/request_format.rb"
      end
    end
  end
end
