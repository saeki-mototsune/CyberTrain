# Documentation only: never required, never compiled.
#
# `spin run gen` writes per-application code into gen/ (models, relations,
# route helpers), so it is not in the framework's source and YARD would never
# see it. This file describes that code for the API docs, using the classes
# examples/blog generates (compare examples/blog/gen/models/article.rb and
# examples/blog/gen/routes.rb). Every table gets the same surface under its
# own names, and every job class the same class methods. Keep the signatures
# in step with cybertrain/generator/models_emitter.rb and
# cybertrain/relation/typed.rb (the methods every generated Relation includes
# and every model class extends), cybertrain/model/typed.rb (create, create!,
# from_row and assign_attributes), routes_emitter.rb,
# controllers_emitter.rb (the jobs page's controller, helper methods),
# concerns_emitter.rb, jobs_emitter.rb, association_emitter.rb,
# assets_emitter.rb, locales_emitter.rb, test_data_emitter.rb and
# components_emitter.rb.

# What `spin run gen` writes into `gen/models/article.rb` for this table in
# `db/schema.rb` (the {file:docs/api/README.md overview} has the rules for
# every table):
#
#     s.create_table "articles" do |t|
#       t.string "title"
#       t.text "body"
#       t.datetime "created_at", null: false
#       t.datetime "updated_at", null: false
#     end
#
# The class is named after the singular of the table (`articles` → `Article`,
# `blog_posts` → `BlogPost`), with one accessor per column, the finders below
# and an association per foreign key. `app/models/article.rb` reopens it, with
# no superclass, for {Cybertrain::Model.validates validations} (and
# {Cybertrain::Model.validate validate :method}),
# {Cybertrain::Model.before_save callbacks} and your own methods; never edit
# the generated file.
#
# **Attributes.** Each column has a reader and a writer (`article.title`,
# `article.title = "x"`) holding a Ruby value of the column's type:
#
# | Schema type | Ruby value |
# | --- | --- |
# | `string`, `text` | String (`""` for a new record when `null: false`, else nil) |
# | `integer`, `references` | Integer (`0` when `null: false`, else nil) |
# | `float` | Float |
# | `decimal` | Float, rounded to the column's `scale:` when saved |
# | `boolean` | true / false |
# | `datetime` | Time (UTC), nil until set |
# | `date` | Date (`Date.new(2026, 10, 5)`, stored as `"2026-10-05"`), nil until set; invalid or blank input stays nil, and a `null: false` date without a default gets a generated `presence` validation, so `save` returns false with an error on the column |
# | `json` | Hash with String keys (`{}` for a new record when `null: false`, else nil); its values read through `Cybertrain::Cast.int`, `Cast.hash`, `Cast.array` |
#
# `new`, `update` and {#write_attribute} cast what they are given (`"42"`
# becomes `42` for an integer column, `"1"`/`"true"`/`"on"` becomes `true`); the
# plain writer `article.title = ...` does not. A schema `default:` that is a
# plain literal becomes the initial value of a new record.
#
# A column named like a model method or a Ruby keyword (`errors`, `hash`,
# `class`) gets a reader named `<column>_column`, with a note in the
# generated file; queries keep using the SQL name.
#
# **Encrypted columns.** `encrypts :body` in app/models/article.rb
# ({Cybertrain::Model.encrypts}) makes the generated `load_row` decrypt the
# column ({Cybertrain::Crypto.decrypt}, `decrypt_or_nil` for a nullable one)
# and `to_row` encrypt it, so the record holds the text and the table an
# AES-256-GCM payload (`"1:..."`); {ENCRYPTED_COLUMNS} lists it and the
# relation answers `encrypted_column?` for it, so `where`, `where_like`,
# `where_between`, `update_all` and the bulk writes refuse it
# (ArgumentError), while `pluck` answers the payload.
# gen/app.rb then makes boot require `CYBERTRAIN_ENCRYPTION_KEY`
# ({Cybertrain::Config#encryption_key}); the encryption itself
# (cybertrain/encryptor, openssl) is in every program.
#
# **Associations** come from foreign keys (`t.references :article` in a
# migration, or `add_reference`): the table with the key gets a `belongs_to`
# reader ({Comment#article}), the table it points to a `has_many` reader
# ({#comments}). The app/models file can declare them too, to name them or
# add a scope and options: {Cybertrain::Model.has_many has_many} (with
# `through:` too), {Cybertrain::Model.has_one has_one},
# {Cybertrain::Model.belongs_to belongs_to} and
# {Cybertrain::Model.has_and_belongs_to_many has_and_belongs_to_many}, which
# list the writers each gives; {Article.includes includes} preloads them, to
# any depth. A polymorphic pair is declared with
# `belongs_to ..., polymorphic: true` and `has_many ..., as:`
# (docs/design.md D94).
# @api public
class Article < Cybertrain::Model
  # @!group Class methods (finders)

  # @return [String] the table, `"articles"`
  # @api public
  def self.table_name = "articles"

  # @return [Array<String>] `"id"`, then the SQL column names in schema order
  # @api public
  def self.column_names = ["id", "title", "body", "created_at", "updated_at"]

  # An attribute's name for people, as Rails':
  # `activerecord.attributes.article.<attr>` in the current locale, else the
  # attribute humanized (`:author_id` → `"Author"`). The model's
  # dictionary key is its class name underscored (`Admin::Post` →
  # `"admin/post"`). See {I18n.human_attribute_name}.
  # @example
  #   # config/locales/ja.yml: ja: { activerecord: { attributes: { article: { title: "タイトル" } } } }
  #   I18n.with_locale(:ja) { Article.human_attribute_name(:title) }  # => "タイトル"
  # @param attr [Symbol, String]
  # @param options [Hash] accepted for Rails' signature; unused
  # @return [String]
  # @api public
  def self.human_attribute_name(attr, options = {}) = I18n.human_attribute_name("article", attr)

  # A relation over the whole table; every query starts here or at one of
  # the shortcuts below. Nothing runs until rows are needed.
  # @example
  #   @articles = Article.all.to_a
  # @return [ArticleRelation]
  # @api public
  def self.all = ArticleRelation.new("articles")

  # Every query method of {ArticleRelation} is also a class method, the same
  # method of `all` (the class extends Cybertrain::RelationDelegation,
  # docs/design.md D137): `where`, `where_like`, `where_between`, `order`,
  # `order_sql`, `reorder`, `in_order_of`, `rewhere`, `invert_where`,
  # `excluding`, `without`, `unscope`, `unscoped`, `merge`, `eager_load`,
  # `references`, `limit`, `offset`, `distinct`, `none`, `select`, `ids`,
  # `find`, `find_by`, `find_by!`, `delete_by`, `find_or_create_by`,
  # `find_or_initialize_by`, `first`, `last`, `count`, `exists?`, `any?`,
  # `none?`, `many?`, `update_all`, `delete_all`, `destroy_all`,
  # `find_each`, `pluck`, `pick`, `minimum`, `maximum`, `calculate`,
  # `group`, `having`, `minimum_int`, `minimum_float`, `minimum_time`,
  # `maximum_int`, `maximum_float`, `maximum_time`, `average`,
  # `minimum_int_by`, `minimum_float_by`, `minimum_time_by`,
  # `maximum_int_by`, `maximum_float_by`, `maximum_time_by`, `average_by`,
  # `sum_int_by`, `sum_float_by`, `sum_float_sql`, `minimum_float_sql`,
  # `maximum_float_sql`, `average_sql`, `having_sql`, `includes`, `preload`,
  # `where_sql`, `pluck_str`, `pluck_int`, `pluck_float`, `count_by`,
  # `count_by_sql`, `sum_int`, `sum_float`, `increment`, `lock`, `joins`,
  # `left_outer_joins`, `left_joins`, `destroy_by`, `find_sole_by`,
  # `find_or_create_by!`, `create_or_find_by`, `create_or_find_by!`,
  # `first_or_create`, `first_or_create!`, `first_or_initialize`, `first!`,
  # `last!`, `second`, `third`, `take`, `take!`, `sole`, `touch_all`,
  # `find_in_batches`, `in_batches`, `second!`, `third!`, `fourth`,
  # `fourth!`, `fifth`, `fifth!`, `forty_two`, `forty_two!`,
  # `second_to_last`, `second_to_last!`, `third_to_last`, `third_to_last!`,
  # `one?` and `sum`. Not delegated: `or`, `not` and `reverse_order` (they
  # take or follow a relation), `page`, `keyset_page`, `to_sql`, and what
  # reads the relation as a list (`to_a`, `each`, `size`, `empty?`, `map`),
  # but for `sum`. The ones documented here are the common ones.
  # @see ArticleRelation#where
  # @example
  #   Article.where(title: "Hello").first
  #   Article.where("created_at >= ?", Time.now - 86_400)
  #   Article.where.not(body: nil)
  # @param cond [Hash{Symbol => Object}, String, Array, nil]
  # @param binds [Array] values for a String condition's placeholders
  # @return [ArticleRelation]
  # @api public
  def self.where(cond = nil, *binds) = all.where(cond, *binds)

  # @see ArticleRelation#where_between
  # @return [ArticleRelation]
  # @api public
  def self.where_between(column, from, to, exclude_end: false) = all.where_between(column, from, to, exclude_end: exclude_end)

  # @see ArticleRelation#where_like
  # @param column [Symbol, String] a column name
  # @param text [String] matched anywhere in the column, wildcards escaped
  # @return [ArticleRelation]
  # @api public
  def self.where_like(column, text) = all.where_like(column, text)

  # @see ArticleRelation#order
  # @param args [Array<String, Symbol, Hash, Cybertrain::SqlLiteral, nil>]
  # @return [ArticleRelation]
  # @api public
  def self.order(*args) = all.order(*args)

  # @see ArticleRelation#order_sql
  # @param sql [String] raw ORDER BY text; never request data
  # @return [ArticleRelation]
  # @api public
  def self.order_sql(sql) = all.order_sql(sql)

  # @see ArticleRelation#limit
  # @param n [Integer]
  # @return [ArticleRelation]
  # @api public
  def self.limit(n) = all.limit(n)

  # The record with this id, or the records with these.
  # @example
  #   @article = Article.find(params[:id])
  #   Article.find(1, 2)
  # @see ArticleRelation#find
  # @param ids [Array<Integer, String>] a String (such as `params[:id]`) is
  #   read as a number, as Rails reads it: "01" is 1
  # @return [Article, Array<Article>]
  # @raise [Cybertrain::RecordNotFound] `"Couldn't find Article with id=..."`
  # @api public
  def self.find(*ids) = all.find(*ids)

  # Finds the record and calls {Cybertrain::Model#destroy destroy} on it;
  # with an Array of ids on each.
  # @param id [Integer, String, Array]
  # @return [Article, Array<Article>]
  # @raise [Cybertrain::RecordNotFound]
  # @api public
  def self.destroy(id); end

  # Deletes the rows of an id, or of an Array of them, with one DELETE: no
  # callback runs.
  # @param id [Integer, String, Array]
  # @return [Integer] the rows deleted
  # @api public
  def self.delete(id); end

  # Finds the record and {Cybertrain::Model#update update}s it.
  # @param id [Integer, String]
  # @param attrs [Hash{Symbol => Object}]
  # @return [Article] whether saved or not (its `errors` say why)
  # @raise [Cybertrain::RecordNotFound]
  # @api public
  def self.update(id, attrs); end

  # The first record matching the conditions (by id), or nil.
  # @example
  #   Article.find_by(title: "Hello")
  # @param conditions [Hash{Symbol => Object}]
  # @return [Article, nil]
  # @api public
  def self.find_by(conditions) = all.find_by(conditions)

  # The record that a token of {Cybertrain::Model#generate_token_for} was
  # made for; nil when the token is not one of this purpose, has expired, or
  # what its block answers has changed.
  # @example
  #   User.find_by_token_for(:password_reset, params[:token])
  # @param purpose [Symbol]
  # @param token [String, nil]
  # @return [Article, nil]
  # @api public
  def self.find_by_token_for(purpose, token); end

  # {.find_by_token_for}, raising instead of answering nil.
  # @return [Article]
  # @raise [Cybertrain::InvalidToken] `"invalid password_reset token"`
  # @api public
  def self.find_by_token_for!(purpose, token); end

  # @see ArticleRelation#find_by!
  # @return [Article]
  # @raise [Cybertrain::RecordNotFound] `"Couldn't find Article"`
  # @api public
  def self.find_by!(conditions) = all.find_by!(conditions)

  # @return [Article, nil, Array<Article>] the record with the lowest id, or
  #   so many
  # @api public
  def self.first(count = nil) = all.first(count)

  # @return [Article, nil, Array<Article>] the record with the highest id, or
  #   so many
  # @api public
  def self.last(count = nil) = all.last(count)

  # The number of rows in the table, or of those whose column is not NULL.
  # @see Cybertrain::Relation#count
  # @param column [Symbol, String, nil]
  # @return [Integer]
  # @api public
  def self.count(column = nil) = all.count(column)

  # @see ArticleRelation#includes
  # @example
  #   @articles = Article.includes(:comments).to_a
  # @param names [Array<Symbol>] association names of Article
  # @return [ArticleRelation]
  # @raise [ArgumentError] `"unknown association <name> for Article"`
  # @api public
  def self.includes(*names) = all.includes(*names)

  # Same as {.includes}.
  # @return [ArticleRelation]
  # @api public
  def self.preload(*names) = all.preload(*names)

  # Builds a record and saves it. Returns the record whether or not it was
  # saved: check {Cybertrain::Model#persisted? persisted?} or
  # {Cybertrain::Model#errors errors}, or use {.create!}.
  # @example
  #   article = Article.create(title: "Hello", body: "A body long enough")
  #   article.persisted?  # => true
  # @param attrs [Hash{String, Symbol => Object}]
  # @return [Article]
  # @api public
  def self.create(attrs = {})
    rec = Article.new(attrs)
    rec.save
    rec
  end

  # Builds a record and saves it with {Cybertrain::Model#save! save!}.
  # @param attrs [Hash{String, Symbol => Object}]
  # @return [Article] the saved record
  # @raise [Cybertrain::RecordInvalid] when validation fails
  # @api public
  def self.create!(attrs = {})
    rec = Article.new(attrs)
    rec.save!
    rec
  end

  # Every column with its type (`id` included), what the bulk writes cast
  # by: `:integer`, `:float`, `:decimal`, `:boolean`, `:datetime`, `:date`,
  # `:json`, `:binary`, `:string`, `:text`, or `:unknown`.
  # @api public
  COLUMN_TYPES = {
    "id" => :integer,
    "title" => :string,
    "body" => :text,
    "created_at" => :datetime,
    "updated_at" => :datetime
  }

  # The decimal columns that declare a `scale:`, column => scale (none here).
  # @api public
  DECIMAL_SCALES = Cybertrain::Model.no_decimal_scales

  # The columns app/models/article.rb encrypts (`encrypts :name`, as
  # `["name"]`), which the bulk writes refuse as a row key and in
  # `returning:`, `unique_by:` and `update_only:`, and {.upsert} in its
  # attrs, conflict and update (none here).
  # @api public
  ENCRYPTED_COLUMNS = Cybertrain::Model.no_encrypted_columns

  # Inserts many rows in multi-row statements (`INSERT ... VALUES (...),
  # (...) ON CONFLICT DO NOTHING RETURNING ...`), as many rows per statement
  # as SQLite's bind limit allows ({Cybertrain::DB::Connection#variable_limit}),
  # every statement in one transaction (joining one already open), so a
  # failure leaves nothing of the call written; inside a transaction you
  # opened, your rollback decides. A row that collides with an
  # existing one on a UNIQUE index or the primary key is skipped silently.
  #
  # Every row must have the same keys (Symbols or Strings, any order), or
  # ArgumentError before anything is written; columns no row names take the
  # table's DEFAULT. Values take the casts a save gives them (a Time in the
  # storage format, a Hash as JSON text, a decimal rounded to its scale, a
  # Date as text, booleans as 1/0). `created_at` / `updated_at`, when the
  # table has them and the rows do not, get one `now` for the whole call
  # unless `record_timestamps: false`. No validation or callback runs.
  # @example
  #   Article.insert_all([{ title: "One" }, { title: "Two" }]).size  # => 2
  #   Article.insert_all(rows, returning: [:id, :title]).first  # => {"id" => 3, "title" => "One"}
  # @param rows [Array<Hash{Symbol, String => Object}>]
  # @param returning [Array<Symbol>, Symbol, false, nil] columns of the
  #   inserted rows to return, cast by type (one Symbol is one column);
  #   `[]`, false or nil returns `[]`; any other value raises ArgumentError
  # @param record_timestamps [Boolean]
  # @return [Array<Hash{String => Object}>] one Hash per row inserted
  # @raise [ArgumentError] on rows with different keys, an unknown column,
  #   or an encrypted one
  # @raise [Cybertrain::DB::Error] when SQLite refuses a statement (a NOT
  #   NULL column left out); nothing is written
  # @api public
  def self.insert_all(rows, returning: [:id], record_timestamps: true)
    Cybertrain::Model.insert_all_into("articles", rows, COLUMN_TYPES, DECIMAL_SCALES, ENCRYPTED_COLUMNS,
                                      returning, record_timestamps, :nothing, nil, nil)
  end

  # {.insert_all} without `ON CONFLICT DO NOTHING`: a duplicate raises,
  # and nothing of the call is written.
  # @param rows [Array<Hash{Symbol, String => Object}>]
  # @param returning [Array<Symbol>, Symbol, false, nil] as {.insert_all}
  # @param record_timestamps [Boolean]
  # @return [Array<Hash{String => Object}>] one Hash per row inserted
  # @raise [ArgumentError] as {.insert_all}
  # @raise [Cybertrain::DB::Error] on a duplicate or another constraint
  # @api public
  def self.insert_all!(rows, returning: [:id], record_timestamps: true)
    Cybertrain::Model.insert_all_into("articles", rows, COLUMN_TYPES, DECIMAL_SCALES, ENCRYPTED_COLUMNS,
                                      returning, record_timestamps, :raise, nil, nil)
  end

  # {.insert_all} of one row.
  # @example
  #   Article.insert({ title: "One" })
  # @return [Array<Hash{String => Object}>] empty when the row was skipped
  # @api public
  def self.insert(row, returning: [:id], record_timestamps: true); end

  # {.insert_all!} of one row.
  # @return [Array<Hash{String => Object}>]
  # @api public
  def self.insert!(row, returning: [:id], record_timestamps: true); end

  # {.insert_all} that updates a row colliding on `unique_by` instead of
  # skipping it: `ON CONFLICT (unique_by) DO UPDATE SET c = excluded.c` for
  # every column the rows supply except `id`, the `unique_by` columns and
  # `created_at` (only those in `update_only`, when given), plus
  # `updated_at` unless `record_timestamps: false`. A column the rows do not
  # supply keeps its value. `unique_by` must match a UNIQUE index or the
  # primary key.
  # @example
  #   Article.upsert_all([{ id: 1, title: "Renamed" }])            # body unchanged
  #   Article.upsert_all(rows, unique_by: [:title], update_only: [:body])
  # @param rows [Array<Hash{Symbol, String => Object}>]
  # @param unique_by [Array<Symbol>, Symbol] the conflict target
  # @param update_only [Array<Symbol>, Symbol, false, nil] the columns a
  #   conflict may update (false: none, as `[]`)
  # @param returning [Array<Symbol>, Symbol, false, nil] as {.insert_all}
  # @param record_timestamps [Boolean]
  # @return [Array<Hash{String => Object}>] one Hash per row inserted or updated
  # @raise [ArgumentError] as {.insert_all}, or without `unique_by`
  # @raise [Cybertrain::DB::Error] when SQLite refuses a statement (no
  #   UNIQUE index matches `unique_by`)
  # @api public
  def self.upsert_all(rows, unique_by: [:id], update_only: nil, returning: [:id], record_timestamps: true)
    Cybertrain::Model.insert_all_into("articles", rows, COLUMN_TYPES, DECIMAL_SCALES, ENCRYPTED_COLUMNS,
                                      returning, record_timestamps, :update, unique_by, update_only)
  end

  # {Cybertrain::Model.upsert} for this table: one row, as {.upsert_all}
  # writes it, or with `conflict:` one row, `ON CONFLICT (conflict) DO
  # UPDATE SET` the `update` expressions. The values take
  # the casts a save gives them, as the bulk writes' do, and an encrypted
  # column is refused among the attrs, the conflict columns and the
  # update keys (ArgumentError).
  # @example
  #   Article.upsert({ title: "Hello", body: "..." }, unique_by: :title)
  #   Article.upsert({ id: 1, title: "Hello" }, conflict: [:id], update: { title: "excluded.title" })
  # @param attrs [Hash{Symbol => Object}] the row to insert
  # @param conflict [Array<Symbol>, nil] the conflict target's columns
  # @param update [Hash{Symbol => String}] column => SQL expression, with
  #   `conflict:`
  # @param unique_by [Array<Symbol>, Symbol, nil] as {.upsert_all}
  # @param update_only [Array<Symbol>, Symbol, nil] as {.upsert_all}
  # @param record_timestamps [Boolean] as {.upsert_all}; with `conflict:`
  #   none is filled in
  # @return [Integer] rows written
  # @raise [ArgumentError] as {Cybertrain::Model.upsert}, or on an encrypted column
  # @api public
  def self.upsert(attrs, conflict: nil, update: {}, unique_by: nil, update_only: nil, record_timestamps: true)
    Cybertrain::Model.upsert_row__bulk("articles", attrs, conflict, update, unique_by, update_only,
                                       record_timestamps, COLUMN_TYPES, DECIMAL_SCALES, ENCRYPTED_COLUMNS)
  end

  # @!endgroup

  # A new, unsaved record. Keys may be Strings or Symbols; values are cast
  # to the column types; unknown keys and `id` are ignored.
  # @example
  #   Article.new(title: "Hello")
  #   Article.new(params.require(:article).permit(:title, :body))
  # @param attrs [Hash{String, Symbol => Object}]
  # @api public
  def initialize(attrs = {}); end

  # The `title` column (`t.string "title"`). Every column's reader raises
  # {Cybertrain::MissingAttributeError} on a record loaded with `select`
  # that left the column out.
  # @return [String, nil]
  # @api public
  attr_accessor :title

  # The `body` column (`t.text "body"`).
  # @return [String, nil]
  # @api public
  attr_accessor :body

  # What `alias_attribute :subject, :title` in the model file adds: the
  # column under its other name. `subject=`, `subject?` and the change
  # methods (`subject_changed?`, `subject_was`, ...) come with it, and
  # `Article.where(subject: "Hello")` and `Article.new(subject: "Hello")`
  # take the name too.
  # @return [String, nil]
  # @see Cybertrain::Model.alias_attribute
  # @api public
  def subject = title

  # @param value [Object] cast as {#title=} casts it
  # @api public
  def subject=(value); end

  # Set by the first {Cybertrain::Model#save save} when nil.
  # @return [Time, nil]
  # @api public
  attr_accessor :created_at

  # Set by every {Cybertrain::Model#save save}.
  # @return [Time, nil]
  # @api public
  attr_accessor :updated_at

  # @return [String] `"Article"`
  # @api public
  def model_name = "Article"

  # The value of a column by name, the way templates read it.
  # @param name [Symbol] the SQL column name (or `:id`); a String gives nil
  # @return [Object, nil] nil for an unknown name
  # @api public
  def read_attribute(name); end

  # Sets a column by name, casting the value to the column's type. Unknown
  # names and `:id` are ignored.
  # @param name [Symbol]
  # @param value [Object]
  # @return [nil]
  # @api public
  def write_attribute(name, value); end

  # {#write_attribute} for each pair.
  # @param attrs [Hash{String, Symbol => Object}]
  # @return [self]
  # @api public
  def assign_attributes(attrs); end

  # `has_many`, from the foreign key `comments.article_id` (or a
  # `has_many :comments` line): this article's comments, as the comments'
  # Relation, so it chains like any query and runs when rows are needed.
  # Add `.to_a` for an Array; templates iterate it as one. When two foreign
  # keys of one table point here, each reader is named
  # `<table>_as_<key stem>` (`messages_as_sender`).
  #
  # When the article was loaded with {Article.includes
  # Article.includes(:comments)}, the relation is created holding the
  # preloaded comments: `to_a`, `each`, `first`, `last`, `size` and
  # `empty?` answer from them without a query; `count` and `exists?` still
  # run SQL, and what a chain method (`where`, `order`, `limit`, ...) answers
  # queries as usual. {Cybertrain::Model#reload reload} forgets them.
  #
  # `build` makes a comment that {Cybertrain::Model#save the article's save}
  # writes too, `create` and `<<` save it at once; `comments=` and
  # `comment_ids=` need the `has_many` line.
  # @example
  #   <% @article.comments.each do |comment| %>
  #   @article.comments.where(approved: true).count
  #   @article.comments.find(params[:id])
  # @return [CommentRelation]
  # @api public
  def comments
    rel = CommentRelation.new("comments").where(article_id: @id)
    return rel if @comments_preloaded.nil?

    rel.preloaded(@comments_preloaded)
  end

  # What a {Cybertrain::Model.validates `uniqueness:`} rule asks: whether
  # another row holds `value` in the column `attr`. Every model gets it,
  # built through the relation (the value is always a bind):
  # `where(attr => value)` -- `LOWER(attr) = LOWER(?)` when
  # `case_sensitive` is false; a nil value is `IS NULL` either way --,
  # narrowed by `where(scope_attr =>
  # scope_value)` when a `scope:` is given, and `where.not(id: exclude_id)`
  # for a saved record, then `exists?`.
  #
  # The model file's `if:` / `unless:` names and `validate` lines are
  # generated too, as `validation_condition?(name)` (a `case` calling the
  # named method, raising ArgumentError for a name the file does not
  # declare; every model has one) and `run_own_rule__rule(owner, key, context)`
  # (the `validate` methods and validators, under their `on:` / `if:` /
  # `unless:`, called where their line stands). A
  # lambda or a block there is a method that the generator makes of it, and
  # a name that the model does not have stops the generator.
  # @example
  #   Article.new.unique_value_taken?(:title, "Hello", nil, nil, 0, false)
  # @param attr [Symbol] the column
  # @param value [Object] the value to look for
  # @param scope_attr [Symbol, nil] a column that must hold `scope_value` too
  # @param scope_value [Object]
  # @param exclude_id [Integer] the record's own id (`0` for a new record)
  # @param case_sensitive [Boolean]
  # @return [Boolean]
  # @raise [ArgumentError] when `attr` is not a column name (case_sensitive
  #   false), or is an encrypted column (a model with `encrypts` checks it
  #   first; the generator already refuses `uniqueness` on such a column)
  # @api public
  def unique_value_taken?(attr, value, scope_attr, scope_value, exclude_id, case_sensitive); end
end

# The relation `spin run gen` writes next to each model (`ArticleRelation`
# for `Article`): the chainable query methods and the methods that load
# records. Start one with {Article.all} or a shortcut such as
# {Article.where}. Each chain method answers a new relation and leaves
# this one as it was, so several queries can start from one base.
# @example
#   Article.where(title: "Hello").order("created_at DESC").limit(5).to_a
#   Comment.where(article_id: @article.id).count
# @api public
class ArticleRelation < Cybertrain::Relation
  # The schema type of a column: `:integer` (`"id"` included), `:float`,
  # `:decimal`, `:boolean`, `:datetime`, `:date`, `:json`, `:binary`,
  # `:string` or `:text`; `:unknown` for a name that is not a column.
  # @example
  #   Article.all.column_type("title") # => :string
  # @param name [String] the SQL column name
  # @return [Symbol]
  # @api public
  def column_type(name) = :unknown

  # A decimal column's `scale:`; -1 for any other column or a decimal
  # declared without one.
  # @param name [String] the SQL column name
  # @return [Integer]
  # @api public
  def decimal_scale(name) = -1

  # Adds conditions, AND-ed with any already there. With a Hash, keys are
  # SQL column names and values are bound, never interpolated:
  #
  # | Value | SQL |
  # | --- | --- |
  # | `nil` | `` `col` IS NULL `` |
  # | an Array | `` `col` IN (?, ?) `` (an empty Array matches nothing; a `nil` in it adds `` OR `col` IS NULL ``) |
  # | a Range `1..5` of Integer, Float, String, Time or Date ends | `` `col` BETWEEN ? AND ? `` |
  # | `1...5`, `5..`, `..5` | `` `col` >= ? AND `col` < ? ``, `` `col` >= ? ``, `` `col` <= ? `` |
  # | a Time | `` `col` = ? `` with the stored datetime text |
  # | `true` / `false` | `` `col` = ? `` with 1 / 0 |
  # | a Relation | `` `col` IN (SELECT ...) ``, of the one column it selects, else `id` |
  # | anything else | `` `col` = ? `` |
  #
  # The name of a `belongs_to` takes a record, nil, an Array of records or a
  # Relation: its key column is compared, and the type column of a
  # polymorphic one. A record that is not saved matches no row. A Hash under
  # an association's or a table's name is the conditions of that joined
  # table.
  #
  # On a datetime column a Date is its midnight in UTC. A json column cannot
  # be compared (ArgumentError). With a String, it is a raw SQL condition
  # with `?` placeholders and the binds after it, or `:name` ones and a Hash,
  # wrapped in parentheses so an `OR` in it stays inside; an Array bind is a
  # list for `IN (?)`. An Array holds such a String and its binds. With no
  # argument it is the relation itself, so `where.not(...)` reads as in
  # Rails; any other argument raises.
  # @example
  #   Article.where(title: ["Hello", "Bye"]).where(body: nil)
  #   Article.where("created_at >= ?", Time.now - 86_400)
  #   Article.where.not(body: nil)
  # @param cond [Hash{Symbol => Object}, String, Array, nil]
  # @param binds [Array] one value per `?` of a String condition, or a Hash
  #   of its `:name` ones
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] for a json column, a record of another model than
  #   the association's, a missing or an unused bind, or a `cond` of another
  #   class
  # @api public
  def where(cond = nil, *binds); end

  # The negation of what {#where} takes, AND-ed with the other conditions:
  # `NOT (a AND b)` over the terms `where` would write (Rails 6.1+). So
  # `where.not(body: nil)` is `NOT (`body` IS NULL)`, `where.not(id: [])`
  # matches every row, and `where.not(kind: "a")` leaves out NULL kinds,
  # as SQL's `!=` does.
  # @example
  #   Article.where.not(title: "Draft")
  # @param cond [Hash{Symbol => Object}, String, Array]
  # @param binds [Array] values for a String condition's placeholders
  # @return [ArticleRelation] a new relation
  # @api public
  def not(cond, *binds) = (rel = dup; rel.add_conditions_not__where(cond, binds); rel)

  # A bounded range on one column: `` `col` >= ? AND `col` <= ? `` (`<` with
  # `exclude_end: true`), either bound nil for an open end. A Time or Date
  # bound is compared as the stored text, which orders as the instant does.
  # @example
  #   Article.where_between(:created_at, Time.now - 86_400, nil)
  # @param column [Symbol, String] a column name
  # @param from [Integer, Float, String, Time, Date, nil]
  # @param to [Integer, Float, String, Time, Date, nil]
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] when both bounds are nil, `column` is not a
  #   column name, or it is a json column
  # @api public
  def where_between(column, from, to, exclude_end: false) = (rel = dup; rel.add_where_between(column, from, to, exclude_end); rel)

  # Rows matching this relation's conditions or the other's: one
  # `((a) OR (b))` term. A side with no conditions matches every row. The
  # joins are this relation's.
  # @example
  #   Article.where(title: "Hello").or(Article.where(body: nil))
  # @param other [ArticleRelation]
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] when the two differ in order, limit, offset or
  #   `distinct`, or when the other joins what this one does not
  # @api public
  def or(other) = (rel = dup; rel.merge_or(other); rel)

  # Adds a raw SQL condition with `?` placeholders, AND-ed with the others.
  # The fragment is used as written, in parentheses: never build it from
  # request data; pass values as binds, one per `?` (an Array is a list for
  # `IN (?)`), or `[{ name: value }]` for `:name` ones.
  # @example
  #   Article.all.where_sql("created_at >= ?", [Time.now - 86_400])
  # @param sql [String]
  # @param binds [Array] one value per `?`
  # @return [ArticleRelation] a new relation
  # @api public
  def where_sql(sql, binds = []) = (rel = dup; rel.add_where_sql(sql, binds); rel)

  # Adds a substring match on one column, AND-ed with the others:
  # `` `col` LIKE ? ESCAPE '\' `` with `%text%` bound, the text's `\`, `%`
  # and `_` escaped ({Cybertrain::Cast.like_escape}), so a search box's
  # input is matched literally. Case-insensitive for ASCII, as SQLite's
  # LIKE is; NULL never matches. A prefix search writes its own pattern
  # through {#where_sql}.
  # @example
  #   Article.where_like(:title, params[:q].to_s).order("title").to_a
  #   prefix = Cybertrain::Cast.like_escape(params[:q].to_s) + "%"
  #   Article.all.where_sql("title LIKE ? ESCAPE '\\'", [prefix])
  # @param column [Symbol, String] a column name
  # @param text [String]
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] when `column` is not a column name
  # @api public
  def where_like(column, text) = (rel = dup; rel.add_where_like(column, text); rel)

  # Orders by the terms given, behind those there are already
  # ({#reorder} replaces them). A String is a comma-separated list of
  # `column [ASC|DESC]`; a column may name its table (`articles.title`),
  # stand in a function of one argument (`LOWER(title)`) and be followed by
  # `COLLATE name` and `NULLS FIRST` or `NULLS LAST`. A Hash of a joined
  # table's columns goes under its name or its association's. nil and `""`
  # add nothing. Request data must go through an allowlist first, since
  # even a well-formed term can name a column the client must not sort by.
  # @example
  #   Article.order(:title, created_at: :desc)
  #   Article.order("created_at DESC NULLS LAST, id")
  #   SORTS = { "title" => "title", "newest" => "created_at DESC" }
  #   Article.order(SORTS.fetch(params[:sort].to_s, "id"))
  #   Article.joins(:comments).order(comments: { id: :desc })
  #   Article.order(Arel.sql("LENGTH(title) + LENGTH(body)"))
  # @param args [Array<String, Symbol, Hash, Cybertrain::SqlLiteral, nil>]
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] for anything else, and for no argument: mark raw
  #   SQL with `Arel.sql`, or use {#order_sql}
  # @api public
  def order(*args) = (rel = dup; rel.add_orders__order(args); rel)

  # {#order}, in place of the order so far; `reorder(nil)` leaves none.
  # @return [ArticleRelation] a new relation
  # @api public
  def reorder(*args) = (rel = dup; rel.set_reorder__order(args); rel)

  # Turns every term of the order around; by `id` descending without one.
  # @return [ArticleRelation] a new relation
  # @api public
  def reverse_order = (rel = dup; rel.set_reversed__order; rel)

  # The rows with one of the values in this column, in the order of the
  # values.
  # @example
  #   Article.in_order_of(:status, ["draft", "published"])
  # @param column [Symbol, String] a column name
  # @param values [Array]
  # @param filter [Boolean] false keeps the other rows too, at the end
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] when `column` is not a column of the table
  # @api public
  def in_order_of(column, values, filter: true) = (rel = dup; rel.set_in_order_of__order(column, values, filter); rel)

  # {#where}, in place of the earlier conditions on the same columns
  # (conditions written as SQL text stay).
  # @example
  #   Article.where(title: "a", body: "b").rewhere(title: "c")
  # @return [ArticleRelation] a new relation
  # @api public
  def rewhere(cond, *binds) = (rel = dup; rel.set_rewhere__rewrite(cond, binds); rel)

  # Negates the conditions so far, as a whole.
  # @return [ArticleRelation] a new relation
  # @api public
  def invert_where = (rel = dup; rel.set_inverted__rewrite; rel)

  # Leaves out records, given as records, their ids, Arrays of these or a
  # relation. `without` is the same.
  # @example
  #   Article.excluding(@article).limit(5)
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] for a record or a relation of another model
  # @api public
  def excluding(*given) = (rel = dup; rel.add_excluding__rewrite(given); rel)

  # Takes parts of the query off: `:where`, `:order`, `:limit`, `:offset`,
  # `:select`, `:includes`, `:preload`, `:joins`, `:left_outer_joins`,
  # `:lock`, `:having`, or with `where:` the conditions on those columns.
  # @example
  #   Article.recent.unscope(:order, where: :status)
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] for another name
  # @api public
  def unscope(*args) = (rel = dup; rel.set_unscope__rewrite(args); rel)

  # A new relation of all the model's rows. Takes no block.
  # @return [ArticleRelation] a new relation
  # @api public
  def unscoped(&blk); end

  # Adds what another relation asks for. Of the same model: its conditions
  # replace the ones on the same columns, its limit and offset win, its lock
  # is taken when this relation has none, and its order, select, joins and
  # includes are added. Of another model: its conditions, joins and order,
  # under its table's name, which a `joins` has to bring in. A Hash has the
  # parts of a query: `where:`, `order:`,
  # `limit:`, `offset:`, `select:`, `distinct: true`, `joins:`,
  # `left_outer_joins:`, `includes:`, `preload:`, `eager_load:`, `unscope:`
  # and `lock:`.
  # @example
  #   Article.joins(:comments).merge(Comment.where(approved: true))
  #   Article.all.merge(where: { title: "Hello" }, limit: 5)
  # @param other [Cybertrain::Relation, Hash]
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] for a select or includes of another model's, and
  #   for a second join of a table, or another key of a Hash
  # @api public
  def merge(other) = (rel = dup; rel.add_merge__rewrite(other); rel)

  # Adds a raw ORDER BY fragment, as `order(Arel.sql(sql))` does. Never pass
  # request data. {#last} and {#reverse_order} turn it around term by term.
  # @example
  #   Article.order_sql("COALESCE(title, body) DESC")
  # @param sql [String]
  # @return [ArticleRelation] a new relation
  # @api public
  def order_sql(sql) = (rel = dup; rel.add_order_sql(sql); rel)

  # @param n [Integer] at most this many rows; `0` returns none
  # @return [ArticleRelation] a new relation
  # @api public
  def limit(n) = (rel = dup; rel.set_limit(n); rel)

  # @param n [Integer] skip this many rows (works without a {#limit})
  # @return [ArticleRelation] a new relation
  # @api public
  def offset(n) = (rel = dup; rel.set_offset(n); rel)

  # `SELECT DISTINCT`: the column readers return each value once
  # (`distinct.pluck(:kind)`, `ids`). A record carries its id, so every row
  # is distinct and `to_a`, `size` and {Cybertrain::Relation#count count} of
  # a distinct relation are the same as without it. Behind a {#select} of one
  # column `count` is the number of its values; behind one of several it
  # raises ArgumentError.
  # @return [ArticleRelation] a new relation
  # @api public
  def distinct = (rel = dup; rel.set_distinct; rel)

  # A relation that matches no row: `count`, `exists?`, `update_all` and
  # `delete_all` answer 0 / false without a query, the readers are empty.
  # @return [ArticleRelation] a new relation
  # @api public
  def none = (rel = dup; rel.set_none; rel)

  # Loads only these columns, and `id`, into the records (`SELECT id,
  # title ...`): `to_a`, `each`, `first`, `last`, `find`, `find_by` and
  # `find_each` use it; `exists?`, `pluck` and the aggregates keep their own
  # SELECT. `count` after a `select` of one column counts the rows where it is
  # not NULL, as in Rails: `count(:all)` counts every row. A column left out raises
  # {Cybertrain::MissingAttributeError} from its reader and from
  # `read_attribute`, is not in `attributes` / `to_json`, and `save` leaves
  # it as it is stored; `update` / `write_attribute` of it load it. A name
  # that is not a column raises ArgumentError. A second `select` adds to the
  # list (`unscope(:select)` empties it).
  # @example
  #   Article.select(:id, :title).order(created_at: :desc).limit(20)
  #
  # With a block instead, the records it is true for.
  # @param names [Array<Symbol, String>] column names
  # @yieldparam article [Article]
  # @return [ArticleRelation, Array<Article>]
  # @raise [ArgumentError] for a name that is not a column, or none
  # @api public
  def select(*names, &blk); end

  # A HAVING clause for the grouped readers
  # ({Cybertrain::Relation#count_by count_by},
  # {Cybertrain::Relation#sum_float_by sum_float_by},
  # {Cybertrain::Relation#average_by average_by}, ...), in parentheses and
  # ANDed onto an earlier one; its values bind through `?`. Every other
  # reader of a relation with a HAVING raises ArgumentError rather than
  # drop it, and so does a grouped reader under a limit or offset. The
  # text is trusted SQL, like {#order_sql}'s: never build it from request
  # data.
  # @example
  #   Reading.all.having_sql("SUM(value) > ?", [2.0]).sum_float_by(:kind, :value)
  #   # => {"a" => 3.0}
  # @param sql [String] SQL text
  # @param binds [Array] values for its `?` placeholders
  # @return [ArticleRelation] a new relation
  # @api public
  def having_sql(sql, binds = []) = (rel = dup; rel.set_having_sql(sql, binds); rel)

  # Preloads the named associations when {#to_a} (or {#each}) loads the
  # records: one more query per association (`Comment.where(article_id:
  # ids)` for a has_many or has_one, `User.where(id: author_ids)` for a
  # belongs_to, the ids split into chunks of
  # {Cybertrain::DB::Connection#variable_limit} when there are more), its
  # rows handed to each record's reader, so `article.comments.size` or
  # `comment.article` in a loop runs no query of its own; a record with no
  # child gets an empty list, a missing parent nil. {#first}, {#last} and the
  # finders do it for their one record, {#find_each} for each batch. A Hash
  # names what to load below an association (`comments: [:likes]`). Counting
  # ignores it, but `pluck`, `sum` and `average` raise after an `includes` of
  # anything but a `belongs_to`: Rails joins there. Use {#preload} for them.
  # With no names it does nothing.
  # @example
  #   @articles = Article.order(created_at: :desc).includes(:comments).to_a
  #   # in the template, @articles.each { |a| a.comments.size } runs no query
  # @param names [Array<Symbol, String, Hash, Array>] association names of Article
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] for a name that is no association of Article
  # @api public
  def includes(*names); end

  # Loads as {#includes} does, and changes no calculation: `pluck`, `sum` and
  # `average` work after it.
  # @return [ArticleRelation] a new relation
  # @api public
  def preload(*names); end

  # {#includes}, and a LEFT OUTER JOIN of each association named, so that
  # {#where} and {#order} may use its table. Each record is loaded once.
  # @example
  #   Article.eager_load(:comments).where(comments: { approved: true })
  # @param names [Array<Symbol, Hash>] a nested name is preloaded, not joined
  # @return [ArticleRelation] a new relation
  # @raise [ArgumentError] for an unknown or a polymorphic association
  # @api public
  def eager_load(*names); end

  # Changes nothing: Rails' hint for `includes`. Use `joins` or
  # {#eager_load} to name another table in a condition.
  # @return [ArticleRelation] a new relation
  # @api public
  def references(*names) = dup

  # The relation answers `to_a`, `each`, `first`, `last`, `size` and
  # `empty?` from `records`: what a has_many reader returns after
  # {#includes}. `count` and `exists?` still query, and so does what a
  # chain method answers.
  # @param records [Array<Article>]
  # @return [ArticleRelation]
  # @api public
  def preloaded(records); end

  # An independent copy of this relation, of the same class: a later
  # change of either leaves the other as it was. Nothing runs: the copy is
  # as lazy as its source. The chain methods need no copy, since each
  # answers a new relation. {#page} and {#keyset_page} narrow the relation
  # they are called on, so `base.dup.page(...)` leaves `base` as it was. A
  # copy of a {#preloaded} relation answers from the same records.
  # @example
  #   base = Article.where("created_at >= ?", since)
  #   first_page = base.dup
  #   page = first_page.page(1, per: 20)
  #   total = base.count
  # @return [ArticleRelation] a new relation
  # @api public
  def dup; end

  # Runs the query, then the {#includes} queries. Templates iterate an
  # Array, so controllers usually end a query with `to_a`. A
  # {#preloaded} relation answers a new Array of its records (changing it
  # leaves the association as it was).
  #
  # Enumerable's and Array's methods read the records in the same way and
  # answer as the Array would: `map`, `group_by`, `sort_by`, `reduce`,
  # `partition`, `index_by`, `[]`, `+`, `reverse` and the others of
  # cybertrain/relation/records.rb.
  # @example
  #   @articles = Article.all.to_a
  #   Article.recent.map(&:title)
  # @return [Array<Article>]
  # @api public
  def to_a; end

  # `to_a.each`.
  # @yieldparam article [Article]
  # @api public
  def each(&blk) = to_a.each(&blk)

  # The first record by the relation's order (by id when it has none),
  # from the {#offset} on. A {#preloaded} relation answers its first
  # preloaded record (preloaded children come in id order) without a query.
  # With a count, an Array of up to so many.
  # @param count [Integer, nil]
  # @return [Article, nil, Array<Article>]
  # @api public
  def first(count = nil); end

  # Without a limit or offset, the first record of the reversed order (the
  # highest id when there is no order); with them, the last record of that
  # window. A {#preloaded} relation answers its last preloaded record
  # without a query. With a count, an Array of the last ones, in the
  # relation's order.
  # @param count [Integer, nil]
  # @return [Article, nil, Array<Article>]
  # @raise [ArgumentError] for a negative count
  # @api public
  def last(count = nil); end

  # {#first} and {#last}, raising instead of answering nil.
  # @return [Article]
  # @raise [Cybertrain::RecordNotFound] `"Couldn't find Article"`
  # @api public
  def first!; end

  # @see #first!
  # @return [Article]
  # @api public
  def last!; end

  # The second record, by the order {#first} takes.
  # @return [Article, nil]
  # @api public
  def second; end

  # `fourth`, `fifth`, `forty_two`, `second_to_last` and `third_to_last`
  # too; each has a form with `!` that raises instead of answering nil.
  # @return [Article, nil]
  # @api public
  def third; end

  # Whether the record is one of the relation's: one query by its id, none
  # for a {#preloaded} relation. `member?` is the same, `exclude?` the
  # opposite.
  # @param record [Cybertrain::Model]
  # @return [Boolean]
  # @api public
  def include?(record); end

  # A record, in the relation's order if it has one and in none otherwise;
  # with a count, an Array of up to so many.
  # @param count [Integer, nil]
  # @return [Article, nil, Array<Article>]
  # @api public
  def take(count = nil); end

  # @return [Article]
  # @raise [Cybertrain::RecordNotFound] `"Couldn't find Article"`
  # @api public
  def take!; end

  # The only record there is.
  # @return [Article]
  # @raise [Cybertrain::RecordNotFound] when there is none
  # @raise [Cybertrain::SoleRecordExceeded] when there are several
  # @api public
  def sole; end

  # `where(conditions).sole`.
  # @return [Article]
  # @api public
  def find_sole_by(conditions, *binds); end

  # `where(conditions).first`.
  # @param conditions [Hash{Symbol => Object}]
  # @return [Article, nil]
  # @api public
  def find_by(conditions) = where(conditions).first

  # {#find_by}, raising when nothing matches.
  # @param conditions [Hash{Symbol => Object}]
  # @return [Article]
  # @raise [Cybertrain::RecordNotFound] `"Couldn't find Article"`
  # @api public
  def find_by!(conditions); end

  # Whether a row matches: the relation's, or among them the one with this
  # id or these columns. The relation itself is not narrowed.
  # @example
  #   Article.exists?(5)
  #   Article.where(status: "draft").exists?(title: "Hello")
  # @param conditions [Integer, String, Hash{Symbol => Object}, nil] an id or a Hash of columns
  # @return [Boolean]
  # @api public
  def exists?(conditions = nil); end

  # Whether there is a row; with a block, whether it holds for one of the
  # records.
  # @return [Boolean]
  # @api public
  def any?(&blk); end

  # The opposite of {#any?}.
  # @return [Boolean]
  # @api public
  def none?(&blk); end

  # Whether there is more than one row.
  # @return [Boolean]
  # @api public
  def many?; end

  # {#find_by}, or else a new record with the same attributes and the
  # relation's own equality conditions, saved; the block gets it before
  # that. When another process inserts the row in the meantime and a unique
  # index refuses this one, that row is found and answered. The relation
  # itself is not narrowed.
  # @example
  #   Tag.find_or_create_by(name: "ruby") { |tag| tag.color = "red" }
  # @param conditions [Hash{Symbol => Object}]
  # @return [Article] unsaved when it is not valid (its `errors` say why)
  # @api public
  def find_or_create_by(conditions, &blk); end

  # {#find_or_create_by}, raising when the record is not valid.
  # @return [Article]
  # @raise [Cybertrain::RecordInvalid]
  # @api public
  def find_or_create_by!(conditions, &blk); end

  # {#find_or_create_by} without the save.
  # @param conditions [Hash{Symbol => Object}]
  # @return [Article]
  # @api public
  def find_or_initialize_by(conditions, &blk); end

  # Inserts first, and finds the row by `conditions` when a unique index
  # refuses it. The insert has a savepoint in an open transaction, which
  # therefore goes on.
  # @param conditions [Hash{Symbol => Object}] the columns of the index
  # @return [Article]
  # @raise [Cybertrain::RecordNotFound] when the row in the way does not
  #   match `conditions` and the relation
  # @api public
  def create_or_find_by(conditions, &blk); end

  # {#create_or_find_by}, raising when the record is not valid.
  # @return [Article]
  # @api public
  def create_or_find_by!(conditions, &blk); end

  # The relation's first record, or else a new one with its equality
  # conditions and `attrs`, saved; the block gets it before that.
  # @example
  #   Article.where(title: "Hello").first_or_create(body: "...")
  # @return [Article]
  # @api public
  def first_or_create(attrs = {}, &blk); end

  # {#first_or_create}, raising when the record is not valid.
  # @return [Article]
  # @api public
  def first_or_create!(attrs = {}, &blk); end

  # {#first_or_create} without the save.
  # @return [Article]
  # @api public
  def first_or_initialize(attrs = {}, &blk); end

  # `where(conditions).delete_all`: no callback runs.
  # @return [Integer] the rows deleted
  # @api public
  def delete_by(conditions, *binds); end

  # `where(conditions).destroy_all`: the callbacks run.
  # @return [Array<Article>] the destroyed records
  # @api public
  def destroy_by(conditions, *binds); end

  # Loads the matching records and calls {Cybertrain::Model#destroy destroy}
  # on each, so the destroy callbacks run (one DELETE per record; use
  # {Cybertrain::Relation#delete_all delete_all} for one statement).
  # @return [Array<Article>] the destroyed records
  # @api public
  def destroy_all; end

  # Yields every matching record, loading `batch_size` rows at a time
  # (`id > last_id ORDER BY id LIMIT batch_size`), so a large table is
  # walked without loading it whole. Records come in id order, whatever the
  # relation's own order; its limit and offset hold.
  # @example
  #   Article.where(body: nil).find_each(batch_size: 500) { |a| a.update_columns(body: "") }
  # @param batch_size [Integer] rows per query, at least 1
  # @param batch [Integer, nil] the older name of `batch_size:`
  # @param start [Integer, nil] the id to begin with
  # @param finish [Integer, nil] the id to end with
  # @param order [Symbol] `:asc` or `:desc`
  # @yieldparam article [Article]
  # @return [nil]
  # @api public
  def find_each(batch_size: 1000, batch: nil, start: nil, finish: nil, order: :asc, &blk); end

  # {#find_each} that yields each batch as an Array.
  # @yieldparam articles [Array<Article>]
  # @return [nil]
  # @api public
  def find_in_batches(batch_size: 1000, start: nil, finish: nil, order: :asc, &blk); end

  # Yields each batch as a relation, or without a block writes them all, a
  # batch at a time.
  # @example
  #   Article.in_batches(of: 500) { |articles| articles.update_all(views: 0) }
  #   Article.where(draft: true).in_batches(of: 500).delete_all
  # @yieldparam articles [ArticleRelation]
  # @return [Cybertrain::BatchEnumerator]
  # @api public
  def in_batches(of: 1000, start: nil, finish: nil, order: :asc, &blk); end

  # The record with this id within the relation; with several ids, or an
  # Array of them, an Array of the records in the order of the ids, or of
  # the relation when it has one. With a block, the first record it is
  # true for, or nil.
  # @example
  #   Comment.where(article_id: @article.id).find(params[:id])
  # @param ids [Array<Integer, String>]
  # @return [Article, nil, Array<Article>]
  # @raise [Cybertrain::RecordNotFound]
  # @api public
  def find(*ids, &blk); end

  # The number of {#preloaded} records, else the same as
  # {Cybertrain::Relation#count count}.
  # @return [Integer]
  # @api public
  def size; end

  # Whether the {#preloaded} records are none, else `!exists?`.
  # @return [Boolean]
  # @api public
  def empty?; end
end

# The other side of {Article#comments}: what `spin run gen` writes for a
# `comments` table with `t.references :article` (an `article_id` column and
# a foreign key to `articles`). It has the same finders as {Article}, through
# `CommentRelation`.
# @api public
class Comment < Cybertrain::Model
  # @return [CommentRelation]
  # @api public
  def self.all = CommentRelation.new("comments")

  # @param cond [Hash{Symbol => Object}, String, nil]
  # @return [CommentRelation]
  # @api public
  def self.where(cond = nil, *binds) = all.where(cond, *binds)

  # @return [String, nil]
  # @api public
  attr_accessor :commenter

  # @return [String, nil]
  # @api public
  attr_accessor :body

  # The foreign key; `0` until set (`references` columns are `null: false`).
  # @return [Integer]
  # @api public
  attr_accessor :article_id

  # `belongs_to`, from the foreign key `article_id` (or a
  # `belongs_to :article` line): the article, or nil when there is none. The
  # answer is kept for the `article_id` it was read for: the next call with
  # the same key runs no query, a changed key reads again, and
  # {Cybertrain::Model#reload reload} forgets it. When a column already has
  # the name, the reader is `<stem>_as_<column>` (`author_as_author_id`).
  # @return [Article, nil]
  # @api public
  def article
    return @article_record if @article_loaded && @article_loaded_key == @article_id

    @article_record = Article.find_by(id: @article_id)
    @article_loaded = true
    @article_loaded_key = @article_id
    @article_record
  end

  # Points the comment to an article: stores its id in `article_id` and keeps
  # the record, which {#article} then answers. nil clears the key. Also
  # through `Comment.new(article: article)`, `create` and `update`. An
  # unsaved article is saved with the comment, before it. `def article=` in
  # app/models/comment.rb replaces it, and reaches it with `super`.
  # @param record [Article, nil]
  # @raise [ArgumentError] for a record of another model
  # @api public
  def article=(record)
    raise ArgumentError, "article= takes Article (or nil); give a key as article_id:" unless record.nil? || record.is_a?(Article)

    write_attribute(:article_id, record.nil? ? nil : record.id)
    @article_record = record
    @article_loaded = true
    @article_loaded_key = @article_id
  end
end

# The relation for {Comment}; the same methods as {ArticleRelation}.
# @api public
class CommentRelation < Cybertrain::Relation
end

# What `spin run gen` writes into `gen/jobs.rb` for a job class in
# app/jobs, here the example of {Cybertrain::Job::Base}:
#
#     class WelcomeJob < Cybertrain::Job::Base
#       retry_on Cybertrain::Mailer::TimeoutError, wait: 60, attempts: 5
#       discard_on ArgumentError
#       limits_concurrency to: 1, key: "user_id"
#
#       def perform(args)
#         user = User.find(Cybertrain::Cast.int(args["user_id"]))
#         Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello!\n")
#       end
#     end
#
# The generated file reopens the class with the class methods below and
# registers it, `Cybertrain::Job.register("WelcomeJob", concurrency: 1,
# concurrency_key: "user_id", max_attempts: 5) { |run| WelcomeJob.run_job(run) }`
# ({Cybertrain::Job.register}); gen/app.rb loads it after the job files.
# Every job class gets the same methods under its own name; a namespaced
# one (`Admin::ReportJob` in app/jobs/admin/report_job.rb) is reopened in
# its modules and keeps its full name as its kind. See
# {Cybertrain::Job::Base} for the macros.
# @api public
class WelcomeJob < Cybertrain::Job::Base
  # The kind its rows carry in `cybertrain_jobs.kind`: the class name.
  # @return [String] `"WelcomeJob"`
  # @api public
  def self.job_kind = "WelcomeJob"

  # Queues the job to run as soon as a worker is free: the row's payload is
  # `JSON.generate(args)`, which {Cybertrain::Job::Base#perform perform} receives parsed back.
  # @example
  #   WelcomeJob.perform_later("user_id" => user.id)
  # @param args [Hash{String => Object}] the job's arguments (a JSON object)
  # @return [Integer] the job's id
  # @raise [ArgumentError] when args is not a Hash, or the class's
  #   `limits_concurrency key:` field is missing from it ({Cybertrain::Job.enqueue})
  # @api public
  def self.perform_later(args = {}); end

  # {.perform_later}, run no earlier than `time`.
  # @param time [Time]
  # @param args [Hash{String => Object}]
  # @return [Integer] the job's id
  # @raise [ArgumentError] as {.perform_later}
  # @api public
  def self.perform_at(time, args = {}); end

  # {.perform_later}, run no earlier than `seconds` from now.
  # @param seconds [Integer, Float]
  # @param args [Hash{String => Object}]
  # @return [Integer] the job's id
  # @raise [ArgumentError] as {.perform_later}
  # @api public
  def self.perform_in(seconds, args = {}); end

  # Runs {Cybertrain::Job::Base#perform perform} at once on the calling thread: no row, no retry policy,
  # no rescue (an exception propagates), the shape a test wants. The args
  # are copied with {Cybertrain::Cast.hash} (keys as Strings), which is
  # shallow: nested values stay the objects given, where a worker sees
  # them parsed back from JSON.
  # @param args [Hash{String => Object}]
  # @return [nil]
  # @raise [ArgumentError] when args is not a Hash
  # @api public
  def self.perform_now(args = {}); end

  # What the worker runs for each attempt (the block given to
  # {Cybertrain::Job.register}): `perform(run.run_args)` inside one
  # `rescue` arm per `retry_on` / `discard_on` line, in declaration order,
  # so the first matching line wins. A `retry_on` arm calls
  # {Cybertrain::Job.retry_later} and runs {Cybertrain::Job::Base#retries_exhausted}
  # only when that answered {Cybertrain::Job::OUTCOME_FAILED}; a
  # `discard_on` arm calls {Cybertrain::Job.discard}. An exception no line
  # matches follows the default retry policy.
  # @param run [Cybertrain::Job::Run]
  # @return [nil]
  # @api public
  def self.run_job(run); end
end

# What `spin run gen` writes into `gen/controllers.rb` for
# `jobs_page "/admin/jobs", before_action: :require_admin` in
# `config/routes.rb` ({Cybertrain::Gen::Mapper#jobs_page}): the jobs page's
# controller, after the application's own. It inherits ApplicationController,
# so the application's layout, CSRF protection and helpers apply; the
# `before_action` line is there only when `jobs_page` names one (without it
# the page is open, and `spin run gen` prints a warning). The guard runs
# after ApplicationController's own callbacks (with `generate
# authentication`, a visitor is sent to sign in first), unless `jobs_page`
# also gives `skip_before_action:`: then a `skip_before_action` line leaves
# that one inherited callback out. `generate authentication` draws
# `jobs_page "/admin/jobs", before_action: :require_admin,
# skip_before_action: :require_authentication`, so require_admin alone
# answers a visitor, with a 404 rather than a redirect that shows the page
# exists. The actions hand
# the work to {Cybertrain::JobsPage}; the POST ones redirect back to the page
# (303) with a flash notice. `retry` is a Ruby keyword, so the routes call
# `<action>_action` methods for the row and bulk actions:
#
# | Verb | Path | Action | Method |
# | --- | --- | --- | --- |
# | GET | `/admin/jobs` | `index` | `index` |
# | POST | `/admin/jobs/retry_all` | `retry_all` | `retry_all_action` |
# | POST | `/admin/jobs/discard_all` | `discard_all_failed` | `discard_all_failed_action` |
# | POST | `/admin/jobs/:id/retry` | `retry` | `retry_action` |
# | POST | `/admin/jobs/:id/discard` | `discard` | `discard_action` |
# | POST | `/admin/jobs/:id/delete` | `delete` | `delete_action` |
# @api public
class CybertrainJobsController < ApplicationController
  before_action :require_admin

  # The page ({Cybertrain::JobsPage.page_html}), `?page=N`, in the layout.
  # @return [nil]
  # @api public
  def index
    render html: Cybertrain::JobsPage.page_html(self, "/admin/jobs")
  end

  # Queues every failed job again ({Cybertrain::JobsPage.retry_all}).
  # @return [nil]
  # @api public
  def retry_all_action
    flash[:notice] = Cybertrain::JobsPage.retry_all_notice
    redirect_to "/admin/jobs", status: :see_other
  end

  # Discards every failed job ({Cybertrain::JobsPage.discard_all_failed}).
  # @return [nil]
  # @api public
  def discard_all_failed_action
    flash[:notice] = Cybertrain::JobsPage.discard_all_failed_notice
    redirect_to "/admin/jobs", status: :see_other
  end

  # Queues the failed or discarded job `params[:id]` again
  # ({Cybertrain::JobsPage.retry_job}).
  # @return [nil]
  # @api public
  def retry_action
    flash[:notice] = Cybertrain::JobsPage.retry_notice(params[:id])
    redirect_to "/admin/jobs", status: :see_other
  end

  # Discards the failed job `params[:id]` ({Cybertrain::JobsPage.discard_job}).
  # @return [nil]
  # @api public
  def discard_action
    flash[:notice] = Cybertrain::JobsPage.discard_notice(params[:id])
    redirect_to "/admin/jobs", status: :see_other
  end

  # Deletes the failed or discarded job `params[:id]`
  # ({Cybertrain::JobsPage.delete_job}).
  # @return [nil]
  # @api public
  def delete_action
    flash[:notice] = Cybertrain::JobsPage.delete_notice(params[:id])
    redirect_to "/admin/jobs", status: :see_other
  end
end

# What `spin run gen` writes into `gen/concerns.rb` for a controller concern
# ({ActiveSupport::Concern}) with `class_methods`:
#
#     # app/controllers/concerns/admin_gate.rb
#     module AdminGate
#       extend ActiveSupport::Concern
#
#       included do
#         before_action :require_admin
#         helper_method :admin?
#       end
#
#       class_methods do
#         def per_page = 20
#       end
#
#       def admin? = Current.user&.admin?
#     end
#
# Each `def` of the `class_methods` block becomes a method of the concern,
# with the same parameters and body.
#
# The application loads the concern itself from
# `gen/concerns/controllers/concerns/admin_gate.rb` (a model concern from
# `gen/concerns/models/concerns/<name>.rb`): the file as written, line for
# line, with the lines of its `included do ... end` and `class_methods do
# ... end` blocks left empty and a comment naming it as generated at the
# end. Those blocks take effect only where gen/concerns.rb splices them,
# so a block in them may call the including class's methods without a
# receiver (`scope :visible, -> { where(hidden: 0) }`).
#
# A model concern's `included` body is spliced the same way into each
# model that includes it, between
# {Cybertrain::Model.model_concern_insert_at model_concern_insert_at}
# (the count of the model's own `validates` calls above the `include`, and
# the concern's name, for the place of its callbacks) and
# {Cybertrain::Model.model_concern_insert_done model_concern_insert_done};
# its scopes, associations, `validate` and `encrypts` lines and its
# instance methods count, for gen/models, as written at the `include`:
#
#     class Post
#       # Visible (include Visible at app/models/post.rb:4)
#       model_concern_insert_at(1, "Visible")
#       validates :body, length: { maximum: 10000 }
#       scope :visible, -> { where(hidden: 0) }
#       model_concern_insert_done
#     end
# @api public
module AdminGate
  # `def per_page = 20` from the `class_methods` block.
  # @return [Integer]
  # @api public
  def self.per_page = 20
end

module Admin
  # What `spin run gen` writes into `gen/concerns.rb` for a controller that
  # includes a concern (here `include AdminGate` in `module Admin; class
  # ArticlesController < ApplicationController`, below one `before_action`
  # of its own). The class is reopened (inside its modules) with a
  # forwarder per `class_methods` method, then the concern's `included`
  # body, as written, between
  # {Cybertrain::Controller.concern_insert_at concern_insert_at} and
  # {Cybertrain::Controller.concern_insert_done concern_insert_done}, so its
  # callbacks run where the `include` line is:
  #
  #     module Admin
  #       class ArticlesController
  #         def self.per_page(...) = AdminGate.per_page(...)
  #
  #         # AdminGate (include AdminGate at app/controllers/admin/articles_controller.rb:4)
  #         concern_insert_at(1, 0)
  #         before_action :require_admin
  #         rate_limit to: 30, within: 60, by: :account_key, unless: :admin?, name: "admin"
  #         helper_method :admin?
  #         layout "admin", except: [:show]
  #         concern_insert_done
  #       end
  #     end
  #
  # gen/controllers.rb adds the concern's callback methods to the class's
  # `run_callback` table (with the `with:` methods of `rate_limit` lines),
  # writes `rate_limit_key` and `rate_limit_condition?` for their `by:`
  # and `if:` / `unless:` methods, and adds the ivars its methods assign to
  # `view_assigns`; for the `helper_method` names of the class and of the
  # concerns it includes, it writes `helper_method?` and
  # `call_helper_method`; for the `layout` lines of the class and of its
  # concerns' `included` blocks, it writes {#controller_layout} (here
  # AdminGate's `layout "admin", except: [:show]`, then the class's own
  # `layout :choose_layout` below the `include`, `choose_layout` being a
  # method of the controller that returns a layout name, false or nil).
  # @api public
  class ArticlesController < ApplicationController
    # Forwards to {AdminGate.per_page}: `self.class.per_page` in an action.
    # @return [Integer]
    # @api public
    def self.per_page(...) = AdminGate.per_page(...)

    # The layout the action renders in: the last `layout` line's (a
    # concern's counts at its `include` line), or the parent's (`super`)
    # for an action its `only:` / `except:` leave out. `layout "x"` is
    # `"layouts/x"`, `layout false` `""` (none), and `layout :m` m's value
    # (a name; false for none; nil for the parent's). The parameter and
    # locals have names no application method has.
    # @param layout_action__ [String] the action's name
    # @return [String] the layout's name, `""` for none
    # @api public
    def controller_layout(layout_action__)
      if layout_action__ != "show"
        return "layouts/admin"
      end
      layout_chosen__ = choose_layout
      return super if layout_chosen__.nil?
      layout_chosen__ == false ? "" : Cybertrain::Controller.layout_path(layout_chosen__.to_s)
    end

    # Whether a template's receiverless call `name` is one of this
    # controller's helper methods (`helper_method :admin?`);
    # a name it does not declare goes to the parent's table.
    # @param name [String]
    # @return [Boolean]
    # @api private
    def helper_method?(name)
      case name
      when "admin?" then true
      else super
      end
    end

    # Calls the helper method with the template's arguments, checked as an
    # application helper's are (a wrong count or an unknown keyword raises
    # ArgumentError).
    # @param name [String]
    # @param args [Array]
    # @param kwargs [Hash{String => Object}]
    # @return [Object]
    # @api private
    def call_helper_method(name, args, kwargs)
      case name
      when "admin?"
        Cybertrain::Template::Helpers.helper_arity!(name, args, 0, 0)
        Cybertrain::Template::Helpers.helper_no_keywords!(name, kwargs)
        admin?
      else super
      end
    end

    # The key of a `rate_limit ..., by: :account_key` line of this
    # controller or of its concerns' `included` blocks: the
    # method's value as a String; a name it does not know goes to the
    # parent's table. A `rate_limit` line's `with:` method is an arm of
    # `run_callback`.
    # @param name [Symbol] the `by:` method's name
    # @return [String]
    # @api private
    def rate_limit_key(name)
      case name
      when :account_key then account_key.to_s
      else super
      end
    end

    # Whether the `if:` / `unless:` method of a `rate_limit` line
    # (`unless: :admin?`) answers true; a name it does not know goes to
    # the parent's table.
    # @param name [Symbol] the method's name
    # @return [Boolean]
    # @api private
    def rate_limit_condition?(name)
      case name
      when :admin? then !!admin?
      else super
      end
    end
  end
end

module Gen
  # The `*_path` and `*_url` helpers `spin run gen` writes into
  # `gen/routes.rb`, one pair per named route in `config/routes.rb`. They are
  # included into every controller and resolved by name in templates. These
  # are the ones this part of examples/blog's routes generates:
  #
  #     Rails.application.routes.draw do
  #       root "articles#index"
  #       resources :articles do |articles|
  #         articles.resources :comments, only: [:create, :destroy]
  #       end
  #     end
  #
  # Arguments are positional, one per `:param` in the path: a record (its
  # {Cybertrain::Model#to_param to_param}, the id), an Integer or a String,
  # percent-encoded as one segment. nil raises `ArgumentError "missing route
  # parameter"`. `*_url` prepends {Cybertrain.url_root}.
  #
  # Keywords after them land in the trailing `options` Hash:
  # `format:` adds an extension, `anchor:` a fragment, and every other key
  # becomes a query parameter, in the order given, escaped. A nil value
  # leaves its key out, an Array gives `key[]=v` per element, a Hash raises
  # ArgumentError. The same keywords work on a path helper in a template.
  #
  #     article_path(@article, page: 2)                 # => "/articles/3?page=2"
  #     article_path(@article, format: :json)           # => "/articles/3.json"
  #     articles_path(q: "a b", tag: ["x", "y"])        # => "/articles?q=a+b&tag%5B%5D=x&tag%5B%5D=y"
  #     article_path(@article, page: 2, anchor: "c")    # => "/articles/3?page=2#c"
  #
  # See {Cybertrain::Routes.draw} for the names each route gets.
  # @api public
  module UrlHelpers
    # @param options [Hash{Symbol => Object}] `format:`, `anchor:` and query keys
    # @return [String] `"/"`
    # @api public
    def root_path(options = {}) = Cybertrain::Gen.with_options("/", options)

    # @param options [Hash{Symbol => Object}] `format:`, `anchor:` and query keys
    # @return [String] `"/articles"`
    # @api public
    def articles_path(options = {}) = Cybertrain::Gen.with_options("/articles", options)

    # @param options [Hash{Symbol => Object}] as for articles_path
    # @return [String] {Cybertrain.url_root} + `"/articles"`
    # @api public
    def articles_url(options = {}) = Cybertrain.url_root + articles_path(options)

    # @param options [Hash{Symbol => Object}] `format:`, `anchor:` and query keys
    # @return [String] `"/articles/new"`
    # @api public
    def new_article_path(options = {}) = Cybertrain::Gen.with_options("/articles/new", options)

    # @example
    #   redirect_to article_path(@article), status: :see_other
    #   article_path(@article, format: :json) # => "/articles/3.json"
    # @param article [Cybertrain::Model, Integer, String]
    # @param options [Hash{Symbol => Object}] `format:`, `anchor:` and query keys
    # @return [String] `"/articles/1"`
    # @api public
    def article_path(article, options = {}); end

    # @param article [Cybertrain::Model, Integer, String]
    # @param options [Hash{Symbol => Object}] `format:`, `anchor:` and query keys
    # @return [String] `"/articles/1/edit"`
    # @api public
    def edit_article_path(article, options = {}); end

    # The nested collection: one argument per level.
    # @param article [Cybertrain::Model, Integer, String]
    # @param options [Hash{Symbol => Object}] `format:`, `anchor:` and query keys
    # @return [String] `"/articles/1/comments"`
    # @api public
    def article_comments_path(article, options = {}); end

    # The nested member.
    # @param article [Cybertrain::Model, Integer, String]
    # @param comment [Cybertrain::Model, Integer, String]
    # @param options [Hash{Symbol => Object}] `format:`, `anchor:` and query keys
    # @return [String] `"/articles/1/comments/2"`
    # @api public
    def article_comment_path(article, comment, options = {}); end
  end
end

module Gen
  # What `spin run gen` writes into `gen/assets.rb` (cybertrain/generator/assets_emitter.rb):
  # the asset manifest of app/assets/*/, app/javascript and vendor/javascript
  # and the import map of config/importmap.rb, compiled into the binary. Its
  # last line hands them to {Cybertrain::Assets.install}. An application
  # with no assets gets an empty table. The values below are for an app with
  # app/assets/images/logo.svg and `pin "application"`.
  # @api public
  module Assets
    # @param logical [String] the path below an asset root (`"logo.svg"`,
    #   `"controllers/hello_controller.js"`)
    # @return [String] `"/assets/logo-1a2b3c4d.svg"`; `""` for a name that
    #   is not an asset
    # @api public
    def self.digest_path(logical); end

    # @return [String] `{"imports":{"application":"/assets/application-1a2b3c4d.js"}}`
    #   (compact, pins in order, `</` written `\u003c/` so it can sit
    #   inside a `<script>` element)
    # @api public
    def self.importmap_json; end

    # @return [Array<String>] `["/assets/application-1a2b3c4d.js"]`: the
    #   pins without `preload: false`, in order
    # @api public
    def self.preload_paths; end

    # @return [Proc] `->(name) { digest_path(name) }`, the resolver given to
    #   {Cybertrain::Assets.install}
    # @api public
    def self.resolver = ->(name) { digest_path(name) }
  end

  # What `spin run gen` writes into `gen/locales.rb`
  # (cybertrain/generator/locales_emitter.rb): every
  # `config/locales/**/*.yml`, read in path order (a later file's key wins),
  # compiled into the binary as two tables, texts and lists (day and month
  # names). The file begins with `require "cybertrain/i18n"` and its last
  # line hands {resolver} and {list_resolver} to
  # `I18n.install_dictionary`. An application with no dictionary gets
  # empty tables. The values below are for a `config/locales/ja.yml` with
  # `ja: { posts: { index: { title: 投稿 } } }`.
  # @api public
  module Locales
    # @param key [String] the full key, locale first (`"ja.posts.index.title"`)
    # @return [String, nil] `"投稿"`; nil for a key that is absent, a list
    #   or a mapping
    # @api public
    def self.lookup(key); end

    # @param key [String] the full key (`"en.date.abbr_day_names"`)
    # @return [Array<String>] `["Sun", "Mon", ...]`; empty for a key that
    #   is absent or a text
    # @api public
    def self.lookup_list(key); end

    # @return [Proc] `->(key) { Gen::Locales.lookup(key) }`
    # @api public
    def self.resolver = ->(key) { Gen::Locales.lookup(key) }

    # @return [Proc] `->(key) { Gen::Locales.lookup_list(key) }`
    # @api public
    def self.list_resolver = ->(key) { Gen::Locales.lookup_list(key) }
  end

  # What `spin run gen` writes into `gen/test/data.rb`
  # (cybertrain/generator/test_data_emitter.rb) when the application has a
  # `test/` directory: the tables `cybertrain test` empties before each
  # test and the rows of `test/fixtures/*.yml` it then inserts
  # (`Cybertrain::Test::Database`). The values below are for a
  # `test/fixtures/articles.yml` with the labels `one` and `two` (`id: 42`).
  # @api public
  module TestData
    # @return [Array<String>] every table of db/schema.rb
    # @api public
    TABLES = %w[articles comments].freeze
    # @return [Array<String>] one INSERT per fixture row, a `?` for each
    #   created_at / updated_at the row leaves to the Clock
    # @api public
    FIXTURE_SQL = ["INSERT INTO \"articles\" (\"id\", \"title\", \"created_at\", \"updated_at\") VALUES (980190962, 'First', ?, ?)",
                   "INSERT INTO \"articles\" (\"id\", \"title\", \"created_at\", \"updated_at\") VALUES (42, 'Second', ?, ?)"].freeze
    # @return [Array<Integer>] how many `?` each statement binds
    # @api public
    FIXTURE_TIMESTAMPS = [2, 2].freeze
    # @return [Array<String>] the labels of test/fixtures/articles.yml
    # @api public
    LABELS_articles = %w[one two].freeze
    # @return [Array<Integer>] their ids: Rails' `Zlib.crc32(label) % (2**30 - 1)`, or `id:`
    # @api public
    IDS_articles = [980_190_962, 42].freeze
  end

  # The fixture accessors of `gen/test/data.rb`, one per fixture file. The
  # same names are instance methods of `ActiveSupport::TestCase` and
  # top-level methods, each forwarding here.
  # @api public
  module TestFixtures
    # @example
    #   article = articles(:one)
    # @param label [Symbol, String] a label of test/fixtures/articles.yml
    # @return [Article] `Article.find(<the label's id>)`
    # @raise [Cybertrain::Test::FixtureNotFound] "No fixture named 'three'
    #   found for fixture set 'articles'"
    # @api public
    def self.articles(label); end
  end
end

# What `spin run gen` writes into `gen/components.rb` for
# app/components/comment_component.rb (cybertrain/generator/components_emitter.rb;
# examples/blog's): the per-class tables {Cybertrain::Component} documents,
# and, because its only required keyword is named after it
# (`def initialize(comment:)`), ViewComponent's `with_collection`. The
# build arm of `Gen::Components.build` answers `render component:
# "comment", collection: @comments` with the same collection.
# @api public
class CommentComponent < Cybertrain::Component
  # One CommentComponent per item, each built with the item as `comment:`
  # (and `comment_counter:` 0, 1, ... when `initialize` declares it).
  # @example
  #   Cybertrain::Views.render_component(CommentComponent.with_collection(@comments))
  # @param items [Array]
  # @return [Cybertrain::ComponentCollection]
  # @api public
  def self.with_collection(items) = Cybertrain::ComponentCollection.new("comment", "comment", items, false)
end
