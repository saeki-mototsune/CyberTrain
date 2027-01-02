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
               found: "a migration without the version of its Rails (`< ActiveRecord::Migration`), or with one that " \
                      "is not from 4.2 to 8.2",
               write: "the version of the Rails that made the file: `ActiveRecord::Migration[4.2]` where there was " \
                      "none. The other migrations stay as they are",
               doc: models
        define "database.migration_step", :rewrite, :M,
               found: "a step, a column type or an option of a migration that is not offered: `enable_extension`, " \
                      "`create_view`, `t.time`, `array: true`, `using: :gin`, a primary key of several columns or " \
                      "of another type than an integer, a uuid or a string, `select_value`, `with_options`, a default of `[].to_yaml`",
               write: "what the models guide, \"Rails' migrations\", says: `t.json` for an array, a plain index or none, the options on each line, the text " \
                      "itself for a default, `execute` with the SQL for the rest",
               doc: models, marks: false
        define "database.migration_code", :rewrite, :M,
               found: "a migration that uses a model, `Rails` or another class of the application",
               write: "drop the lines that only moved data, which a database taken over has behind it; " \
                      "`execute` with the SQL for the others: `cybertrain db migrate` loads the migrations alone",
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
               found: "a key of several columns, or of another type than an integer, a uuid or a string, and a uuid " \
                      "as the key of Active Storage's or Action Text's own tables",
               write: "an integer, uuid or string key, and the columns a unique index; integers in the framework's " \
                      "tables, whose `record_id` takes a uuid",
               decide: "Convert the keys at the switch, or keep these tables in Rails",
               doc: models
        define "database.no_id", :rewrite, :M,
               found: "a table without a key (`id: false`) that no `has_and_belongs_to_many` reads, and whose model names " \
                      "none with `self.primary_key =`",
               write: "it gets no model: `has_and_belongs_to_many` for a join table, `self.primary_key =` with a String " \
                      "column, `Cybertrain::DB.with`, or an `id`",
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
        define "models.sti_declaration", :rewrite, :M,
               found: "an association, `enum`, uniqueness, `encrypts` or another declaration of the table in an " \
                      "STI subclass",
               write: "move it to the table's model; a subclass takes scopes, callbacks, the other validations, " \
                      "`attribute`, `normalizes` and methods",
               doc: associations
        define "models.table_name", :rewrite, :S,
               found: "a `table_name` or `table_name_prefix` worked out at run time, and `table_name_suffix`",
               write: "the table's name as a String: `self.table_name = \"display_ads\"`",
               doc: "cybertrain/generator/model_places.rb"
        define "models.primary_key", :rewrite, :M,
               found: "a `self.primary_key =` worked out at run time, of several columns, or that names another " \
                      "column than the key of db/schema.rb",
               write: "the key in db/schema.rb (`create_table \"codes\", primary_key: \"code\", id: :string`), and its " \
                      "name as a String",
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
        define "models.included_hook", :rewrite, :S,
               found: "`def self.included(base)` that does more than extend `ClassMethods` and open the class",
               write: "`extend ActiveSupport::Concern`, `included do` and `class_methods do`",
               doc: associations
        define "models.module_call", :rewrite, :M,
               found: "an `include` of a module that a method makes (`include Search[:title]`)",
               write: "a concern, and a class method that names what differs",
               doc: associations
        define "models.active_model", :rewrite, :S,
               found: "a line that a form object (`include ActiveModel::Model`, `Validations`, `Attributes`) does " \
                      "not take: a declaration that needs a table, `normalizes`, `alias_attribute`, " \
                      "`ActiveModel::Dirty` or `Serialization`, `model_name` or `i18n_scope` of its own, names " \
                      "that are computed; a declaration in a class that is neither a model nor a form object",
               write: "`cybertrain gen` says for each line what to write: a writer with `super(value.strip)` for " \
                      "`normalizes`, `scope:` of `form_with` for `model_name`, `attr_accessor` with the names " \
                      "written out",
               doc: models
        define "models.form_place", :rewrite, :S,
               found: "a form object outside of app/forms and app/models, in the body of another class, below the " \
                      "first of its file, or in a module that gives it `include ActiveModel::Model`",
               write: "a file of its own in app/forms with the class's name, and the `include` in the class itself",
               silent: "in a folder that nothing loads, gen only warns",
               doc: models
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
               found: "an association whose scope has `group`, `readonly` or `create_with`, takes more than the " \
                      "record, or stands on a polymorphic `belongs_to`",
               write: "`-> { distinct }` for `group` by the id; a method that chains on the association, for the rest",
               doc: associations
        define "models.association_extension", :rewrite, :M,
               found: "a block of methods on an association",
               write: "methods of the owner: `room.grant_to(users)`, not `room.memberships.grant_to(users)`; or " \
                      "scopes of the other model",
               doc: associations
        define "models.association_async", :rewrite, :M,
               found: "`dependent: :destroy_async`",
               write: "`dependent: :destroy`, or an `after_destroy_commit` that enqueues a job",
               doc: associations
        define "models.association_option", :rewrite, :S,
               found: "an association option that is not offered (`before_add:`, `extend:`, `strict_loading: true`), " \
                      "with a value that is not written out, or not with the others (`dependent: :destroy` with " \
                      "`through:`); `foreign_key: :id`; the `inverse_of:` of a `has_many` or `has_one` whose " \
                      "`belongs_to` does not lead back by the same key and class",
               write: "a callback in the other model, or a method for what it did; `inverse_of: false`; `cybertrain " \
                      "gen` says for each line what to write",
               doc: associations
        define "models.association_class", :rewrite, :S,
               found: "`class_name:` that is not written out",
               write: "the class's name as a String: `class_name: \"Push::Subscription\"`",
               doc: "cybertrain/generator/model_scan.rb"
        define "models.polymorphic", :rewrite, :M,
               found: "a polymorphic `belongs_to` that no model answers with `as:`",
               write: "`has_many ..., as: :record` or `has_one` in every model it can point to; the generator stops " \
                      "without one",
               doc: associations
        define "models.delegated_type", :rewrite, :S,
               found: "`entryable_class`, `build_entryable` of a `delegated_type`",
               write: "`entryable_type`, which is the class name, and `self.entryable = Message.new(...)`: the save " \
                      "writes both",
               doc: associations
        define "models.nested_attributes_option", :rewrite, :M,
               found: "`accepts_nested_attributes_for` with a lambda, a method or `limit:`, or for a `belongs_to` " \
                      "or a `through:`",
               write: "`reject_if: :all_blank`, or drop the entries in the action; `build_account(...)` for a " \
                      "parent, which the save writes first",
               doc: associations

        # --- validations and callbacks
        define "models.validation_lambda", :rewrite, :S,
               found: "a rule in a form that is not read: `uniqueness: { conditions: }`, `length: { in: -> { } }`, " \
                      "a condition in a String",
               write: "`validate :title_is_free`, and a method that adds the error",
               doc: models
        define "models.validator_class", :rewrite, :S,
               found: "a subclass of one of Rails' own validators (`ActiveModel::Validations::PresenceValidator`)",
               write: "`class FilledValidator < ActiveModel::EachValidator`, with the check written out",
               doc: models
        define "models.attachment_validation", :check, :S,
               found: "`attached:`, `content_type:`, `size:` and the like on an attached file, the rules of a gem",
               write: "`presence: true` for `attached: true`; `validate :cover_is_an_image`, and a method that adds " \
                      "the error, for the others",
               doc: models
        define "models.callback_missing", :rewrite, :M,
               found: "`set_callback`, `run_callbacks`, `define_model_callbacks` and others",
               write: "the callbacks a model has (`before_save`, `around_save`, ...), or a method that calls the " \
                      "steps in turn",
               doc: models
        define "models.declaration_form", :rewrite, :S,
               found: "a declaration in a form that `cybertrain gen` does not read: in a loop, with computed names, " \
                      "with an option it has not",
               write: "a line of its own with the names written out; gen says for each line what to write",
               doc: models

        # --- the other declarations
        define "models.scope_shape", :rewrite, :S,
               found: "a scope with a block of methods, or one that is given no lambda",
               write: "`scope :recent, ->(n) { ... }`; the methods of the block as scopes or class methods",
               doc: models
        define "models.scope_name", :rewrite, :S,
               found: "a scope with the name of a method that every relation has (`preloaded`, `for`)",
               write: "another name, also where it is called",
               doc: models
        define "models.default_scope", :rewrite, :M,
               found: "a second `default_scope` of a class, one with `limit` or `group`, or one that is no block",
               write: "one `default_scope { ... }` with all the conditions; a scope that the callers name for the rest",
               doc: models
        define "models.enum_values", :rewrite, :S,
               found: "an `enum` whose labels are computed or stand in another file, or with a lambda in `default:`",
               write: "the labels in the line, or in a constant of the class: `enum :role, { member: 0, admin: 1 }`",
               doc: models
        define "models.attribute", :rewrite, :S,
               found: "`attribute` with a type of the application's own, `:time` or an option other than `default:`",
               write: "one of the types that gen names (`:string`, `:integer`, `:json`, ...), and a method for the " \
                      "rest",
               doc: models
        define "models.store", :rewrite, :M,
               found: "`store`, `serialize`",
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
        define "models.token_key", :check, :S,
               found: "`generates_token_for`",
               write: "nothing in the code; let the links that Rails sent run out, or send them again",
               silent: "links that Rails sent stop working: CyberTrain signs with a key of its own",
               doc: "docs/guide/authentication.md"
        define "models.token", :rewrite, :M,
               found: "`signed_id`, `find_signed`, `find_by_token_for` on a relation",
               write: "`Cybertrain::Token.issue(purpose, id, seconds, bound_to)` and `Token.valid?`; links sent by " \
                      "Rails stop working",
               doc: "cybertrain/token.rb"
        define "models.composed_of", :rewrite, :M,
               found: "`composed_of`", write: "a method that builds the value, and a writer",
               doc: models
        define "models.broadcasts", :rewrite, :S,
               found: "`broadcasts_refreshes`, `broadcasts_to`",
               write: "`after_commit { Cybertrain::Stream.broadcast_refresh_to(...) }`",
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
        define "models.group", :rewrite, :M,
               found: "`group` read for rows: with `pluck`, `select`, a scope or no calculation after it",
               write: "`count`, `sum`, `minimum`, `maximum` and `average` after it answer Hashes, whose `.keys` are " \
                      "the values; `distinct` for each record once; SQL with `Cybertrain::DB.with` for several in one row",
               doc: models
        define "models.list_pluck", :rewrite, :S,
               found: "`pluck` of an Array, of records or of Hashes",
               write: "`rows.map(&:tag_name)` of records, `rows.map { |row| row[:id] }` of Hashes; a relation " \
                      "has `pluck`",
               doc: "docs/guide/how-it-works.md"
        define "models.relation_set", :rewrite, :S,
               found: "`to_set` of a relation",
               write: "`.to_a.to_set`, or `ids.to_set` for the ids",
               doc: models
        define "models.where_range", :rewrite, :S,
               found: "`where` with an Array of Ranges",
               write: "one condition for each, joined with `or`: `a.or(b)`",
               doc: models
        define "models.order", :rewrite, :S,
               found: "`order` with an SQL expression as a plain String, or with a class of Arel",
               write: "`order(Arel.sql(\"score * 2 DESC\"))`; a column of a joined table, a function of one column " \
                      "and `NULLS LAST` need no mark",
               doc: models
        define "models.sql_builder", :rewrite, :M,
               found: "SQL that is no column nor a function of one, as a plain String in `pluck`, `group`, `sum`, " \
                      "`minimum`, `maximum` and `average`; the classes of Arel (`Arel::Nodes`), its queries " \
                      "(`arel_table.project`, `join`) and functions of one database (`extract`, `contains`)",
               write: "mark it with `Arel.sql(\"...\")`, one for each column; the comparisons and functions of " \
                      "`Post.arel_table[:views]`, `Arel.sql(\"... > ?\", 3)`, or `find_by_sql` for a whole query",
               doc: models
        define "models.sanitize_sql", :rewrite, :S,
               found: "`ActiveRecord::Base.sanitize_sql_array` and the like, `sanitize_sql_for_order`, `%s` in the SQL",
               write: "`sanitize_sql`, `sanitize_sql_array` and `sanitize_sql_like` of a model " \
                      "(`Post.sanitize_sql_array(...)`), with `?` or `:name`",
               doc: models
        define "models.connection", :rewrite, :S,
               found: "`connection_pool`, `connection_db_config`, and what a `connection` has of one database " \
                      "(`raw_connection`, `reset_pk_sequence!`) or for migrations (`add_index`)",
               write: "`connection.execute`, `select_all`, `select_value`, `exec_update`, `quote`; DDL in a migration; " \
                      "the pool is `Cybertrain::DB`'s",
               doc: models
        define "models.merge", :rewrite, :S,
               found: "`merge` with another model's scope that has a `select` or an `includes`",
               write: "put them on the receiver: `joins(:user).includes(user: :avatar).merge(User.active)`",
               doc: models
        define "models.excluding", :rewrite, :S,
               found: "`excluding`, `without` of an Array or a Hash",
               write: "`reject` or `-` on an Array, `except` on a Hash; a relation has both names",
               doc: "docs/guide/how-it-works.md"
        define "models.reorder", :rewrite, :S,
               found: "`reselect`, `except(:order)`, `unscoped { ... }`, `unscope(:group)`",
               write: "`unscope(:select).select(...)`; `unscope(:order)`; `unscoped.where(...)`, without a block; " \
                      "build the relation without the part",
               doc: models
        define "models.uncached", :rewrite, :S,
               found: "`uncached { }`", write: "remove it: there is no query cache",
               doc: "cybertrain/relation.rb"
        define "models.batches", :rewrite, :S,
               found: "`find_each` or `find_in_batches` without a block, or an option such as `cursor:`",
               write: "give the block, and count in a variable for `find_each.with_index`; the options are " \
                      "`batch_size:` (`of:`), `start:`, `finish:` and `order:`, by id",
               doc: models
        define "models.query_missing", :rewrite, :M,
               found: "`from`, `with`, `strict_loading`, `async_count`, `load`, `reload` and other query methods; " \
                      "`references` after `includes`; `new`, and `build` or `create` with an Array, on an association",
               write: "`eager_load(:user)` for `includes(:user).references(:users)`; `build` for `new`, once for each " \
                      "record; nothing for `load` and `reload`, as a relation asks each time it is read, but `.to_a` " \
                      "for `load` where the query itself matters (`lock.load`), and for `reload` of a preloaded " \
                      "association find the record again; the methods of the relation, or SQL with " \
                      "`Cybertrain::DB.with`",
               doc: models
        define "models.includes_condition", :rewrite, :S,
               found: "a condition on a table that only `includes` names",
               write: "`eager_load(:user).where(user: { ... })`: `includes` never joins",
               doc: models
        define "models.create_with", :rewrite, :S,
               found: "`create_with`",
               write: "a block: `find_or_create_by!(tag: tag) { |follow| follow.rate_limit = true }`",
               doc: models
        define "models.select_sql", :rewrite, :M,
               found: "`select` with SQL: an alias, a function, a column of another table",
               write: "`select(:id, :title)`, and SQL marked as such: `select(Arel.sql(\"posts.*, users.name AS " \
                      "author_name\"))`, whose records answer `author_name`",
               doc: models
        define "models.count_column", :rewrite, :S,
               found: "`count(\"DISTINCT x\")`",
               write: "`distinct.count(:x)`; `count(Arel.sql(\"...\"))` for other SQL",
               doc: models
        define "models.class_write", :rewrite, :S,
               found: "`Article.update!(id, ...)`, `Article.update([ids], [attributes])`, `insert(..., unique_by:)`",
               write: "`Article.find(id).update!(...)`, in a loop for several; `insert(row)`, which skips a row that " \
                      "a unique index refuses",
               doc: models
        define "models.save_option", :rewrite, :S,
               found: "`save(touch: false)`", write: "`update_columns`, which leaves `updated_at` alone",
               doc: "cybertrain/model.rb"
        define "models.upsert", :rewrite, :S,
               found: "`upsert` of an association, or with `returning:` or `on_duplicate:`",
               write: "`Mention.upsert({ status_id: status.id, account_id: id }, unique_by: " \
                      "[:status_id, :account_id])`; it answers the number of rows written",
               doc: models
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
               found: "`transaction(joinable:)`, `with_lock(\"...\")`",
               write: "`requires_new: true` and `isolation:` are Rails' options, `immediate: true` and " \
                      "`durable: true` CyberTrain's; `with_lock` takes none",
               doc: models
        define "models.error_class", :rewrite, :S,
               found: "an exception of Active Record that nothing raises here (`QueryCanceled`, `ReadOnlyError`, " \
                      "`ActiveModel::RangeError`)",
               write: "`cybertrain gen` names what is raised in its place, such as `ActiveRecord::StatementTimeout` " \
                      "for `QueryCanceled`; the other names are there",
               doc: models
        define "models.type_cast", :rewrite, :S,
               found: "a class of `ActiveRecord::Type`, or one of `ActiveModel::Type` that is not there " \
                      "(`BigInteger`, `Decimal`, `ImmutableString`)",
               write: "`ActiveModel::Type::Boolean`, `Integer`, `Float`, `String`, `Date` or `DateTime`, without " \
                      "options; `Cybertrain::Cast` for the rest",
               doc: models
        define "models.dirty", :rewrite, :S,
               found: "`x_changed?(from:, to:)`, `x_will_change!`, `previously_new_record?`",
               write: "compare `x_was` and `x` (`x_change`, `saved_change_to_x`); `after_create` for a new record",
               doc: models
        define "models.reflection", :unsupported, :M,
               found: "`reflect_on_association`, `instantiate`, `association(:x).scope` and other internals",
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
               write: "`Cybertrain::Stream.broadcast_append_to(stream, target:, partial:, locals:)`, the stream " \
                      "written as in Rails (`@room, :messages`)",
               doc: "docs/guide/realtime.md"
        define "models.render", :rewrite, :M,
               found: "`ApplicationController.render`, `helpers` outside a view",
               write: "`Cybertrain::Views.render_partial(name, locals)`",
               doc: "docs/guide/realtime.md"
        define "models.url_helpers", :check, :S,
               found: "`Rails.application.routes.url_helpers`",
               write: "pass the path in from the controller: no guide shows a path helper in a model",
               doc: "docs/guide/realtime.md"
        define "models.rails_cache", :rewrite, :M,
               found: "`Rails.cache`", write: "`Cybertrain::Cache.fetch`, whose values are Strings",
               doc: "docs/guide/background-and-operations.md"
        define "models.rails_config", :rewrite, :S,
               found: "`Rails.configuration`, credentials",
               write: "a setting in config/app.rb " \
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
