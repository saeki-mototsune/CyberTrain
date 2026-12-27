require "json"
require "cybertrain/cast"
require "cybertrain/db/base"
require "cybertrain/trace_sink"
require "cybertrain/errors"
require "cybertrain/crypto"
require "cybertrain/http/extra_faults"
require "cybertrain/logger"
require "cybertrain/validator"
require "cybertrain/relation"
# A model concern (app/models/concerns) extends ActiveSupport::Concern.
require "cybertrain/active_support"
require "cybertrain/generator/inflector"
require "cybertrain/generator/inflector"

module Cybertrain
  # Raised by `find` and {Model#reload} when no row has the id. A
  # controller answers it with a 404 (public/404.html) unless a `rescue_from`
  # takes it.
  # @api public
  class RecordNotFound < StandardError
  end

  # Raised when a record loaded through `select(...)` is asked for a
  # column the select left out: its reader, {Model#read_attribute}, or a
  # belongs_to reader that needs the foreign key. The message is Rails'
  # (`missing attribute 'title' for Post`).
  # @api public
  class MissingAttributeError < StandardError
  end

  # Raised when `new`, `create`, `update` or `assign_attributes` is given a
  # name the model has no writer for, as Rails' UnknownAttributeError:
  # "unknown attribute 'titel' for Post."
  # @api public
  class UnknownAttributeError < StandardError
  end

  # Raised by {Model#destroy!} when the record was not deleted.
  # @api public
  class RecordNotDestroyed < StandardError
  end

  # Raised by {Model#save!} when validation fails; the message is
  # `"Validation failed: "` plus the record's full messages.
  # @api public
  class RecordInvalid < StandardError
  end

  # The {RecordInvalid} {Model#save!} raises when the record was given a
  # value its column cannot read: a date that is not one, text that is not
  # a JSON object (docs/design.md D188). Such a value comes from a request
  # nearly every time, so one nothing rescues in an action answers 400, not
  # 500; `rescue` and `rescue_from` for RecordInvalid take it too.
  # @api public
  class MalformedInput < RecordInvalid
  end

  ClientError.extra_faults = ClientError.extra_faults + ["Cybertrain::MalformedInput"]

  # Base class of every model.
  #
  # You never subclass it by hand: `spin run gen` writes one subclass per table
  # in `db/schema.rb` into `gen/models/<singular>.rb` (attribute accessors,
  # casts, finders and the associations read off foreign keys; see {Article}
  # for the full generated surface), and `app/models/<singular>.rb` reopens it,
  # with no superclass, for validations, callbacks and your own methods:
  #
  #     # app/models/article.rb
  #     class Article
  #       validates :title, presence: true
  #       validates :body, presence: true, length: { minimum: 10 }
  #
  #       before_save { |article| article.title = article.title.strip }
  #
  #       def summary = body[0, 80]
  #     end
  #
  # Re-run `spin run gen` after changing the schema (`cybertrain db migrate`
  # and the development server do it for you).
  #
  # Associations come from the schema's foreign keys and from
  # {.has_many} / {.has_one} / {.belongs_to} lines in the app/models file.
  #
  # Not available (compared with ActiveRecord): `inverse_of`, around
  # callbacks,
  # a one-column `pluck` (relations have `pluck_str` /
  # `pluck_int` / `pluck_float`; `pluck` takes two or more columns), a
  # polymorphic `sum` / `minimum` / `maximum` (they come typed: `sum_int`,
  # `minimum_time`, ...), deterministic encryption, a transaction around
  # every `save` (only one that needs it opens one: a counter cache, nested
  # or pending associated records, a commit callback).
  #
  # Implementation: validations and callbacks are runtime data keyed by model
  # name, since Spinel cannot define methods at runtime.
  # @api public
  class Model
    VALIDATORS = {}   # model name => Array<Validator>
    # model name => where the validators of each of the model's own
    # `validates` calls start in its VALIDATORS list (a concern's calls,
    # spliced by gen/concerns.rb, are not counted, and move these along).
    VALIDATES_STARTS = {}
    # While gen/concerns.rb splices a model concern's `included` body:
    # model name => the index its next validator goes to.
    MODEL_CONCERN_AT = {}
    CALLBACKS = {}    # "Post:before_save" => Array<Proc>; each block takes the record
    # "" => the blocks of every model's `validates_each` calls, in order
    # (a :each Validator holds its block's index); each takes the record,
    # the attribute and its value.
    EACH_BLOCKS = {}
    # model name => the keys of its `validates` lines that name an app's
    # validator (`email:` for EmailValidator), written by gen.
    CUSTOM_VALIDATION_KEYS = {}
    # What generated from_row passes to new: never written to (initialize
    # skips assign_attributes for an empty Hash), so one serves every row.
    NO_ATTRIBUTES = {}

    # Declares validations for one or more attributes, run by {#valid?}
    # (and so by {#save}) in declaration order, with Rails' default English
    # messages (`message:` replaces them).
    #
    # - `presence: true`: `"can't be blank"` when the value is `nil` or a
    #   String that is empty after `strip`. `false` and `0` are present.
    # - `length: { minimum:, maximum:, is:, in: }` (`in:` / `within:` an
    #   Integer Range): `"is too short (minimum is n characters)"`, `"is too
    #   long (maximum is m characters)"`, `"is the wrong length (should be n
    #   characters)"`. A `nil` value is left to `presence`.
    # - `inclusion: { in: }` / `exclusion: { in: }`: an Array of Strings or
    #   Integers, or a Range of Integers (other ends raise ArgumentError);
    #   `"is not included in the list"` / `"is reserved"`.
    # - `format: { with: /re/, without: /re/ }`: the value as a String must
    #   match `with:` and must not match `without:`, else `"is invalid"`
    #   (nil fails `with:` unless `allow_nil:`, and passes a `without:`
    #   rule alone).
    # - `numericality: true | { only_integer:, greater_than:,
    #   greater_than_or_equal_to:, equal_to:, less_than:,
    #   less_than_or_equal_to:, other_than: }`: a String is parsed as a
    #   number first (`"12"` passes, `"abc"` is `"is not a number"`, as is
    #   nil); `only_integer` takes an Integer or an integer String
    #   (`"must be an integer"`; a Float fails it, as in Rails); each failing
    #   comparison adds `"must be greater than 0"` and so on, the limit as
    #   written.
    # - `uniqueness: true | { scope: :column, case_sensitive: false }`:
    #   `"has already been taken"` when another row holds the value
    #   (`LOWER()` on both sides when not case-sensitive; nil is `IS NULL`),
    #   through the generated `unique_value_taken?`.
    # - On every rule: `allow_nil:` skips nil, `allow_blank:` nil and blank
    #   Strings; `on: :create | :update` runs it for a new or a persisted
    #   record only; `if:` / `unless:` name a method of the model (a Symbol:
    #   the generator writes the `validation_condition?` table that calls it,
    #   and refuses a lambda and the `:if =>` / `"if":` spellings; a name the
    #   table lacks raises ArgumentError); `message:` replaces the default (also inside
    #   a rule's Hash, for that rule).
    #
    # An unknown option or a value of the wrong kind raises ArgumentError
    # when the model loads, and the line declares nothing. For cross-field
    # rules, name a method with {.validate}.
    #
    # @example
    #   validates :title, presence: true, length: { minimum: 3, maximum: 40 }, uniqueness: true
    #   validates :state, inclusion: { in: ["draft", "published"] }, allow_nil: true
    #   validates :slug, format: { with: /\A[a-z0-9-]+\z/ }, exclusion: { in: ["new", "edit"] }
    #   validates :views, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
    #   validates :email, uniqueness: { scope: :account_id, case_sensitive: false }, on: :create
    #   validates :summary, presence: true, if: :published?
    # @param args [Array<Symbol, Hash>] the attributes (their SQL column
    #   names), then the options
    # @return [nil]
    # @raise [ArgumentError] for an unknown option or a malformed value
    # @api public
    def self.validates(*args)
      custom = CUSTOM_VALIDATION_KEYS[self.name]
      built = Validator.build_all(args, custom.nil? ? Array.new(0) { :base } : custom)
      list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
      starts = (VALIDATES_STARTS[self.name] ||= Array.new(0) { 0 })
      if MODEL_CONCERN_AT.key?(self.name)
        at = MODEL_CONCERN_AT[self.name]
        at = list.size if at > list.size
        built.each_with_index { |v, k| list.insert(at + k, v) }
        # The model's own calls from this one on start further along.
        starts.each_with_index { |s, k| starts[k] = s + built.size if s >= at }
        MODEL_CONCERN_AT[self.name] = at + built.size
      else
        starts << list.size
        built.each { |v| list << v }
      end
      nil
    end

    # Written by gen/concerns.rb (`spin run gen`) around the `included`
    # body of a model concern it splices into this class:
    # until {.model_concern_insert_done}, the rules its `validates` calls
    # declare go before the model's own call number `validators_index`
    # (the count of the model's `validates` calls above the `include`
    # line), not to the end, so they run where the `include` was written.
    # Not for application code.
    # @param validators_index [Integer]
    # @return [nil]
    # @api public
    def self.model_concern_insert_at(validators_index)
      list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
      starts = (VALIDATES_STARTS[self.name] ||= Array.new(0) { 0 })
      MODEL_CONCERN_AT[self.name] = validators_index < starts.size ? starts[validators_index] : list.size
      nil
    end

    # Ends a {.model_concern_insert_at} splice: `validates` appends again.
    # @return [nil]
    # @api public
    def self.model_concern_insert_done
      MODEL_CONCERN_AT.delete(self.name)
      nil
    end

    # Declares methods that validate the record by adding to {#errors}
    # themselves, run by {#valid?} after the {.validates} rules:
    # `validate :check_dates, :check_totals, on: :update, if: :published?,
    # unless: :imported?`. The generator reads the line as text (like
    # {.scope}) and writes `run_custom_validations` calling each method by
    # name; at run time this method does nothing. One line, Symbol method
    # names defined in the model file, and `on:` / `if:` / `unless:` with
    # literal values; a block or a lambda stops the generator.
    # @example
    #   validate :ends_after_start
    #
    #   def ends_after_start
    #     errors.add(:ends_on, "must be after the start") if ends_on < starts_on
    #   end
    # @param args [Array<Symbol, Hash>] the method names, then `on:`, `if:`,
    #   `unless:`
    # @return [nil]
    # @api public
    def self.validate(*args) = nil

    # Rails' `validates_with GoodnessValidator, fields: [:name]`: gen reads
    # the line and writes the call into run_custom_validations (see
    # {RecordValidator}); at run time this method does nothing. The
    # options are literals; on:, if: and unless: work as on {.validate}.
    # @param args [Array<Class, Hash>]
    # @return [nil]
    # @api public
    def self.validates_with(*args) = nil

    # Rails' `validates_associated :comments`: each associated record
    # (every one of a has_many) must be valid, else the association gets
    # "is invalid". gen writes the check into run_custom_validations; at
    # run time this method does nothing.
    # @param args [Array<Symbol, Hash>]
    # @return [nil]
    # @api public
    def self.validates_associated(*args) = nil

    # Rails' `validates_each`: the block is called with the record, the
    # attribute and its value for each attribute, in the order the rules
    # were declared, and adds to `record.errors` itself. Takes allow_nil:,
    # allow_blank:, on:, if: and unless:. Under Spinel the block's record is
    # typed Cybertrain::Model: read attributes through `value` or
    # `record.read_attribute`, not the model's own readers.
    # @example
    #   validates_each :name, :surname do |record, attr, value|
    #     record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
    #   end
    # @param args [Array<Symbol, Hash>]
    # @return [nil]
    # @raise [ArgumentError] without a block or for an unknown option
    # @api public
    def self.validates_each(*args, &block)
      raise ArgumentError, "validates_each takes a block" if block.nil?

      # One list for every model: a block's index is its place in it, so an
      # STI subclass's blocks (D164) are found from any record.
      blocks = (EACH_BLOCKS[""] ||= [])
      built = Validator.build_each(args, blocks.size)
      blocks << block
      list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
      if MODEL_CONCERN_AT.key?(self.name)
        at = MODEL_CONCERN_AT[self.name]
        at = list.size if at > list.size
        built.each_with_index { |v, k| list.insert(at + k, v) }
        starts = (VALIDATES_STARTS[self.name] ||= Array.new(0) { 0 })
        starts.each_with_index { |s, k| starts[k] = s + built.size if s >= at }
        MODEL_CONCERN_AT[self.name] = at + built.size
      else
        built.each { |v| list << v }
      end
      nil
    end

    # Written by gen at the top of a model whose `validates` lines name an
    # app's validator (`validates :email, email: true`): those keys are
    # then no unknown option for {.validates}. Not for application code.
    # @param keys [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.custom_validation_keys(*keys)
      list = (CUSTOM_VALIDATION_KEYS[self.name] ||= Array.new(0) { :base })
      keys.each { |k| list << k unless list.include?(k) }
      nil
    end

    # Encrypts columns at rest: `encrypts :api_key, :notes`. The generator
    # reads the line as text: the generated load_row decrypts each column
    # ({Crypto.decrypt}) and to_row encrypts it with a fresh nonce, so the
    # record holds the text and the table the payload
    # (`"1:..."`, AES-256-GCM). Each must be a string or text column, named
    # with Symbols, no options (there is no deterministic encryption). The
    # application then needs `CYBERTRAIN_ENCRYPTION_KEY` (boot fails
    # without it); the encryption is cybertrain/encryptor.rb's (openssl),
    # which every program loads. `where`, `where_like`, `where_between`,
    # `update_all` and the bulk writes refuse an encrypted column
    # (ArgumentError); `pluck` answers the stored payload. At run time this
    # method does nothing; it exists so the model file loads.
    # @example
    #   class Account
    #     encrypts :api_key
    #   end
    # @param attrs [Array<Symbol>] the column names
    # @return [nil]
    # @api public
    def self.encrypts(*attrs) = nil

    # Declares a named query: `scope :recent, -> { order(created_at: :desc) }`
    # or, with parameters, `scope :min_views, ->(n) { where("views >= ?", n) }`.
    # The generator reads the line as text (nothing is evaluated): it copies
    # the lambda's parameters and body into a method of the model's Relation
    # (`def min_views(n) = where("views >= ?", n)`, so the body runs on the
    # relation) and a class method (`def self.min_views(n) = all.min_views(n)`),
    # so `Post.recent.min_views(2).first` chains like any other query. At run
    # time this method does nothing; it exists so the model file loads.
    #
    # A scope is one line, a `->` lambda with plain or defaulted positional
    # parameters; any other `scope` line (a multi-line lambda, `lambda do`, a
    # `proc`, keyword or splat parameters) stops the generator, as does a
    # scope named like a column, a query method (`where`, `count`, `first`,
    # ...) or another scope of the model.
    # @example
    #   scope :published, -> { where(published: true) }
    #   scope :since, ->(time) { where("created_at > ?", time) }
    # @param name [Symbol] the scope's name
    # @param body [Proc] the lambda (never called)
    # @return [nil]
    # @api public
    def self.scope(name, body) = nil

    # The attributes API (D154): gen reads these lines; at run time they
    # declare nothing.
    def self.normalizes(*names, with:, apply_to_nil: false) = nil
    def self.attribute(name, type, default: nil) = nil
    def self.store_accessor(store, *keys) = nil

    # Declares that each record has many children: `has_many :comments`
    # reads the comments whose `<singular of this table>_id` is this
    # record's id. Like {.scope}, the generator reads the line as text and
    # writes the reader into gen/models (`def comments =
    # CommentRelation.new("comments").where(post_id: @id)`); at run time this
    # method does nothing. The reader returns the children's Relation, so it
    # chains: `post.comments.where(approved: true).count`; add `.to_a` for
    # an Array. A schema foreign key gives the same reader without a
    # declaration; a declaration names it, or adds `dependent:`.
    #
    # The macro is alone on its line, at class level, with literal options
    # only (a `;` or a parenthesised call stops the generator; a comment
    # may follow): `class_name:` (a String or Symbol;
    # inferred from the name, `comments` -> Comment), `foreign_key:` (the
    # children's column; inferred `post_id`) and `dependent:` -- `:destroy`
    # (each child is loaded and destroyed, so its callbacks and its own
    # `dependent:` run), `:delete_all` (one DELETE) or `:nullify` (one
    # UPDATE setting the key to NULL; the column must be nullable), applied
    # by {#destroy} before its DELETE in the same transaction. Without
    # `dependent:` the database's foreign key decides (`on_delete:` in the
    # schema). A model, column or option that does not exist stops the
    # generator with the file and line.
    #
    # `through:` names another association of this model (a has_many,
    # has_one or belongs_to) and reads the records an association of that
    # model leads to: `has_many :tags, through: :taggings` reads each
    # Tagging's `tag` (or `tags`; `source:` names it otherwise) as one
    # Relation over Tag, with a subquery, so each tag comes once and it
    # chains like any other. It takes no `dependent:`, `class_name:` or
    # `foreign_key:`, goes one level deep (neither association may be a
    # through), and writes (`tag_ids=`, `<<`) through a has_many of join
    # records only (docs/design.md D152). No scope lambda, `inverse_of` or
    # `counter_cache:` (that goes on the {.belongs_to}).
    # @example
    #   has_many :comments, dependent: :destroy
    #   has_many :drafts, class_name: "Post", foreign_key: :author_id
    #   has_many :tags, through: :taggings
    #   has_many :labels, through: :taggings, source: :tag
    #   has_many :comments, as: :commentable
    # @param name [Symbol] the reader's name
    # @param dependent [Symbol, nil] `:destroy`, `:delete_all` or `:nullify`
    # @param class_name [String, Symbol, nil] the children's model
    # @param foreign_key [Symbol, String, nil] the children's key column
    def self.has_many(name, dependent: nil, class_name: nil, foreign_key: nil, through: nil, source: nil, as: nil) = nil

    # Declares that each record has at most one child: `has_one :profile`
    # reads `Profile.find_by(user_id: id)` (nil when there is none). Read as
    # text by the generator, like {.has_many}: alone on its line, literal
    # options only, the same options; a
    # has_one on a foreign key replaces the has_many the key would give.
    # @example
    #   has_one :profile, dependent: :destroy
    # @param name [Symbol] the reader's name
    # @param dependent [Symbol, nil] `:destroy`, `:delete_all` or `:nullify`
    # @param class_name [String, Symbol, nil] the child's model (inferred
    #   `Profile`)
    # @param foreign_key [Symbol, String, nil] the child's key column
    #   (inferred `<singular of this table>_id`)
    # @param as [Symbol, nil] the child's polymorphic {.belongs_to}, as
    #   {.has_many}'s
    # @param through [Symbol, nil] reads the one record an association of
    #   this model leads to (D152), as {.has_many}'s through:
    # @param source [Symbol, nil] that association's name, with through:
    # @return [nil]
    # @api public
    def self.has_one(name, dependent: nil, class_name: nil, foreign_key: nil, through: nil, source: nil, as: nil) = nil

    # Declares the parent a record points to: `belongs_to :author` reads
    # `Author.find_by(id: author_id)` and keeps it until `author_id`
    # changes or {#reload}. Read as text by the generator, like {.has_many}:
    # alone on its line, literal options only.
    #
    # `record.author = author` (also `new(author: author)`) stores the
    # author's id in `author_id` and keeps the record; nil clears the key,
    # and another model's record raises ArgumentError. Save the author
    # first: an unsaved one has the id 0 (docs/design.md D230).
    #
    # Unless `optional: true`, the record is invalid while the key is nil
    # or 0 ("can't be blank" on `author_id`; {.validates_foreign_key}).
    # `counter_cache: true` keeps the parent's `<children>_count` column
    # (`posts.comments_count`, or `<has_many name>_count` when the parent
    # declares one over this key) in step: +1 after create, -1 after
    # destroy (from the key the row holds, read inside destroy's
    # transaction), and a move to another parent counted on both sides; the
    # update and both counts run in one transaction. The column must exist;
    # the parent's own {#save} leaves it alone (its copy may be stale).
    #
    # `polymorphic: true` points to a record of one of several models: the
    # table has `<name>_type`, which holds the parent's class name as Rails
    # stores it ("Post"), and `<name>_id` (`t.references :commentable,
    # polymorphic: true`). The parents are the models that declare
    # `has_many` or `has_one ..., as: :<name>` for this one; the reader
    # answers one of them (narrow it with `case record when Post`), or nil,
    # and raises ArgumentError for a type that is none of them. The writer
    # `record.<name> = parent` (also `new(<name>: parent)`) sets both
    # columns. Without `optional: true`, both columns are validated. No
    # `class_name:`, `foreign_key:` or `counter_cache:` with it
    # (docs/design.md D94).
    # @example
    #   belongs_to :post, counter_cache: true
    #   belongs_to :author, class_name: "User", optional: true
    #   belongs_to :commentable, polymorphic: true
    # @param name [Symbol] the reader's and the writer's name
    # @param class_name [String, Symbol, nil] the parent's model (inferred
    #   from the name)
    # @param foreign_key [Symbol, String, nil] this table's key column
    #   (inferred `<name>_id`)
    # @param optional [Boolean] skip the foreign key validation
    # @param counter_cache [Boolean] count the children on the parent
    # @param polymorphic [Boolean] the parent's model is in `<name>_type`
    # @param touch [Boolean, Symbol] {#touch} the parent after this record
    #   is saved, destroyed or touched (a Symbol: that column of the parent
    #   as well); not with `polymorphic: true` (docs/design.md D146)
    # @return [nil]
    # @api public
    def self.belongs_to(name, class_name: nil, foreign_key: nil, optional: false, counter_cache: false,
                        polymorphic: false, touch: false) = nil

    # A record that is one of several models (docs/design.md D164), as
    # Rails' delegated_type: a polymorphic {.belongs_to} named `name`
    # whose reader answers the `types:` models, plus `<name>_name`
    # (`"message"`), and per type a predicate, a reader and an id
    # (`message?`, `message`, `message_id`) and a class scope
    # (`Entry.messages`). Read by `spin run gen`, like {.belongs_to}.
    # @example
    #   delegated_type :entryable, types: %w[Message Comment], dependent: :destroy
    # @param name [Symbol] the role: the columns are `<name>_type` and
    #   `<name>_id`
    # @param types [Array<String>] the models (a %w[] literal)
    # @param dependent [Symbol, nil] `:destroy` destroys the record it
    #   points to with this one
    # @param optional [Boolean] a record may point to none
    # @return [nil]
    # @api public
    def self.delegated_type(name, types:, dependent: nil, optional: false) = nil

    # `has_one_attached :avatar`: one file attached to each record, kept in
    # Rails' Active Storage tables (docs/design.md D166, require
    # "cybertrain/storage", which gen adds). `spin run gen` reads the line
    # and writes `avatar` (a Cybertrain::Storage::Attachment), `avatar=`
    # (attached at the save) and the purge on destroy.
    # @example
    #   has_one_attached :avatar
    #   user.avatar.attach(params.upload(:avatar))
    # @param name [Symbol]
    # @param dependent [Symbol, false] `:purge_later` (Rails' default) or
    #   `:purge` purge the file with the record; `false` keeps it
    # @return [nil]
    # @api public
    def self.has_one_attached(name, dependent: :purge_later) = nil

    # `has_many_attached :photos`: any number of files per record, as
    # {.has_one_attached}; `photos` is a Cybertrain::Storage::Attachments.
    # @param name [Symbol]
    # @param dependent [Symbol, false]
    # @return [nil]
    # @api public
    def self.has_many_attached(name, dependent: :purge_later) = nil

    # `has_rich_text :content` (docs/design.md D168): an HTML body kept in
    # Rails' action_text_rich_texts table (`cybertrain generate
    # action_text`), read as `post.content` (a Cybertrain::RichText) and
    # written with `post.content = html` or through new / update
    # attributes, saved with the record. The model file requires
    # "cybertrain/rich_text" (gen adds it).
    # @example
    #   has_rich_text :content
    #   post.update(content: params.require(:post)[:content])
    # @param name [Symbol]
    # @return [nil]
    # @api public
    def self.has_rich_text(name) = nil

    # The validation a declared {.belongs_to} adds to its generated class:
    # "can't be blank" on the foreign key while it is nil, blank or 0 (the
    # id of no saved record; "0" in a string column), so `save` returns
    # false instead of the database refusing the row.
    # @param attr [Symbol] the foreign key column
    # @return [nil]
    # @api public
    def self.validates_foreign_key(attr)
      list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
      list << Validator.new(attr, :foreign_key)
      nil
    end

    # Callback blocks receive the record as their argument
    # (`before_save { |post| post.title = post.title.strip }`): Spinel cannot
    # instance_exec a stored block (spikes/NOTES.md rule 2).
    #
    # Callbacks take a block only (no `before_save :method_name`, no `if:`),
    # run in the order they were declared, and their return value is ignored:
    # raising is the only way to stop the operation. {#destroy} runs in a
    # transaction, so a raise there rolls its DELETE back; {#save} does not
    # (except a counter_cache child's update). {Relation#delete_all} runs
    # none.

    # Runs at the start of every {#valid?} (so of every {#save}), after the
    # errors are cleared and before the declared validations. Errors added
    # here make the record invalid.
    # @example
    #   before_validation do |post|
    #     taken = Post.where(slug: post.slug).where_sql("id != ?", [post.id]).exists?
    #     post.errors.add(:slug, "is taken") if taken
    #   end
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_validation(&block) = add_model_callback("before_validation", block)
    # Runs in {#save} after validation passes, before the INSERT or UPDATE.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_save(&block) = add_model_callback("before_save", block)
    # Runs in {#save} after the row is written and after `after_create` /
    # `after_update`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_save(&block) = add_model_callback("after_save", block)
    # Runs in {#save} of a new record, after `before_save`, before the INSERT.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_create(&block) = add_model_callback("before_create", block)
    # Runs in {#save} of a new record, after the INSERT (the record has its id).
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_create(&block) = add_model_callback("after_create", block)
    # Runs in {#save} of a persisted record, after `before_save`, before the
    # UPDATE.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_update(&block) = add_model_callback("before_update", block)
    # Runs in {#save} of a persisted record, after the UPDATE.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_update(&block) = add_model_callback("after_update", block)
    # Runs in {#destroy} before the `dependent:` children go and before the
    # DELETE, inside destroy's transaction.
    # @example
    #   before_destroy { |article| AuditLog.create(note: "deleted #{article.id}") }
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_destroy(&block) = add_model_callback("before_destroy", block)
    # Runs in {#destroy} after the DELETE.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_destroy(&block) = add_model_callback("after_destroy", block)
    # Runs after {#touch} (and {#increment!} with `touch:`) has written the
    # row; `belongs_to ..., touch: true` touches the parent from here too.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_touch(&block) = add_model_callback("after_touch", block)

    # Runs after the COMMIT of the transaction that wrote this record, as
    # Rails' `after_commit` (docs/design.md D139): `on:` is `:create`,
    # `:update`, `:destroy` or an Array of them, all three when left out.
    # Inside {.transaction} the callbacks of every record it wrote run after
    # its outermost COMMIT, in the order the records were first written; a
    # record created and then updated in it counts as created, one
    # destroyed as destroyed, and a row saved through two instances runs
    # them once, on the last one saved. A model that declares after_commit
    # or {.after_rollback} saves in a transaction of its own when none is
    # open, as Rails does for every model. An exception raised here
    # propagates from the save, or the transaction block, after the COMMIT.
    # @example
    #   after_commit(on: :create) { |message| BroadcastJob.perform_later(message.id) }
    # @param on [Symbol, Array<Symbol>, nil]
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_commit(on: nil, &block)
      add_transaction_callback("after_commit", Model.commit_actions(on), block)
    end
    # `after_commit(on: :create)`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_create_commit(&block) = add_transaction_callback("after_commit", ["create"], block)
    # `after_commit(on: :update)`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_update_commit(&block) = add_transaction_callback("after_commit", ["update"], block)
    # `after_commit(on: :destroy)`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_destroy_commit(&block) = add_transaction_callback("after_commit", ["destroy"], block)
    # `after_commit(on: [:create, :update])`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_save_commit(&block) = add_transaction_callback("after_commit", %w[create update], block)
    # Runs after the ROLLBACK of the transaction that wrote this record, as
    # Rails' `after_rollback`; `on:` as in {.after_commit}. Afterwards the
    # record is as before the transaction: a create is a new record again
    # (no id, its changes pending), an update has its changes pending
    # again, a destroy is persisted again.
    # @param on [Symbol, Array<Symbol>, nil]
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_rollback(on: nil, &block)
      add_transaction_callback("after_rollback", Model.commit_actions(on), block)
    end

    # The optimistic locking column (Rails' default name). A table with an
    # integer `lock_version` column locks optimistically; the generated
    # class answers its own column (D147).
    # @return [String]
    # @api public
    def self.locking_column = "lock_version"

    # Rails' `config.active_record.partial_updates` (true by default): `save`
    # of a persisted record UPDATEs only the columns that changed, and none
    # (no UPDATE, `updated_at` and the locking column unmoved) when nothing
    # did. Set it false in `config/app.rb` to UPDATE every column on each
    # save, as CyberTrain did before 0.6 (D161).
    # @return [Boolean]
    # @api public
    def self.partial_updates = Dirty.partial_updates

    # @param on [Boolean]
    # @return [Boolean]
    # @api public
    def self.partial_updates=(on)
      Dirty.partial_updates = on
    end

    # Rails' `self.locking_column = :lock_person`: `spin run gen` reads the
    # line from the model file, so it does nothing at run time.
    # @param name [Symbol, String]
    # @return [nil]
    # @api public
    def self.locking_column=(name)
      nil
    end

    # Whether the model locks optimistically (D147).
    # @return [Boolean]
    # @api public
    def self.locking_enabled? = false

    # Rails' `accepts_nested_attributes_for :comments, allow_destroy: true,
    # reject_if: :all_blank` (`update_only: true` for a has_one): `spin run
    # gen` reads the line and writes `comments_attributes` handling into the
    # model (D151), so it does nothing at run time. A has_many or has_one
    # only; `reject_if:` takes only `:all_blank`.
    # @param names [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.accepts_nested_attributes_for(*names, allow_destroy: false, reject_if: :none, update_only: false)
      nil
    end

    # The ids `tag_ids=` takes (D152): Integers or Strings, blank ones (the
    # hidden "" collection_check_boxes sends) and repeats dropped.
    # @api private
    def self.collection_ids(value)
      out = Array.new(0) { 0 }
      case value
      when Array
        value.each do |v|
          id = case v
               when Integer then v
               when String then v.strip.empty? ? 0 : v.strip.to_i
               else 0
               end
          out << id if id != 0 && !out.include?(id)
        end
      end
      out
    end

    # The entries of a `<name>_attributes` value: a Hash of index => Hash
    # (a form's `post[comments_attributes][0][body]`, in index order), an
    # Array of Hashes, or one Hash of attributes; keys as Strings.
    # @api private
    def self.nested_entries(value)
      out = Array.new(0) { Cast.empty_hash }
      case value
      when Params then return Model.nested_entries(PermittedParams.assignable(value))
      when Array
        value.each do |v|
          case v
          when Hash then out << Model.nested_string_keys(v)
          when Params then out << Model.nested_string_keys(PermittedParams.assignable(v))
          end
        end
      when Hash
        indexed = !value.empty?
        value.each do |k, v|
          case v
          when Hash then nil
          else indexed = false
          end
          indexed = false unless Model.nested_index?(k.to_s)
        end
        return [Model.nested_string_keys(value)] unless indexed

        order = Array.new(0) { 0 }
        value.each { |k, _v| order << k.to_s.to_i }
        order.sort!
        order.each do |want|
          value.each do |k, v|
            next unless k.to_s.to_i == want

            case v
            when Hash then out << Model.nested_string_keys(v)
            end
          end
        end
      end
      out
    end

    # Whether k is an index (digits, maybe after a `-`).
    # @api private
    def self.nested_index?(k)
      s = k.start_with?("-") ? k[1, k.size - 1].to_s : k
      return false if s.empty?

      s.each_byte { |b| return false if b < 48 || b > 57 }
      true
    end

    # One Hash of attributes (a has_one's), keys as Strings.
    # @api private
    def self.nested_single(value)
      case value
      when Hash then return Model.nested_string_keys(value)
      when Params then return Model.nested_string_keys(PermittedParams.assignable(value))
      end
      Cast.empty_hash
    end

    # @api private
    def self.nested_string_keys(h)
      out = Cast.empty_hash
      h.each { |k, v| out[k.to_s] = v }
      out
    end

    # The `id` of an entry; 0 for none.
    # @api private
    def self.nested_id(attrs)
      v = attrs["id"]
      case v
      when Integer then v
      when String then v.strip.empty? ? 0 : v.to_i
      else 0
      end
    end

    # Whether an entry's `_destroy` is true ("1", "true", true, 1), as
    # Rails reads it.
    # @api private
    def self.nested_destroy?(attrs)
      v = attrs["_destroy"]
      case v
      when true then true
      when Integer then v == 1
      when String then v == "1" || v == "true" || v == "t"
      else false
      end
    end

    # `reject_if: :all_blank`: every value but `_destroy` blank.
    # @api private
    def self.nested_all_blank?(attrs)
      attrs.each do |k, v|
        next if k == "_destroy"

        case v
        when nil then nil
        when String then return false unless v.strip.empty?
        when Array then return false unless v.empty?
        when Hash then return false unless v.empty?
        when false then nil
        else return false
        end
      end
      true
    end

    # The entry without `id` and `_destroy`, for assign_attributes.
    # @api private
    def self.nested_assignable(attrs)
      out = Cast.empty_hash
      attrs.each { |k, v| out[k] = v unless k == "id" || k == "_destroy" }
      out
    end

    # Rails' message for an id that names no child of the record.
    # @api private
    def self.nested_not_found!(child, id, parent, parent_id)
      msg = "Couldn't find #{child} with ID=#{id} for #{parent} with ID=#{parent_id}"
      raise RecordNotFound, msg
    end

    # Copies a child's errors to the parent as `<name>.<attribute>`.
    # @api private
    def self.nested_errors(parent, name, child)
      parent.malformed_nested__cast! if child.malformed_rejected__cast?
      child.errors.each { |attr, message| parent.errors.add("#{name}.#{attr}".to_sym, message) }
      nil
    end

    # The shortest token {.has_secure_token} makes, as Rails' MINIMUM_TOKEN_LENGTH.
    MINIMUM_TOKEN_LENGTH = 24

    # Passwords, as Rails' has_secure_password (docs/design.md D256): the
    # model gets `password=`, which hashes into the `password_digest`
    # column ({Cybertrain::Password}), `password`, `password_confirmation`,
    # `password_challenge`, `authenticate(plain)` (true or false) and the
    # class method `authenticate_by(email_address:, password:)` (the record
    # or nil, in the same time whether the address exists or not).
    #
    # It also validates: a password must be there, at most 1,024 bytes
    # long, and equal to `password_confirmation` when that is given;
    # `password_challenge`, when given, must be the current password.
    # `validations: false` leaves these out.
    #
    # `password_reset_token` and `find_by_password_reset_token(token)` make
    # and read a token that works for 15 minutes and until the password
    # changes; `reset_token: false` leaves them out.
    #
    # `has_secure_password :recovery_password` works on
    # `recovery_password_digest`, with `authenticate_recovery_password` and
    # neither authenticate_by nor the reset token.
    #
    # The generator reads the line as text and writes the methods into
    # gen/models. At run time this method does nothing; it exists so the
    # model file loads.
    # @param attribute [Symbol]
    # @param validations [Boolean]
    # @param reset_token [Boolean]
    # @return [nil]
    # @api public
    def self.has_secure_password(attribute = :password, validations: true, reset_token: true) = nil

    # Declares an enum attribute, as Rails' `enum` (docs/design.md D136):
    # labels for the values of an integer column (`enum :role,
    # %i[member admin]` stores 0 and 1) or a string one (`enum :state, {
    # draft: "draft", live: "live" }`). The generator reads the line as
    # text and writes the methods into gen/models: the reader answers the
    # label as a String (nil for NULL), the writer takes a label (Symbol or
    # String) or a stored value and raises ArgumentError for anything else
    # (`"'x' is not a valid role"`; with `validate:` the record keeps it
    # and is invalid instead, "is not included in the list"); `admin?`
    # and `admin!` (assigns and {#save!}s); the scopes `Model.admin` and
    # `Model.not_admin`; `Model.roles` (label => stored value);
    # `role_before_type_cast` (the stored value). `where`, `find_by`,
    # `update_all`, `create`, the bulk writes and fixtures take labels;
    # `as_json`, `attributes`, `pluck`, `pluck_str` and `count_by` answer
    # them.
    #
    # Options, as Rails': `prefix:` / `suffix:` (`true` for the attribute's
    # name, or a word: `prefix: :as` makes `as_admin?`), `scopes: false`,
    # `instance_methods: false`, `default: :member` (a new record's label),
    # `validate: true` or `validate: { allow_nil: true }`. One line,
    # literal arguments; the keyword form `enum role: [...]` (removed in
    # Rails 8) is refused. At run time this method does nothing; it
    # exists so the model file loads.
    # @example
    #   enum :role, %i[member administrator bot], default: :member
    #   enum :status, { draft: 0, published: 5 }, prefix: true
    # @param name [Symbol] the integer, string or text column
    # @param values [Array<Symbol, String>, Hash{Symbol => Integer, String}]
    # @return [nil]
    # @api public
    def self.enum(name, values, prefix: false, suffix: false, scopes: true, instance_methods: true, default: nil,
                  validate: false) = nil

    # "Model:attribute" => the length {.has_secure_token} declared.
    SECURE_TOKEN_LENGTHS = { "" => 0 }

    # A unique random token in a string column, as Rails' has_secure_token:
    # a new record gets `length` Base58 characters
    # ({.generate_unique_secure_token}) before it is created, unless the
    # attribute already holds one, and `regenerate_<attribute>` (written by
    # gen from this line) gives the saved record a new one. Index the
    # column `unique: true`, as Rails asks.
    # @example
    #   has_secure_token :auth_token, length: 36
    #   user.regenerate_auth_token
    # @param attribute [Symbol] a string or text column
    # @param length [Integer] at least {MINIMUM_TOKEN_LENGTH}
    # @param on [Symbol] `:create`, the only one taken
    # @return [nil]
    # @raise [ArgumentError] for a length under {MINIMUM_TOKEN_LENGTH} or
    #   another `on:`
    # @api public
    def self.has_secure_token(attribute = :token, length: MINIMUM_TOKEN_LENGTH, on: :create)
      if length < MINIMUM_TOKEN_LENGTH
        message = "has_secure_token: length #{length} is under #{MINIMUM_TOKEN_LENGTH}"
        raise ArgumentError, message
      end
      unless on == :create
        message = "has_secure_token: on: #{on.inspect} is not supported (only :create)"
        raise ArgumentError, message
      end
      name = attribute.to_s
      SECURE_TOKEN_LENGTHS["#{self.name}:#{name}"] = length
      add_model_callback("before_create", proc { |record| record.fill_secure_token(name, length) })
    end

    # Rails' generate_unique_secure_token: `length` random Base58 characters.
    # @param length [Integer]
    # @return [String]
    # @api public
    def self.generate_unique_secure_token(length: MINIMUM_TOKEN_LENGTH)
      Crypto.base58(length)
    end

    # The token length {.has_secure_token} declared for model_name's
    # attribute, {MINIMUM_TOKEN_LENGTH} when it declared none.
    # @api private
    def self.secure_token_length(model_name, attribute)
      key = "#{model_name}:#{attribute}"
      SECURE_TOKEN_LENGTHS.key?(key) ? SECURE_TOKEN_LENGTHS[key] : MINIMUM_TOKEN_LENGTH
    end

    def self.add_model_callback(kind, block)
      (CALLBACKS["#{self.name}:#{kind}"] ||= []) << block
      nil
    end

    # The models that declared after_commit / after_rollback (D139): their
    # saves open a transaction when none is open.
    TRANSACTIONAL_MODELS = {}

    # The Thread.current key of the records written in this thread's open
    # transaction, for the after_commit / after_rollback callbacks.
    TRANSACTION_RECORDS_KEY = :cybertrain_transaction_records

    def self.add_transaction_callback(kind, actions, block)
      actions.each { |action| add_model_callback("#{kind}:#{action}", block) }
      TRANSACTIONAL_MODELS[self.name] = true
      nil
    end

    def self.commit_actions(on)
      case on
      when nil then %w[create update destroy]
      when Symbol then [Model.commit_action_name(on)]
      when Array then on.map { |action| Model.commit_action_name(action) }.uniq
      else raise ArgumentError, "on: takes :create, :update, :destroy or an Array of them"
      end
    end

    def self.commit_action_name(action)
      name = action.to_s
      return name if name == "create" || name == "update" || name == "destroy"

      raise ArgumentError, "on: takes :create, :update or :destroy, not #{action.inspect}"
    end

    def self.transactional_model?(model_name)
      TRANSACTIONAL_MODELS.key?(model_name)
    end

    # Remembers a record that wrote its row in this thread's transaction.
    def self.enlist_transaction_record(record)
      list = Thread.current[TRANSACTION_RECORDS_KEY]
      if list.nil?
        list = Array.new(0) { Model.new }
        Thread.current[TRANSACTION_RECORDS_KEY] = list
      end
      list << record
      nil
    end

    # The DB.after_transaction hook: runs the after_commit (committed) or
    # after_rollback callbacks of the records the transaction wrote, once
    # per row, on the instance that wrote it last (Rails 7.1's
    # run_commit_callbacks_on_first_saved_instances_in_transaction =
    # false), each record at its first write's place, as Rails runs them.
    # Every record is done with the transaction before the first callback
    # runs, and a rollback restores every record even when a callback
    # raises.
    def self.run_transaction_callbacks(committed)
      list = Thread.current[TRANSACTION_RECORDS_KEY]
      return nil if list.nil?

      Thread.current[TRANSACTION_RECORDS_KEY] = nil
      # The list has a record once per write: the row's last writer is
      # the candidate, unless it would replace one that destroyed the row.
      chosen = {}
      list.each_with_index do |record, i|
        key = record.row_key__transaction
        j = chosen[key]
        if j.nil?
          chosen[key] = i
        else
          earlier = list[j]
          if earlier.object_id == record.object_id
            chosen[key] = i
          elsif !(earlier.action__transaction == "destroy" && record.action__transaction != "destroy")
            # One created in this transaction stays created through the
            # instances that update it.
            record.inherit_create__transaction(earlier)
            chosen[key] = i
          end
        end
      end
      seen = {}
      records = Array.new(0) { Model.new }
      list.each do |record|
        next if seen.key?(record.object_id)

        seen[record.object_id] = true
        records << record
      end
      runs = records.map { |record| list[chosen[record.row_key__transaction]].object_id == record.object_id }
      entered_new = records.map { |record| record.entered_new__transaction }
      actions = records.map { |record| record.end__transaction }
      begin
        records.each_with_index do |record, i|
          record.run_callbacks__transaction(committed, actions[i]) if runs[i]
        end
      ensure
        records.each_with_index { |record, i| record.restore__transaction(actions[i], entered_new[i]) } unless committed
      end
      nil
    end

    def self.validators_for(model_name)
      list = VALIDATORS[model_name]
      list.nil? ? Array.new(0) { Validator.new(:base, :presence) } : list
    end

    def self.callbacks_for(model_name, kind)
      CALLBACKS["#{model_name}:#{kind}"]
    end

    def self.now_string
      Cast.sql_datetime(Clock.now)
    end

    # `Cybertrain::DB.transaction`, under the name Rails gives it: saves,
    # updates, destroys and queries run in the block (on this thread) are one
    # transaction, committed when the block returns and rolled back when it
    # raises. The block gets the connection, for SQL of its own.
    #
    #     Article.transaction do |c|
    #       article.save!
    #       Comment.create(article_id: article.id, body: "First!")
    #     end
    #
    # As with ActiveRecord, the transaction is the database's, not the
    # model's: `Article.transaction` and `Comment.transaction` are the same.
    # It answers the block's value; `raise Cybertrain::DB::Rollback` rolls
    # back without an error, and `requires_new: true` nests a savepoint
    # (docs/design.md D158). As in ActiveRecord, a `save` returning false
    # does not roll anything back (raise, or use `save!`).
    # @param immediate [Boolean] BEGIN IMMEDIATE instead of BEGIN (SQLite;
    #   ignored on MySQL, where it does not serialize a read-then-write
    #   block: see {Cybertrain::DB.transaction})
    # @param durable [Boolean] sync this transaction's COMMIT to disk, so
    #   that it survives a power loss or an OS crash (SQLite's
    #   `synchronous = FULL` for this transaction only; ignored on MySQL:
    #   see {Cybertrain::DB.transaction})
    # @param requires_new [Boolean] a savepoint when nested
    # @yieldparam conn [Cybertrain::DB::Connection]
    # @return [Object, nil] the block's value
    # @api public
    def self.transaction(immediate: false, durable: false, requires_new: false, &block)
      Cybertrain::DB.transaction(immediate: immediate, durable: durable, requires_new: requires_new, &block)
    end

    # --- hooks every generated subclass overrides ---------------------------
    # The stubs are required: a base method calling a method only subclasses
    # define crashes the compiler (spikes/NOTES.md rule 3).

    def self.table_name = ""
    def self.column_names = Array.new(0) { "" }
    def model_name = ""
    # What a statement this record runs is called in a log record
    # ({TraceSink.statement_name}): `Article Update`.
    # @api private
    def statement_name__sql(operation) = TraceSink.statement_name(model_name, operation)
    # Single table inheritance (D164): the class names from the table's
    # model down to this record's class ("User", "Admin"); a generated STI
    # subclass overrides it. Callbacks and validations run for each name;
    # secure tokens and the transaction row key are the table model's.
    # @api private
    def model_names__sti = [model_name]
    # @api private
    def base_model_name__sti = model_names__sti[0]
    # Whether a class this record is an instance of declared after_commit
    # or after_rollback (D139).
    # @api private
    def transactional_record__sti?
      names = model_names__sti
      i = 0
      while i < names.size
        return true if Model.transactional_model?(names[i])

        i += 1
      end
      false
    end
    def read_attribute(name) = nil
    def write_attribute(name, value) = nil
    def assign_attributes(attrs) = self
    def to_row = { "" => Cast.to_sql(nil) }   # seeds the Hash<String, value> type
    def load_row(row) = nil
    # --- what a template may read (the reference contract) ------------------
    # `<%= post.title %>` has no `send` to go through (spikes/NOTES.md rule
    # 1), so a record answers a template by name, and these four hooks are
    # everything the template layer (Template::Interpreter#model_method,
    # FormBuilder.record_value) asks of a model besides id, persisted?,
    # new_record?, to_param and errors:
    #
    #   read_attribute(name)       a column's value (`:id` too)
    #   read_association(name)     an association's record, or a has_many's records as an Array
    #   call_view_method(name)     an arity-0 public method of app/models/<model>.rb
    #   attribute_or_method?(name) whether one of the three answers `name`
    #
    # The first three return nil both for a nil value and for a name they do
    # not know; attribute_or_method? is what tells the two apart. Templates
    # only read: no hook writes, saves or queries by a computed name.
    # None of them needs a request, so a record reads the same in
    # Views.render_partial / render_mail / render_component.
    def read_association(name) = nil
    def call_view_method(name) = nil

    # Whether a template may read `name` from this record. A generated
    # model answers with a `case` over its columns, associations and view
    # methods (ModelsEmitter.emit_attribute_or_method), so a name it does
    # not have is an "undefined method" error in the template instead of an
    # empty string (docs/design.md D71). The base answer is true: a model
    # that does not declare its names (a hand-written subclass) keeps
    # every unanswered name a nil.
    # @param name [Symbol]
    # @return [Boolean]
    # @api private
    def attribute_or_method?(name) = true
    # Declared associations (has_many / has_one / belongs_to): the
    # `dependent:` children, the caches {#reload} clears, and counter_cache.
    # counter_cache_created / _destroyed / _was / _moved have no stub: only
    # the generated callback blocks call them, and a block's record is typed
    # Cybertrain::Model, so a stub here would be the method they call.
    def destroy_dependents = nil
    def reset_association_caches = nil
    # Validations (docs/design.md D48): the generated model answers uniqueness
    # with a query, if: / unless: through a `case` over the names the model
    # file gives, and `validate :method` lines by calling each method. A
    # hand-written model has no uniqueness conflicts, every condition true
    # and no custom validations.
    def unique_value_taken?(attr, value, scope_attr, scope_value, exclude_id, case_sensitive) = false
    def validation_condition?(name) = true
    def run_custom_validations(context) = nil
    # The hooks gen writes for `accepts_nested_attributes_for` (D151);
    # these answer for a model without it.
    # @api private
    def validate_nested__nested(context) = nil
    # @api private
    def nested_pending__nested? = false
    # @api private
    def save_nested__nested = nil
    # The hooks gen writes for has_one_attached / has_many_attached
    # (cybertrain/storage, D166): the files assigned before a save are
    # attached after it, a destroy purges the record's files, and
    # url_for / image_tag of an attachment answer its path.
    # @api private
    def save_attachments__storage = nil
    # @api private
    def purge_attachments__storage = nil
    # @api private
    def blob_path__storage(disposition) = ""
    # A template's `x.variant(...)`: an attachment's Storage::Variant; any
    # other record answers itself, which Helpers refuses.
    # @api private
    def variant__storage(options) = self
    # The hooks gen writes for has_rich_text (cybertrain/rich_text, D168):
    # the bodies assigned are written after the save, a destroy deletes
    # the record's rows.
    # @api private
    def save_rich_texts__text = nil
    # @api private
    def delete_rich_texts__text = nil
    # @api private
    # 0, or 1 for a nested has_one and 2 for a nested has_many.
    def nested_kind__nested(name) = 0
    # @api private
    def nested_records__nested(name) = nil
    # The hooks gen writes for writing associations (D152): `<<` and
    # `delete` on an association's relation, and the middle rows a new
    # record's has_many :through writes when it is saved.
    # @api private
    def collection_add__assoc(name, id)
      raise ArgumentError, "#{model_name} has no association #{name} to add to"
    end

    # @api private
    def collection_delete__assoc(name, id)
      raise ArgumentError, "#{model_name} has no association #{name} to delete from"
    end

    # @api private
    def collections_pending__assoc? = false
    # @api private
    def save_collections__assoc = nil

    # Whether write_attribute hands a value given under a belongs_to's name
    # to its writer (docs/design.md D230): a record, which the writer
    # checks, or nil. What a request sends under the name is neither, and is
    # ignored as an unknown name's value is.
    # @api private
    def parent_value__assoc?(value) = value.nil? || value.is_a?(Cybertrain::Model)

    # Calls block number index of the model's `validates_each` calls (the
    # :each Validator's rule).
    # @api private
    def run_each_block(index, attr, value)
      EACH_BLOCKS[""][index].call(self, attr, value)
      nil
    end

    # Adds "is invalid" to the association name: what gen's
    # `validates_associated` check calls.
    # @api private
    def add_associated_error(name)
      e = errors
      e.add(name, I18n.error_message(e.model_key, name, :invalid))
      nil
    end
    def counter_cached? = false
    def counter_cache_columns = Array.new(0) { "" }
    # The optimistic locking column, "" when the model has none (the
    # generated class answers it, D147).
    def locking_column__lock = ""
    # Dirty tracking (docs/design.md D138): the generated model answers
    # these from the `__was` snapshots of its columns (DirtyEmitter). They
    # are called on implicit self only (from {#save}, {#update_columns} and
    # the record-wide methods below), where the override is reached;
    # callback blocks call the generated per-column methods, which have no
    # stub here (spikes/NOTES.md rule 88).
    # A model without the generated hooks (one written by hand) answers
    # Dirty::UNTRACKED, so {#save} writes every column of it (D161).
    def changed_names__dirty(saved) = Dirty::UNTRACKED
    def change_pair__dirty(name, saved) = Dirty.pair_of(nil, nil)
    def changes_applied__dirty = nil
    def changes_rolled_back__dirty = nil
    def clear_attribute_change__dirty(name) = nil
    def restore_attribute__dirty(name) = nil

    # --- concrete ----------------------------------------------------------

    # Whether an attribute was assigned a value other than the one the
    # database holds (the one loaded, or written by the last save; for a
    # new record, the column's default). Rails' ActiveModel::Dirty: the
    # model also answers `changed`, `changes`, and per column
    # `title_changed?`, `title_was`, `saved_change_to_title?` and the rest
    # (the models guide, "Dirty tracking").
    # @example
    #   before_save { |post| post.slug = post.title.downcase if post.title_changed? }
    # @return [Boolean]
    # @api public
    def changed? = !changed_names__dirty(false).empty?

    # The same as {#changed?}, Rails' name for it in a `before_*` callback.
    # @return [Boolean]
    # @api public
    def has_changes_to_save? = changed?

    # Whether the last {#save} changed any column (in an `after_save`
    # callback, and after it).
    # @return [Boolean]
    # @api public
    def saved_changes? = !changed_names__dirty(true).empty?

    # {#changed?} for one attribute, by name (`:title` or `"title"`).
    # @param name [Symbol, String]
    # @return [Boolean]
    # @api public
    def attribute_changed?(name) = changed_names__dirty(false).include?(Key.string_of(name))

    # The same as {#attribute_changed?}.
    # @param name [Symbol, String]
    # @return [Boolean]
    # @api public
    def will_save_change_to_attribute?(name) = attribute_changed?(name)

    # Whether the last {#save} changed the attribute `name`.
    # @param name [Symbol, String]
    # @return [Boolean]
    # @api public
    def saved_change_to_attribute?(name) = changed_names__dirty(true).include?(Key.string_of(name))

    # The same as {#saved_change_to_attribute?}.
    # @param name [Symbol, String]
    # @return [Boolean]
    # @api public
    def attribute_previously_changed?(name) = saved_change_to_attribute?(name)


    # The primary key, `0` until the record is first saved.
    # @return [Integer]
    # @api public
    attr_reader :id

    # The validation messages from the last {#valid?} or {#save}.
    # @return [Errors]
    # @api public
    def errors
      e = @errors
      return e unless e.nil?

      # The dictionary key full_messages and the validators look names
      # and messages up by ("post", "admin/post").
      e = Errors.new(Inflector.underscore(model_name))
      @errors = e
      e
    end

    def initialize
      @id = 0
      @persisted = false
      @kept_id__write = false
      # Made on first use: a page that lists loaded records never validates
      # them, and an Errors (with its Hash and seed Array) per record was a
      # few dozen allocations per request.
      @errors = nil
      # The columns a `select(...)` left out of this record's row (SQL
      # names), shared by every record of one load; empty for a whole row.
      @missing_columns = Model::NO_COLUMNS
      # What this record did in the open transaction ("" none, "create",
      # "update" or "destroy"), for after_commit (D139), and whether it was
      # a new record when the transaction first wrote it.
      @action__transaction = ""
      @entered_new__transaction = false
      # Built through a parent's nested attributes (D151): its foreign key
      # is the parent's to fill in at the save.
      @nested_owned__nested = false
      # The columns whose last assigned value was malformed, and those whose
      # stored cell could not be read (D188).
      @malformed_names__cast = Model::NO_COLUMNS
      @malformed_rejected__cast = false
      @unreadable_names__cast = Model::NO_COLUMNS
    end

    # Marks a record built through a parent's `<name>_attributes` (D151):
    # validation leaves its foreign key to the parent's save.
    # @api private
    def nested_owned__nested!
      @nested_owned__nested = true
      nil
    end

    # @api private
    def nested_owned__nested? = @nested_owned__nested

    # The empty column list a whole record holds (never written into).
    NO_COLUMNS = Array.new(0) { "" }

    # Marks the columns a `select(...)` left out (the generated Relation
    # calls it on each record it loads); their readers then raise
    # {MissingAttributeError}.
    # @api private
    def missing_columns!(columns)
      @missing_columns = columns
      nil
    end

    # Whether the column `name` (its SQL name) was left out of this
    # record's row by `select(...)`.
    # @param name [String]
    # @return [Boolean]
    # @api public
    def attribute_missing?(name)
      return false if @missing_columns.empty?

      @missing_columns.include?(name)
    end

    # Raises {MissingAttributeError} when `select(...)` left the column
    # `name` (its SQL name) out of this record's row. Every generated
    # column reader calls it first.
    # @api private
    def require_attribute!(name)
      return nil if @missing_columns.empty?
      return nil unless @missing_columns.include?(name)

      raise MissingAttributeError, "missing attribute '#{name}' for #{model_name}"
    end

    # The SQL column a read_attribute / write_attribute key names: the key
    # itself, or for a renamed reader (`class_column`) its column.
    def attribute_column_of(key)
      name = Key.string_of(key)
      return name if self.class.column_names.include?(name)
      return name[0, name.size - 7] if name.end_with?("_column")

      name
    end

    # {#require_attribute!} for a read_attribute key.
    # @api private
    def require_attribute_key!(key)
      return nil if @missing_columns.empty?

      require_attribute!(attribute_column_of(key))
    end

    # The generated write_attribute calls this on a record loaded through
    # `select(...)`: a column written is no longer missing, so its reader
    # answers the value and `save` writes it.
    # @api private
    def attribute_written!(key)
      return nil if @missing_columns.empty?

      name = attribute_column_of(key)
      return nil unless @missing_columns.include?(name)

      kept = Array.new(0) { "" }
      @missing_columns.each { |c| kept << c unless c == name }
      @missing_columns = kept
      nil
    end

    # The first MAX_LOGGED_UNREADABLE columns whose unreadable cells were
    # logged: one line per column and process, not one per row of every
    # page that lists them. Guarded: Spinel has no GVL.
    MAX_LOGGED_UNREADABLE = 100
    UNREADABLE_LOCK = Mutex.new
    UNREADABLE_LOGGED = { "" => true }

    # Whether the stored cell of the column `name` (its SQL name) holds
    # something its type cannot read: text that is no date in a date or
    # datetime column, text that is no JSON in a json column. The reader
    # then answers what stands in for it (nil, 1970-01-01 for a NOT NULL
    # date, `{}`), and {#save} leaves the cell as it is unless the attribute
    # is given another value (docs/design.md D188).
    # @example
    #   event.unreadable_attribute?("held_on")  # => true: not 1970-01-01, damaged
    # @param name [Symbol, String]
    # @return [Boolean]
    # @api public
    def unreadable_attribute?(name)
      # A json column finds out when it is read.
      read_attribute(Key.string_of(name).to_sym)
      @unreadable_names__cast.include?(attribute_column_of(name))
    end

    # load_row's call for a date or datetime cell that was cast to nil:
    # nothing for NULL. Blank text is kept from being overwritten like any
    # other text, but it is no damage, so it is not logged.
    # @api private
    def unreadable_cell__cast(column, cell)
      return nil if cell.nil?

      note_unreadable__cast(column, !Cast.absent?(cell))
    end

    # A json reader's call for stored text whose root is not an object:
    # only text that is not JSON is damage (`[1]` is what Rails wrote, D160).
    # @api private
    def unreadable_json__cast(column, text)
      return nil if @unreadable_names__cast.include?(column)

      s = text.to_s
      return nil if s.strip == "null" || !Cast.parse_json(s).nil?

      note_unreadable__cast(column, true)
    end

    # @api private
    def note_unreadable__cast(column, log)
      kept = Array.new(0) { "" }
      @unreadable_names__cast.each { |c| kept << c unless c == column }
      kept << column
      @unreadable_names__cast = kept
      return nil unless log

      key = "#{base_model_name__sti}.#{column}"
      first = false
      UNREADABLE_LOCK.synchronize do
        if !UNREADABLE_LOGGED.key?(key) && UNREADABLE_LOGGED.size <= MAX_LOGGED_UNREADABLE
          UNREADABLE_LOGGED[key] = true
          first = true
        end
      end
      # The id, never the cell: it may hold what must not be logged.
      if first
        Cybertrain.logger.warn("#{key}: the stored value of id=#{@id} cannot be read as the column's type; " \
                               "the reader answers an empty value and save leaves the cell alone " \
                               "(logged once per column)")
      end
      nil
    end

    # The generated write_attribute's call after a date, datetime, json or
    # exact_decimal column is written: remembers a malformed value, forgets it when the
    # column is written again.
    # @api private
    def malformed_input__cast(column, malformed)
      return nil if !malformed && @malformed_names__cast.empty?

      kept = Array.new(0) { "" }
      @malformed_names__cast.each { |c| kept << c unless c == column }
      kept << column if malformed
      @malformed_names__cast = kept
      nil
    end

    # Whether an attribute still holds what a malformed value was cast to:
    # false once the plain writer (`post.held_on = date`) or a callback gave
    # it a value.
    def fallback_value__cast(column)
      value = read_attribute(column.to_sym)
      case value
      when nil then true
      when Hash then value.empty?
      else false
      end
    end

    # The decimal columns without a precision (one with a precision has a
    # range validation, D73) whose changed value is not finite; the
    # generated model overrides it.
    # @api private
    def non_finite_columns__cast = Model::NO_COLUMNS

    # valid?'s last step: "is invalid" ("is not a number" in an
    # exact_decimal column) for each malformed value, in place of messages
    # such as "can't be blank" about the empty value it became.
    def add_malformed_errors__cast
      @malformed_names__cast.each do |column|
        next unless fallback_value__cast(column)

        key = Relation.exact_scale_of(self.class.table_name, column) >= 0 ? :not_a_number : :invalid
        text = I18n.error_message(errors.model_key, column.to_sym, key, {}, "")
        errors.replace_messages__cast(column.to_sym, text)
        @malformed_rejected__cast = true
      end
      non_finite_columns__cast.each do |column|
        text = I18n.error_message(errors.model_key, column.to_sym, :not_a_number, {}, "")
        errors.replace_messages__cast(column.to_sym, text)
        @malformed_rejected__cast = true
      end
      nil
    end

    # Whether the last valid? refused a malformed value, a nested child's
    # included.
    # @api private
    def malformed_rejected__cast? = @malformed_rejected__cast

    # @api private
    def malformed_nested__cast!
      @malformed_rejected__cast = true
      nil
    end

    # save! / validate!'s exception.
    def raise_invalid__cast
      message = "Validation failed: #{errors.full_messages.join(", ")}"
      raise MalformedInput, message if @malformed_rejected__cast

      raise RecordInvalid, message
    end

    # A column whose cell was just written: readable, and what was assigned
    # to it is settled.
    # @api private
    def cell_written__cast(column)
      malformed_input__cast(column, false)
      return nil if @unreadable_names__cast.empty?

      kept = Array.new(0) { "" }
      @unreadable_names__cast.each { |c| kept << c unless c == column }
      @unreadable_names__cast = kept
      nil
    end

    def set_id(v)
      @id = v
      nil
    end

    # Has the INSERT write this new record's id, which it leaves to the
    # database otherwise (Relation#build_given_id__write).
    # @api private
    def keep_id__write
      @kept_id__write = true
      nil
    end

    def mark_persisted!
      @persisted = true
      nil
    end

    # @return [Boolean] true once the record has been saved or was loaded
    #   from the database, false after {#destroy}
    # @api public
    def persisted?
      @persisted
    end

    # @return [Boolean] the opposite of {#persisted?}
    # @api public
    def new_record?
      !@persisted
    end

    # The id as a String, what route helpers put in a URL (`"0"` for a new
    # record).
    # @return [String]
    # @api public
    def to_param
      @id.to_s
    end

    # The record's cache key, as Rails': `"posts/3"`, `"posts/new"` for a
    # new record (D153).
    # @return [String]
    # @api public
    def cache_key
      collection = Inflector.pluralize(Inflector.underscore(model_name))
      @persisted ? "#{collection}/#{@id}" : "#{collection}/new"
    end

    # `updated_at` in UTC to the microsecond (`"20261215090000123456"`),
    # "" when the model has no `updated_at` or it is nil (Rails answers
    # nil).
    # @return [String]
    # @api public
    def cache_version
      return "" unless attribute_or_method?(:updated_at)

      at = read_attribute(:updated_at)
      case at
      when Time
        utc = at.utc
        "#{utc.strftime("%Y%m%d%H%M%S")}#{utc.usec.to_s.rjust(6, "0")}"
      else ""
      end
    end

    # `"posts/3-20261215090000123456"`, the key the template `cache`
    # helper uses for a record (D153); cache_key alone without a version.
    # @return [String]
    # @api public
    def cache_key_with_version
      version = cache_version
      version.empty? ? cache_key : "#{cache_key}-#{version}"
    end

    # Clears {#errors}, runs the {.before_validation} callbacks, then every
    # rule declared with {.validates}, then the {.validate} methods. The
    # context is the one given (`valid?(:account_setup)`), else `:create`
    # for a new record and `:update` for a persisted one; rules with `on:`
    # run in theirs only, the others in every context.
    # @param context [Symbol, nil]
    # @return [Boolean] true when no errors were added
    # @raise [StrictValidationFailed] when a `strict: true` rule fails
    # @api public
    def valid?(context = nil)
      errors.clear
      @malformed_rejected__cast = false
      run_callbacks("before_validation")
      ctx = context.nil? ? (new_record? ? :create : :update) : context
      # The table model's rules, then each STI subclass's (D164).
      names = model_names__sti
      i = 0
      while i < names.size
        Model.validators_for(names[i]).each { |v| v.validate(self, ctx) }
        i += 1
      end
      run_custom_validations(ctx)
      validate_nested__nested(ctx)
      add_malformed_errors__cast
      errors.empty?
    end

    # The opposite of {#valid?} (which it runs, in the same context).
    # @param context [Symbol, nil]
    # @return [Boolean]
    # @api public
    def invalid?(context = nil) = !valid?(context)

    # {#valid?}, raising {RecordInvalid} instead of returning false.
    # @param context [Symbol, nil]
    # @return [true]
    # @raise [RecordInvalid] a {MalformedInput} for a value that could not
    #   be read
    # @api public
    def validate!(context = nil)
      raise_invalid__cast unless valid?(context)

      true
    end

    # Validates, then runs before_save, before_create/before_update, writes
    # the row, and runs after_create/after_update and after_save -- the
    # ActiveRecord order. Returns false (and writes nothing) when invalid.
    #
    # A new record is INSERTed (`created_at` / `updated_at` are filled in when
    # the table has them and they are nil) and gets its {#id}; a persisted one
    # is UPDATEd: the columns that changed (its `changed` names), with
    # `updated_at` set to now, or nothing at all when none changed (Rails'
    # partial updates; {Model.partial_updates} turns them off). Timestamps
    # are UTC, to the second.
    #
    # @example
    #   @article = Article.new(article_params)
    #   if @article.save
    #     redirect_to article_path(@article), status: :see_other
    #   else
    #     render :new, status: :unprocessable_entity
    #   end
    # @return [Boolean] false when invalid (see {#errors})
    # `context:` validates in that context instead of `:create` /
    # `:update` (`save(context: :account_setup)`); `validate: false` skips
    # validation (and before_validation) altogether.
    # @param context [Symbol, nil]
    # @raise [DB::Error] when SQLite refuses the write (a NOT NULL or foreign
    #   key constraint, a missing column)
    # @api public
    def save(context: nil, validate: true)
      return false if validate && !valid?(context)

      if transactional_record__sti? && !Cybertrain::DB.in_transaction?
        # As Rails: a model with after_commit / after_rollback saves in a
        # transaction (D139), whose end runs them.
        Cybertrain::DB.transaction { |_c| save_valid__transaction }
      elsif (nested_pending__nested? || collections_pending__assoc?) && !Cybertrain::DB.in_transaction?
        # The nested records are written in the parent's transaction
        # (D151): a child that fails rolls the parent's row back too.
        was_new = !@persisted
        begin
          Cybertrain::DB.transaction { |_c| save_valid__transaction }
        rescue StandardError => e
          if was_new
            @persisted = false
            @id = 0
            changes_rolled_back__dirty
          end
          raise e
        end
      else
        save_valid__transaction
      end
      true
    end

    def save_valid__transaction
      run_callbacks("before_save")
      if @persisted
        # A counter_cache child reads its persisted key (before_update),
        # writes the row and moves the counts (after_update) in one
        # transaction, so a raise leaves the counters as they were.
        if counter_cached? && !Cybertrain::DB.in_transaction?
          Cybertrain::DB.transaction { |_c| update_with_callbacks }
        else
          update_with_callbacks
        end
      elsif counter_cached? && !Cybertrain::DB.in_transaction?
        # A counter_cache child writes the row and increments the parent's
        # count (after_create) in one transaction too.
        begin
          Cybertrain::DB.transaction { |_c| create_with_callbacks }
        rescue StandardError => e
          # Rolled back: the record is new again, its changes pending.
          @persisted = false
          @id = 0
          changes_rolled_back__dirty
          raise e
        end
      else
        create_with_callbacks
      end
      save_nested__nested
      save_collections__assoc
      save_attachments__storage
      save_rich_texts__text
      run_callbacks("after_save")
      nil
    end

    # Writes a new token into attribute when it is blank: the before_create
    # step of {.has_secure_token}.
    # @api private
    def fill_secure_token(attribute, length)
      current = read_attribute(attribute.to_sym)
      blank = current.nil? || current.to_s.empty?
      write_attribute(attribute.to_sym, Model.generate_unique_secure_token(length: length)) if blank
      nil
    end

    # Gives the record a new token in attribute and saves it (raising as
    # {#save!} does): what gen's `regenerate_<attribute>` calls.
    # @param attribute [Symbol]
    # @return [true]
    # @api public
    def regenerate_secure_token(attribute)
      length = Model.secure_token_length(base_model_name__sti, attribute.to_s)
      write_attribute(attribute.to_sym, Model.generate_unique_secure_token(length: length))
      save!
    end

    # Like {#save}, but raises instead of returning false.
    # @param context [Symbol, nil] as {#save}'s
    # @return [true]
    # @raise [RecordInvalid] when validation fails
    # @api public
    def save!(context: nil, validate: true)
      raise_invalid__cast unless save(context: context, validate: validate)

      true
    end

    # Sets one attribute and saves without validating (the callbacks run),
    # as Rails' update_attribute.
    # @param name [Symbol, String]
    # @param value [Object]
    # @return [Boolean] the result of {#save}
    # @api public
    def update_attribute(name, value)
      write_attribute(Key.string_of(name).to_sym, value)
      save(validate: false)
    end

    # {#update_columns} of one column.
    # @param name [Symbol, String]
    # @param value [Object]
    # @return [true]
    # @api public
    def update_column(name, value)
      update_columns({ Key.string_of(name) => value })
    end

    # Adds `by` to the attribute in memory (nil counts as 0); nothing is
    # written.
    # @param attr [Symbol, String]
    # @param by [Integer, Float]
    # @return [Model] self
    # @api public
    def increment(attr, by = 1)
      key = Key.string_of(attr).to_sym
      if Relation.exact_scale_of(self.class.table_name, Key.string_of(attr)) >= 0
        raise ArgumentError, "increment: #{key} is an exact_decimal column: assign the BigDecimal sum, or add in the " \
                             "database with the relation's increment(:#{key}, by: amount)"
      end
      value = read_attribute(key)
      case value
      when Integer then write_attribute(key, value + by)
      when Float then write_attribute(key, value + by)
      when nil then write_attribute(key, by)
      else raise ArgumentError, "increment: #{key} is not a number"
      end
      self
    end

    # {#increment} by `-by`.
    # @return [Model] self
    # @api public
    def decrement(attr, by = 1) = increment(attr, -by)

    # Adds `by` to the column in the database with one `UPDATE ... SET c =
    # COALESCE(c, 0) + ?` (so concurrent increments add up) and in memory,
    # where the attribute then has no pending change. No validation or
    # callback runs; `touch: true` also sets `updated_at` (a column name,
    # that column as well) in the same UPDATE and runs {.after_touch}.
    # @param attr [Symbol, String]
    # @param by [Integer]
    # @param touch [Boolean, Symbol, nil]
    # @return [true]
    # @raise [ArgumentError] for a new record or a name that is no column
    # @api public
    def increment!(attr, by = 1, touch: nil)
      name = Key.string_of(attr)
      raise ArgumentError, "increment!: #{model_name} is not saved (a new record has no row)" unless @persisted
      raise ArgumentError, "increment!: #{name.inspect} is not a column of #{model_name}" unless column_name?(name)

      increment(attr, by)
      touched = touched_columns("increment!", touch, !(touch.nil? || touch == false))
      table = Cybertrain::DB::Dialect.quote_ident(self.class.table_name)
      quoted = Cybertrain::DB::Dialect.quote_ident(name)
      sets = ["#{quoted} = COALESCE(#{quoted}, 0) + ?"]
      binds = Cast.empty_binds
      binds << by
      now = Model.now_string
      touched.each do |t|
        sets << "#{Cybertrain::DB::Dialect.quote_ident(t)} = ?"
        binds << now
        write_attribute(t.to_sym, now)
      end
      # As Rails: the optimistic lock moves on, unchecked (D147).
      lock = locking_column__lock
      unless lock == ""
        quoted_lock = Cybertrain::DB::Dialect.quote_ident(lock)
        sets << "#{quoted_lock} = COALESCE(#{quoted_lock}, 0) + 1"
        current = read_attribute(lock.to_sym)
        case current
        when Integer then write_attribute(lock.to_sym, current + 1)
        else write_attribute(lock.to_sym, 1)
        end
      end
      binds << @id
      sql = "UPDATE #{table} SET #{sets.join(", ")} WHERE #{Cybertrain::DB::Dialect.quote_ident("id")} = ?"
      statement = statement_name__sql("Update All")
      Cybertrain::DB.with { |c| c.execute(sql, binds, statement) }
      clear_attribute_change__dirty(name)
      touched.each { |t| clear_attribute_change__dirty(t) }
      clear_attribute_change__dirty(lock) unless lock == ""
      run_callbacks("after_touch") unless touched.empty?
      true
    end

    # {#increment!} by `-by`.
    # @return [true]
    # @api public
    def decrement!(attr, by = 1, touch: nil) = increment!(attr, -by, touch: touch)

    # Flips a boolean attribute in memory (nil becomes true).
    # @param attr [Symbol, String]
    # @return [Model] self
    # @api public
    def toggle(attr)
      key = Key.string_of(attr).to_sym
      write_attribute(key, read_attribute(key) != true)
      self
    end

    # {#toggle}, then {#update_attribute}: saved without validation, with
    # the callbacks.
    # @return [Boolean]
    # @api public
    def toggle!(attr)
      toggle(attr)
      key = Key.string_of(attr).to_sym
      update_attribute(key, read_attribute(key))
    end

    # Sets `updated_at` (when the table has it) and the named columns to
    # `time` (now by default) with one UPDATE, then runs {.after_touch}
    # (which touches `belongs_to ..., touch: true` parents). No validation
    # or save callback runs. With no column to write it writes nothing.
    # @example
    #   comment.touch
    #   post.touch(:last_comment_at, time: Time.utc(2026, 1, 1))
    # @param names [Array<Symbol, String>]
    # @param time [Time, nil]
    # @return [true]
    # @raise [ArgumentError] for a new or destroyed record, or a name that
    #   is no column
    # @api public
    def touch(*names, time: nil)
      unless @persisted
        raise ArgumentError, "touch: #{model_name} is not saved (cannot touch a new or destroyed record)"
      end

      touched = Array.new(0) { "" }
      touched << "updated_at" if column?("updated_at")
      names.each do |n|
        name = Key.string_of(n)
        raise ArgumentError, "touch: #{name.inspect} is not a column of #{model_name}" unless column_name?(name)

        touched << name unless touched.include?(name)
      end
      return true if touched.empty?

      # As Rails, a touch runs the transaction callbacks (D139): in a
      # transaction of its own when none is open.
      if transactional_record__sti? && Cybertrain::DB.outside_app_transaction?
        Cybertrain::DB.transaction { |_c| touch_columns__touch(touched, time) }
      else
        touch_columns__touch(touched, time)
      end
      true
    end

    # touch's write, after its checks: the columns to set to `time` (now
    # when nil), the lock moved on, after_touch run.
    def touch_columns__touch(touched, time)
      stamp = time.nil? ? Model.now_string : Cast.sql_datetime(time)
      attrs = { "updated_at" => stamp }
      attrs.delete("updated_at")
      touched.each { |t| attrs[t] = stamp }
      lock = locking_column__lock
      if lock == ""
        update_columns(attrs)
      else
        # As Rails: a touch moves the optimistic lock on, and checks it.
        was = lock_value__lock(lock)
        locked = { lock => was + 1 }
        attrs.each { |k, v| locked[k] = v }
        names = Array.new(0) { "" }
        locked.each { |k, _v| names << k }
        write_columns(locked, names, lock, was)
      end
      note_write__transaction("update")
      run_callbacks("after_touch")
      nil
    end

    # Assigns the attributes (cast to the column types) and saves.
    # @example
    #   @article.update(article_params)
    # @param attrs [Hash{String, Symbol => Object}] e.g. a permitted
    #   {Params#permit} Hash
    # @return [Boolean] the result of {#save}
    # @raise [UnknownAttributeError] for a name the model has no writer for
    # @raise [ForbiddenAttributesError] for parameters nothing permitted
    # @api public
    def update(attrs)
      assign_attributes(attrs)
      save
    end

    # Like {#update}, but raises instead of returning false.
    # @example
    #   @article.update!(published: true)
    # @param attrs [Hash{String, Symbol => Object}]
    # @return [true]
    # @raise [RecordInvalid] when validation fails
    # @raise [UnknownAttributeError] for a name the model has no writer for
    # @api public
    def update!(attrs)
      assign_attributes(attrs)
      save!
    end

    # What a generated write_attribute does with a name that is no
    # attribute of the model.
    # @api private
    def unknown_attribute__write!(name)
      message = "unknown attribute '#{name}' for #{model_name}."
      raise UnknownAttributeError, message
    end

    # Writes the given columns straight to the row with one UPDATE of
    # exactly those columns, then keeps the new values on the record: no
    # validation, no callback, `updated_at` left alone. Each value is cast
    # as the attribute writer casts it and stored as {#save} would store it
    # (a decimal rounded to its scale, a Hash as JSON text). Keys are SQL
    # column names.
    # @example
    #   article.update_columns(views: article.views + 1)
    # @param attributes [Hash{Symbol => Object}] column => value
    # @return [true]
    # @raise [ArgumentError] on an empty Hash, a key that is not a column
    #   of the model (or is `id`), or a record that was never saved
    # @api public
    def update_columns(attributes)
      attrs = PermittedParams.assignable(attributes)
      raise ArgumentError, "update_columns: no attributes" if attrs.empty?
      raise ArgumentError, "update_columns: #{model_name} is not saved (a new record has no row)" unless @persisted

      names = Array.new(0) { "" }
      attrs.each do |key, _value|
        name = Key.string_of(key)
        unless name != "id" && column?(name)
          raise ArgumentError, "update_columns: #{name.inspect} is not a column of #{model_name}"
        end

        names << name
      end
      write_columns(attrs, names, "", 0)
    end

    # update_columns' write: `names` are the checked columns of attrs.
    # With a locking column `lock` (touch, D147) the UPDATE also requires
    # its value to still be `was`, else StaleObjectError.
    def write_columns(attrs, names, lock, was)
      attrs.each { |key, value| write_attribute(Key.string_of(key).to_sym, value) }
      # to_row's expressions for those columns: the generated casts and
      # scale rounding, read off the values just written.
      row = to_row
      sets = Array.new(0) { "" }
      binds = Cast.empty_binds
      names.each do |name|
        sets << "#{Cybertrain::DB::Dialect.quote_ident(name)} = ?"
        binds << row[name]
      end
      binds << @id
      table = Cybertrain::DB::Dialect.quote_ident(self.class.table_name)
      id_column = Cybertrain::DB::Dialect.quote_ident("id")
      set_list = sets.join(", ")
      sql = "UPDATE #{table} SET #{set_list} WHERE #{id_column} = ?"
      statement = statement_name__sql("Update")
      if lock == ""
        Cybertrain::DB.with { |c| c.execute(sql, binds, statement) }
      else
        sql += " AND #{Cybertrain::DB::Dialect.quote_ident(lock)} = ?"
        binds << was
        written = Cybertrain::DB.with do |c|
          c.execute(sql, binds, statement)
          c.changes
        end
        stale_unless_one__lock(written, lock, was, "touch")
      end
      # The written columns are what the database holds now.
      names.each do |name|
        clear_attribute_change__dirty(name)
        cell_written__cast(name)
      end
      true
    end

    # Runs {.before_destroy}, removes the `dependent:` children of
    # {.has_many} / {.has_one}, deletes the row, runs {.after_destroy}, all
    # in one transaction (joining one already open): a raise anywhere rolls
    # every step back and the record stays {#persisted?}. Afterwards the
    # record keeps its attributes and id but is no longer {#persisted?}.
    #
    # A record that was never saved has no row: destroy then runs no
    # callbacks, sends no DELETE and returns false.
    # @return [Boolean]
    # @api public
    def destroy
      return false unless @persisted

      begin
        if Cybertrain::DB.in_transaction?
          destroy_with_callbacks
        else
          Cybertrain::DB.transaction { |_c| destroy_with_callbacks }
        end
      rescue StandardError => e
        # A model with transaction callbacks is restored by its rollback
        # (D139), and stays destroyed when the raise came from an
        # after_commit, after the DELETE was committed.
        @persisted = true unless transactional_record__sti?
        raise e
      end
      true
    end

    # Like {#destroy}, but raises when nothing was deleted (the record was
    # never saved, or is destroyed already).
    # @return [true]
    # @raise [RecordNotDestroyed]
    # @api public
    def destroy!
      return true if destroy

      message = "Failed to destroy #{model_name} with id=#{@id}"
      raise RecordNotDestroyed, message
    end

    # Re-reads every column from the database and forgets every
    # association it had read (a belongs_to parent, a preload).
    # @return [self]
    # @raise [RecordNotFound] when the row is gone
    # @api public
    def reload
      reload_row("")
    end

    # Re-reads the row as {#reload} does, with `SELECT ... FOR UPDATE` on
    # MySQL (SQLite has no row lock; use {#with_lock}, which takes its
    # write lock), inside the transaction you opened. A String is the
    # locking clause itself (`lock!("FOR SHARE")`).
    # @param clause [Boolean, String]
    # @return [self]
    # @raise [RuntimeError] when the record has changes to save, as Rails
    # @raise [RecordNotFound] when the row is gone
    # @api public
    def lock!(clause = true)
      if has_changes_to_save?
        raise "Locking a record with unpersisted changes is not supported. Use `save` to persist the changes, " \
              "or `reload` to discard them explicitly. Changed attributes: #{changed.join(", ")}."
      end

      case clause
      when true then reload_row(Cybertrain::DB::Dialect.relation_lock(" FOR UPDATE"))
      when String then reload_row(Cybertrain::DB::Dialect.relation_lock(" #{clause.strip}"))
      else raise ArgumentError, "lock! takes true or a locking clause String"
      end
    end

    # Opens a transaction (joining one already open), {#lock!}s the record
    # and runs the block in it. On SQLite the transaction starts with
    # BEGIN IMMEDIATE, so other writers wait for it (the whole database,
    # not one row). Returns the block's value, as {DB.transaction} does
    # (nil after a DB::Rollback).
    # @example
    #   account.with_lock do
    #     account.balance -= 100
    #     account.save!
    #   end
    # @return [Object] the block's value
    # @api public
    def with_lock(&block)
      run_with_lock__lock(block)
    end

    def run_with_lock__lock(block)
      Cybertrain::DB.transaction(immediate: true) do |_c|
        lock!
        block.call
      end
    end

    # reload's SELECT, ending with `lock` (a locking clause or "").
    def reload_row(lock)
      sql = "SELECT * FROM #{Cybertrain::DB::Dialect.quote_ident(self.class.table_name)} " \
            "WHERE #{Cybertrain::DB::Dialect.quote_ident("id")} = ?#{lock}"
      id = @id
      statement = statement_name__sql("Load")
      found = Cybertrain::DB.with { |c| c.execute_models(sql, [id], statement) }
      raise RecordNotFound, "Couldn't find #{model_name} with id=#{id}" if found.empty?
      @malformed_names__cast = Model::NO_COLUMNS
      @unreadable_names__cast = Model::NO_COLUMNS
      load_row(found[0])
      @missing_columns = Model::NO_COLUMNS
      reset_association_caches
      self
    end

    # Records are equal when they are the same model and the same saved row.
    # Two unsaved records are never equal, not even a record to itself.
    # @param other [Object]
    # @return [Boolean]
    # @api public
    def ==(other)
      return false unless other.is_a?(Model)
      @id != 0 && @id == other.id && model_name == other.model_name
    end

    # Every column, keyed by its SQL name, `"id"` first, with typed values;
    # a column `select(...)` left out of the record is not in it.
    # @example
    #   article.attributes
    #   # => {"id" => 1, "title" => "Hello", "body" => "...", "created_at" => 2026-10-05 09:00:00 UTC, ...}
    # @return [Hash{String => Object}]
    # @api public
    def attributes
      attrs = { "id" => read_attribute(:id) }
      self.class.column_names.each do |column|
        next if column == "id" || attribute_missing?(column)

        attrs[column] = read_attribute(column.to_sym)
      end
      attrs
    end

    # {#attributes}, ready for JSON: a Time becomes its ISO 8601 String
    # (`"2026-10-05T09:00:00.000Z"`); booleans, numbers, Strings and nil
    # stay as they are (Cast.to_sql would turn booleans into 1/0).
    #
    # The options are Rails': `only:` keeps the columns named, `except:`
    # drops them, `methods:` adds the value of each view method named (an
    # argless method of the model), and `include:` adds each association
    # named, as JSON in turn: a belongs_to or has_one as an object (null
    # when there is none), a has_many as an array. `include:` takes a
    # Symbol, a Hash of association names to the same options for that
    # association (`include: { user: { only: [:id, :name] } }`), or an Array
    # of Symbols and such Hashes. Names may be Symbols or Strings. An empty
    # `only:` of as_json itself is all columns, so that a model's own as_json
    # may hand on its default `only: []`; in an `include:`, and in `render
    # json:`, `only: []` is none, as in Rails.
    # @example
    #   message.as_json(only: [:id, :body], include: { user: { only: [:id, :name] } })
    #   # => {"id" => 1, "body" => "Hi", "user" => {"id" => 3, "name" => "Ann"}}
    # @param only [Array<Symbol, String>, Symbol] columns to keep (all when empty)
    # @param except [Array<Symbol, String>, Symbol] columns to drop
    # @param methods [Array<Symbol, String>, Symbol] view methods to add
    # @param include [Symbol, Array<Symbol, Hash>, Hash{Symbol => Hash}] associations to add
    # @return [Hash{String => Object}]
    # @raise [ArgumentError] for a method or an association the model does not have
    # @api public
    def as_json(only: Model::NO_JSON_NAMES, except: Model::NO_JSON_NAMES, methods: Model::NO_JSON_NAMES,
                include: Model::NO_JSON_NAMES)
      json_with(Model.json_names(only), Model.json_names(except), Model.json_names(methods), include)
    end

    # {#as_json} as a JSON String, e.g. for `render json: @article.to_json`;
    # takes {#as_json}'s options.
    # @return [String]
    # @api public
    def to_json(only: Model::NO_JSON_NAMES, except: Model::NO_JSON_NAMES, methods: Model::NO_JSON_NAMES,
                include: Model::NO_JSON_NAMES)
      JSON.generate(json_with(Model.json_names(only), Model.json_names(except), Model.json_names(methods), include))
    end

    # The empty default of as_json's options.
    NO_JSON_NAMES = Array.new(0) { "" }.freeze

    # An option's names as Strings: an Array's, a Symbol's or a String's,
    # none for anything else (nil).
    # @api private
    def self.json_names(value)
      out = Array.new(0) { "" }
      case value
      when Array then value.each { |v| out << "#{v}" }
      when Symbol, String then out << "#{value}"
      end
      out
    end

    # {.json_names} of an `only:` that was written: `[]` is no column, as in
    # Rails, where json_with takes an empty list for no such option and would
    # write every column.
    # @api private
    def self.json_only__render(value)
      out = json_names(value)
      out << "" if value.is_a?(Array) && out.empty?
      out
    end

    # as_json with its options read: the columns, then the methods, then
    # the associations, each association's own options taken from a Hash
    # include.
    # @api private
    def json_with(only, except, methods, include)
      out = {}
      attributes.each do |k, v|
        next unless only.empty? || only.include?(k)
        next if except.include?(k)

        out[k] = case v
                 when Time then Cast.iso8601(v)
                 when Integer, Float then v
                 # A BigDecimal as Rails writes it, a String: a JSON number
                 # would lose digits in most readers (D187).
                 when Numeric then v.to_s
                 else v
                 end
      end
      methods.each do |name|
        unless attribute_or_method?(name.to_sym)
          message = "as_json: #{model_name} has no method #{name} (methods: takes the model's argless view methods)"
          raise ArgumentError, message
        end
        value = call_view_method(name.to_sym)
        out[name] = case value
                    when Time then Cast.iso8601(value)
                    when Integer, Float then value
                    when Numeric then value.to_s
                    else value
                    end
      end
      case include
      when Hash
        include.each { |name, opts| out[name.to_s] = association_json(name.to_s, opts) }
      when Array
        include.each do |name|
          case name
          when Hash then name.each { |inner, opts| out[inner.to_s] = association_json(inner.to_s, opts) }
          else out[name.to_s] = association_json(name.to_s, nil)
          end
        end
      else
        Model.json_names(include).each { |name| out[name] = association_json(name, nil) }
      end
      out
    end

    # One included association as JSON: its record's as_json (opts, a Hash
    # of as_json's options, or nil), an Array of them, or nil.
    # @api private
    def association_json(name, opts)
      only = Array.new(0) { "" }
      except = Array.new(0) { "" }
      methods = Array.new(0) { "" }
      nested = nil
      if opts.is_a?(Hash)
        only = Model.json_only__render(opts[:only])
        except = Model.json_names(opts[:except])
        methods = Model.json_names(opts[:methods])
        nested = opts[:include]
      end
      value = read_association(name.to_sym)
      case value
      when Model then value.json_with(only, except, methods, nested)
      when Array
        list = []
        value.each { |r| list << r.json_with(only, except, methods, nested) if r.is_a?(Model) }
        list
      when nil
        unless attribute_or_method?(name.to_sym)
          message = "as_json: #{model_name} has no association #{name}"
          raise ArgumentError, message
        end
        nil
      end
    end

    # --- after_commit / after_rollback (D139), for Model.run_transaction_callbacks

    # @api private
    def action__transaction = @action__transaction

    # "Post:5": the row a transaction record wrote.
    # @api private
    def row_key__transaction = "#{base_model_name__sti}:#{@id}"

    # Takes "create" from an earlier instance of the same row, as Rails
    # moves _new_record_before_last_commit to the instance it runs on.
    # @api private
    def inherit_create__transaction(earlier)
      @action__transaction = "create" if earlier.action__transaction == "create" && @action__transaction != "destroy"
      nil
    end

    # @api private
    def entered_new__transaction = @entered_new__transaction

    # Ends this record's part in the transaction and returns what it did.
    # @api private
    def end__transaction
      action = @action__transaction
      @action__transaction = ""
      action
    end

    # After a rollback (and its after_rollback callbacks), puts the record
    # back as it was before the transaction, as Rails'
    # restore_transaction_record_state: one that was new is new again (no
    # id, its changes pending), whatever it did afterwards; a destroyed one
    # is persisted again; an updated one has its changes pending again
    # (those of its last save, when it saved more than once).
    # @api private
    def restore__transaction(action, entered_new)
      if entered_new
        @persisted = false
        @id = 0
        changes_rolled_back__dirty
      elsif action == "destroy"
        @persisted = true
      elsif action == "update"
        changes_rolled_back__dirty
      end
      nil
    end

    # @api private
    def run_callbacks__transaction(committed, action)
      run_callbacks("#{committed ? "after_commit" : "after_rollback"}:#{action}")
    end

    private

    # Enlists the record at each write, so the row's last writer is
    # known; only inside DB.transaction, whose end runs the callbacks (a
    # BEGIN sent through Connection#begin! has no such end).
    def note_write__transaction(action)
      return nil unless transactional_record__sti?
      return nil if Cybertrain::DB.outside_app_transaction?

      if @action__transaction == ""
        @action__transaction = action
        @entered_new__transaction = action == "create"
      elsif action == "destroy"
        @action__transaction = action
      end
      Model.enlist_transaction_record(self)
      nil
    end

    # The callbacks of every class from the table's model down to the
    # record's own (D164): a Guest runs User's, then Guest's.
    def run_callbacks(kind)
      names = model_names__sti
      i = 0
      while i < names.size
        list = Model.callbacks_for(names[i], kind)
        list.each { |cb| cb.call(self) } unless list.nil?
        i += 1
      end
      nil
    end

    def column?(name)
      self.class.column_names.include?(name)
    end

    # A column other than the id.
    def column_name?(name)
      name != "id" && column?(name)
    end

    # The columns a `touch:` option writes: `updated_at` (when the table
    # has it) and the named ones; none for nil or false.
    def touched_columns(method, touch, any)
      out = Array.new(0) { "" }
      return out unless any

      out << "updated_at" if column?("updated_at")
      Relation.touch_names(method, touch).each do |name|
        unless column_name?(name)
          raise ArgumentError, "#{method}: touch: #{name.inspect} is not a column of #{model_name}"
        end

        out << name unless out.include?(name)
      end
      out
    end

    def create_with_callbacks
      run_callbacks("before_create")
      insert_row
      # The after_* callbacks see the write as saved changes (Rails 5.1+).
      changes_applied__dirty
      note_write__transaction("create")
      run_callbacks("after_create")
      nil
    end

    def update_with_callbacks
      run_callbacks("before_update")
      update_row
      # `validate: false`: saved as it was cast.
      @malformed_names__cast = Model::NO_COLUMNS
      changes_applied__dirty
      note_write__transaction("update")
      run_callbacks("after_update")
      nil
    end

    def destroy_with_callbacks
      run_callbacks("before_destroy")
      destroy_dependents
      sql = "DELETE FROM #{Cybertrain::DB::Dialect.quote_ident(self.class.table_name)} WHERE #{Cybertrain::DB::Dialect.quote_ident("id")} = ?"
      binds = Cast.empty_binds
      binds << @id
      lock = locking_column__lock
      statement = statement_name__sql("Destroy")
      if lock == ""
        Cybertrain::DB.with { |c| c.execute(sql, binds, statement) }
      else
        was = lock_value__lock(lock)
        sql += " AND #{Cybertrain::DB::Dialect.quote_ident(lock)} = ?"
        binds << was
        deleted = Cybertrain::DB.with do |c|
          c.execute(sql, binds, statement)
          c.changes
        end
        stale_unless_one__lock(deleted, lock, was, "destroy")
      end
      @persisted = false
      purge_attachments__storage
      delete_rich_texts__text
      note_write__transaction("destroy")
      run_callbacks("after_destroy")
      nil
    end

    # created_at/updated_at are filled in when the table has them and the
    # record does not already carry a value (as ActiveRecord does).
    def insert_row
      now = Model.now_string
      write_attribute(:created_at, now) if column?("created_at") && read_attribute(:created_at).nil?
      write_attribute(:updated_at, now) if column?("updated_at") && read_attribute(:updated_at).nil?
      row = to_row
      kept = @kept_id__write && @id != 0
      row["id"] = @id if kept
      marks = Array.new(row.size) { "?" }
      columns = row.keys.map { |k| Cybertrain::DB::Dialect.quote_ident(k) }
      sql = "INSERT INTO #{Cybertrain::DB::Dialect.quote_ident(self.class.table_name)} (#{columns.join(", ")}) VALUES (#{marks.join(", ")})"
      binds = row.values
      # Forgotten first: MySQL's OK packet reports insert id 0 for an INSERT
      # that generates none (an id that is a default expression, not
      # AUTO_INCREMENT), and the connection would otherwise answer the id
      # of its previous INSERT, so that a later update wrote WHERE id = that
      # row's. The record then keeps 0, no id. A no-op on SQLite, where
      # every rowid INSERT sets the id.
      statement = statement_name__sql("Create")
      new_id = Cybertrain::DB.with do |c|
        c.forget_last_insert_id
        c.execute(sql, binds, statement)
        c.last_insert_id
      end
      @id = new_id unless kept
      @kept_id__write = false
      @persisted = true
      @malformed_names__cast = Model::NO_COLUMNS
      nil
    end

    # Partial updates (D161, Rails' default): only the changed columns are
    # written, and a record with no change is not written at all, so
    # neither `updated_at` nor the locking column moves. An `updated_at`
    # the record changed itself is kept, as Rails keeps it.
    # @return [Boolean] whether an UPDATE ran
    def update_row
      partial = Dirty.partial_updates
      pending = changed_names__dirty(false)
      partial = false if pending.equal?(Dirty::UNTRACKED)
      # A counter_cache column is the children's to change (Rails'
      # attr_readonly): this record's copy may be stale.
      skipped = counter_cache_columns
      if partial
        # Only the changes the UPDATE would write count: one to the id, a
        # counter_cache column or a column `select` left out moves neither
        # updated_at nor the lock.
        writable = 0
        pending.each { |k| writable += 1 unless k == "id" || skipped.include?(k) || attribute_missing?(k) }
        return false if writable == 0
      end

      # Rails keeps an updated_at the record changed itself; 0.5 (partial
      # updates off) set it to now on every save.
      write_attribute(:updated_at, Model.now_string) if column?("updated_at") && !(partial && pending.include?("updated_at"))
      # Optimistic locking (D147): the row must still hold the value this
      # record has (the loaded one, or one assigned from a form), and gets
      # it plus one.
      lock = locking_column__lock
      was = 0
      unless lock == ""
        was = lock_value__lock(lock)
        write_attribute(lock.to_sym, was + 1)
      end
      row = to_row
      # An unreadable cell is written only when its attribute was changed,
      # with partial updates off too: the reader's stand-in must not
      # replace what is stored (D188).
      unreadable = @unreadable_names__cast
      changed = partial || !unreadable.empty? ? changed_names__dirty(false) : pending
      sets = Array.new(0) { "" }
      binds = row.values
      binds.clear
      row.each do |k, v|
        next if skipped.include?(k) || attribute_missing?(k)
        next if partial && !changed.include?(k)
        next if unreadable.include?(k) && !changed.include?(k)

        sets << "#{Cybertrain::DB::Dialect.quote_ident(k)} = ?"
        binds << v
      end
      return false if sets.empty?

      sql = "UPDATE #{Cybertrain::DB::Dialect.quote_ident(self.class.table_name)} SET #{sets.join(", ")} WHERE #{Cybertrain::DB::Dialect.quote_ident("id")} = ?"
      binds << @id
      statement = statement_name__sql("Update")
      if lock == ""
        Cybertrain::DB.with { |c| c.execute(sql, binds, statement) }
      else
        sql += " AND #{Cybertrain::DB::Dialect.quote_ident(lock)} = ?"
        binds << was
        written = Cybertrain::DB.with do |c|
          c.execute(sql, binds, statement)
          c.changes
        end
        stale_unless_one__lock(written, lock, was, "update")
      end
      changed.each { |k| cell_written__cast(k) } unless unreadable.empty?
      true
    end

    # The locking column's value, which must be an Integer (Rails' error
    # otherwise).
    def lock_value__lock(lock)
      value = read_attribute(lock.to_sym)
      case value
      when Integer then value
      else
        raise "For optimistic locking, locking_column ('#{lock}') can't be nil. " \
              "Are you missing a default value or validation on '#{lock}'?"
      end
    end

    # Raises StaleObjectError unless the write matched one row, putting the
    # locking column back to `was`.
    def stale_unless_one__lock(rows, lock, was, action)
      return nil if rows == 1

      write_attribute(lock.to_sym, was)
      raise StaleObjectError.new(self, action)
    end
  end
end

require "cybertrain/model/bulk_writes"
require "cybertrain/model/sanitize"
require "cybertrain/model/secure_password"
require "cybertrain/model/typed"
require "cybertrain/stale_object_error"
require "cybertrain/dirty"

Cybertrain::DB.after_transaction { |committed| Cybertrain::Model.run_transaction_callbacks(committed) }
require "cybertrain/key"
