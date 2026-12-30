require "json"
require "cybertrain/cast"
require "cybertrain/db/base"
require "cybertrain/trace_sink"
require "cybertrain/errors"
require "cybertrain/crypto"
require "cybertrain/http/extra_faults"
require "cybertrain/logger"
require "cybertrain/validator"
require "cybertrain/model/number_input"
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

  # Raised when an attribute that {Model.attr_readonly} names is written on a
  # saved record (ActiveRecord::ReadonlyAttributeError).
  # @api public
  class ReadonlyAttributeError < StandardError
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

  # Raised by {Model#destroy} when the record has children under an
  # association with `dependent: :restrict_with_exception`
  # (ActiveRecord::DeleteRestrictionError): "Cannot delete record because of
  # dependent comments".
  # @api public
  class DeleteRestrictionError < StandardError
  end

  # Raised by {Model#save!} (and `create!`, `update!`) when a callback
  # stopped the save of a valid record: "Failed to save the record".
  # @api public
  class RecordNotSaved < StandardError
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
  # You never write a table's class by hand: `spin run gen` writes one subclass
  # per table in `db/schema.rb` into `gen/models/<singular>.rb` (attribute accessors,
  # casts, finders and the associations read off foreign keys; see {Article}
  # for the full generated surface), and `app/models/<singular>.rb` reopens it,
  # with no superclass or with Rails' `< ApplicationRecord` (the application's
  # class above its models, app/models/application_record.rb), for
  # validations, callbacks and your own methods:
  #
  #     # app/models/article.rb
  #     class Article
  #       validates :title, presence: true
  #       validates :body, presence: true, length: { minimum: 10 }
  #
  #       before_save :strip_title
  #
  #       def summary = body[0, 80]
  #
  #       private
  #
  #       def strip_title
  #         self.title = title.strip
  #       end
  #     end
  #
  # Re-run `spin run gen` after changing the schema (`cybertrain db migrate`
  # and the development server do it for you).
  #
  # Associations come from the schema's foreign keys and from
  # {.has_many} / {.has_one} / {.belongs_to} / {.has_and_belongs_to_many}
  # lines in the app/models file.
  #
  # Not available (compared with ActiveRecord): deterministic encryption, a
  # transaction around every `save` (only one that needs it opens one: a
  # model with callbacks or a counter cache, new or changed associated
  # records).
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
    # "" => the blocks of every model's `validates_each` calls, in order
    # (a :each Validator holds its block's index); each takes the record,
    # the attribute and its value.
    EACH_BLOCKS = {}
    # model name => the keys of its `validates` lines that name an app's
    # validator (`email:` for EmailValidator), written by gen.
    CUSTOM_VALIDATION_KEYS = {}
    # model name => the abstract classes above it whose rules it has too
    # ({.inherit_declarations__callbacks}), the topmost first.
    INHERITED_RULES = {}
    # What generated from_row passes to new: never written to (initialize
    # skips assign_attributes for an empty Hash), so one serves every row.
    NO_ATTRIBUTES = {}

    # Declares validations for one or more attributes, run by {#valid?}
    # (and so by {#save}) in declaration order, with Rails' default English
    # messages (`message:` replaces them).
    #
    # - `presence: true`: `"can't be blank"` when the value is blank: `nil`,
    #   `false`, a String of white space only, an empty Array or Hash. `0` is
    #   present.
    # - `length: { minimum:, maximum:, is:, in: }` (`in:` / `within:` an
    #   Integer Range): `"is too short (minimum is n characters)"`, `"is too
    #   long (maximum is m characters)"`, `"is the wrong length (should be n
    #   characters)"`. `nil` breaks each of them but a `maximum:`
    #   without `allow_nil:` and `allow_blank:`.
    # - `inclusion: { in: }` / `exclusion: { in: }` (or the list alone,
    #   `inclusion: %w[a b]`): an Array of Strings, numbers, true, false, nil,
    #   Dates or Times, or a Range of numbers, Strings, Dates or Times, open
    #   ends too; `"is not included in the list"` / `"is reserved"`.
    # - `format: { with: /re/, without: /re/ }`: the value as a String must
    #   match `with:` and must not match `without:`, else `"is invalid"`
    #   (nil is `""` there).
    # - `numericality: true | { only_integer:, greater_than:,
    #   greater_than_or_equal_to:, equal_to:, less_than:,
    #   less_than_or_equal_to:, other_than:, odd:, even:, in:, only_numeric: }`:
    #   asked of the value as it was assigned (`"12abc"` in an integer
    #   column is `"is not a number"`, not the 12 it becomes); a String is
    #   parsed as a
    #   number first (`"12"` passes, `"abc"` is `"is not a number"`, as is
    #   nil); `only_integer` takes an Integer or an integer String
    #   (`"must be an integer"`; a Float fails it, as in Rails); each failing
    #   comparison adds `"must be greater than 0"` and so on, the limit as
    #   written.
    # - `in:`, the limits of numericality and comparison, `minimum:`,
    #   `maximum:`, `is:`, `with:`, `without:` and `only_integer:` also take a
    #   Symbol, a method of the model, or in app/models a lambda (`in: ->(post)
    #   { post.states }`), called for each record.
    # - `uniqueness: true | { scope: :column, case_sensitive: false }` (`scope:`
    #   an Array of columns too):
    #   `"has already been taken"` when another row holds the value
    #   (`LOWER()` on both sides when not case-sensitive; nil is `IS NULL`),
    #   through the generated `unique_value_taken?`.
    # - On every rule: `allow_nil:` skips nil, `allow_blank:` nil and blank
    #   Strings; `on: :create | :update` runs it for a new or a persisted
    #   record only (`on: :publish` in `valid?(:publish)`), `except_on:` in
    #   the other contexts; `if:` / `unless:` name a method of the model, or an Array
    #   of them (Symbols: the generator writes the `validation_condition?`
    #   table that calls them; a name the table lacks raises ArgumentError);
    #   `message:` replaces the default: a String (with `%{value}`,
    #   `%{count}`, `%{attribute}` or `%{model}`), a Symbol, a key of
    #   `errors.messages`, or in app/models a lambda of the record and a Hash
    #   of those. Any of these inside a rule's Hash is that rule's alone.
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
    # @param args [Array<Symbol, Hash>] the attributes, associations or
    #   methods whose values the rules ask about, then the options
    # @return [nil]
    # @raise [ArgumentError] for an unknown option or a malformed value
    # @api public
    def self.validates(*args)
      custom = CUSTOM_VALIDATION_KEYS[self.name]
      add_validators__rule(Validator.build_all(args, custom.nil? ? Array.new(0) { :base } : custom))
    end

    # {.validates} with `strict: true`: a rule that fails raises
    # {StrictValidationFailed}.
    # @param args [Array<Symbol, Hash>] as {.validates} takes them
    # @return [nil]
    # @raise [ArgumentError] for an unknown option or a malformed value
    # @api public
    def self.validates!(*args)
      custom = CUSTOM_VALIDATION_KEYS[self.name]
      built = Validator.build_all(args, custom.nil? ? Array.new(0) { :base } : custom)
      built.each { |rule| rule.strict! }
      add_validators__rule(built)
    end

    # The rules of one call, at the end of the list or where the concern
    # being spliced has them; counted as a call of the model's own.
    # @api private
    def self.add_validators__rule(built)
      list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
      starts = (VALIDATES_STARTS[self.name] ||= Array.new(0) { 0 })
      if MODEL_CONCERN_AT.key?(self.name)
        at = MODEL_CONCERN_AT[self.name]
        at = list.size if at > list.size
        k = -1
        built.each do |v|
          k += 1
          list.insert(at + k, v)
        end
        # The model's own calls from this one on start further along.
        k = -1
        starts.each do |s|
          k += 1
          starts[k] = s + built.size if s >= at
        end
        MODEL_CONCERN_AT[self.name] = at + built.size
      else
        starts << list.size
        built.each { |v| list << v }
      end
      nil
    end

    # Rails' older spelling of a rule, one method for each: `validates_length_of
    # :title, :name, maximum: 40, on: :create, message: "is too long"` is
    # `validates :title, :name, length: { maximum: 40, on: :create, message:
    # "is too long" }`, and takes the same options.
    # @param args [Array<Symbol, Hash>] the attributes, then the options of
    #   the rule and of the line
    # @return [nil]
    # @raise [ArgumentError] for an unknown option or a malformed value
    # @api public
    def self.validates_presence_of(*args) = add_validators__rule(Validator.build_of(:presence, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_absence_of(*args) = add_validators__rule(Validator.build_of(:absence, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_length_of(*args) = add_validators__rule(Validator.build_of(:length, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_size_of(*args) = add_validators__rule(Validator.build_of(:length, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_inclusion_of(*args) = add_validators__rule(Validator.build_of(:inclusion, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_exclusion_of(*args) = add_validators__rule(Validator.build_of(:exclusion, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_format_of(*args) = add_validators__rule(Validator.build_of(:format, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_numericality_of(*args) = add_validators__rule(Validator.build_of(:numericality, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_comparison_of(*args) = add_validators__rule(Validator.build_of(:comparison, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_confirmation_of(*args) = add_validators__rule(Validator.build_of(:confirmation, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_acceptance_of(*args) = add_validators__rule(Validator.build_of(:acceptance, args))

    # (see .validates_presence_of)
    # @api public
    def self.validates_uniqueness_of(*args) = add_validators__rule(Validator.build_of(:uniqueness, args))

    # Written by gen/concerns.rb (`spin run gen`) around the `included`
    # body of a model concern it splices into this class:
    # until {.model_concern_insert_done}, the rules its `validates` calls
    # declare go before the model's own call number `validators_index`
    # (the count of the model's `validates` calls above the `include`
    # line), not to the end, so they run where the `include` was written;
    # its callbacks go where the `include` of `concern` ran
    # ({.note_include__callbacks}). gen writes it around the callbacks it
    # adds itself too, which do not move that place.
    # Not for application code.
    # @param validators_index [Integer]
    # @param concern [String] the included concern's name, "" for the end
    # @return [nil]
    # @api public
    def self.model_concern_insert_at(validators_index, concern = "")
      list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
      starts = (VALIDATES_STARTS[self.name] ||= Array.new(0) { 0 })
      MODEL_CONCERN_AT[self.name] = validators_index < starts.size ? starts[validators_index] : list.size
      CONCERN_CALLBACKS_AT[self.name] = concern_place__callbacks(concern)
      nil
    end

    # Ends a {.model_concern_insert_at} splice: `validates` and the
    # callback macros append again.
    # @return [nil]
    # @api public
    def self.model_concern_insert_done
      MODEL_CONCERN_AT.delete(self.name)
      CONCERN_CALLBACKS_AT.delete(self.name)
      nil
    end

    # Declares methods that validate the record by adding to {#errors}
    # themselves, run by {#valid?} after the {.validates} rules:
    # `validate :check_dates, :check_totals, on: :update, if: :published?,
    # unless: :imported?`. The generator reads the line as text (like
    # {.scope}) and writes `run_custom_validations` calling each method by
    # name; at run time this method does nothing. Symbol method names
    # defined in the model file, and `on:` / `if:` / `unless:` with
    # literal values; of a block or a lambda gen makes a method of the model.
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
    # allow_blank:, on:, except_on:, if: and unless:. In app/models gen makes
    # a method of the block (`with:` names it), where the record has the
    # model's own readers; elsewhere Spinel types it Cybertrain::Model, and
    # attributes are read through `value` or `record.read_attribute`.
    # @example
    #   validates_each :name, :surname do |record, attr, value|
    #     record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
    #   end
    # @param args [Array<Symbol, Hash>]
    # @return [nil]
    # @raise [ArgumentError] without a block or for an unknown option
    # @api public
    def self.validates_each(*args, &block)
      if block.nil?
        built = Validator.build_each(args, -1)
        return insert_each__rule(built) if built[0].each_named?

        raise ArgumentError, "validates_each takes a block"
      end

      # One list for every model: a block's index is its place in it, so an
      # STI subclass's blocks (D164) are found from any record.
      blocks = (EACH_BLOCKS[""] ||= [])
      built = Validator.build_each(args, blocks.size)
      blocks << block
      insert_each__rule(built)
    end

    # The rules of a validates_each call: not counted as a `validates` call.
    # @api private
    def self.insert_each__rule(built)
      list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
      if MODEL_CONCERN_AT.key?(self.name)
        at = MODEL_CONCERN_AT[self.name]
        at = list.size if at > list.size
        k = -1
        built.each do |v|
          k += 1
          list.insert(at + k, v)
        end
        starts = (VALIDATES_STARTS[self.name] ||= Array.new(0) { 0 })
        k = -1
        starts.each do |s|
          k += 1
          starts[k] = s + built.size if s >= at
        end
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
    # The lambda (`->`, `lambda` or `proc`, on one or several lines) takes
    # positional, keyword, splat and `**options` parameters, each with a name.
    # Its body reads the class's constants, and a scope whose body answers nil
    # is the relation it was called on: `scope :by, ->(name) { where(name:
    # name) if name }`. The generator stops at an object in the lambda's
    # place, at a block after it, at a body that calls a method of the class
    # that is no scope, and at a scope named like a column, a query method
    # (`where`, `count`, `first`, ...) or another scope of the model.
    # @example
    #   scope :published, -> { where(published: true) }
    #   scope :since, ->(time) { where("created_at > ?", time) }
    # @param name [Symbol] the scope's name
    # @param body [Proc] the lambda (never called)
    # @return [nil]
    # @api public
    def self.scope(name, body) = nil

    # Cleans the values of attributes: the lambda gets each value written
    # (typed as the attribute's) and answers what is kept, and `where` and
    # `find_by` clean theirs the same way. nil is not given to it unless
    # `apply_to_nil:` is true. `with:` also takes a method (`method(:tidy)`)
    # and an object with a `call`. `spin run gen` reads the line; at run time
    # it does nothing.
    # @example
    #   normalizes :email, with: ->(email) { email.strip.downcase }
    # @param names [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.normalizes(*names, with:, apply_to_nil: false) = nil

    # Declares a typed attribute that is no column, or a default for one that
    # is: a lambda's is asked for each record, with the class as `self`.
    # Without a type (and with `:json`) it holds any value as it is given.
    # `spin run gen` reads the line; at run time it does nothing.
    # @example
    #   attribute :remember, :boolean, default: false
    #   attribute :starts_on, default: -> { Date.current }
    # @param name [Symbol]
    # @param type [Symbol, nil] :string, :integer, :float, :decimal, :boolean,
    #   :date, :datetime, :json (Rails' :text, :big_integer, :immutable_string
    #   and :binary are read as well)
    # @return [nil]
    # @api public
    def self.attribute(name, type = nil, default: nil) = nil

    # Reads and writes keys of a json column as attributes. `prefix:` and
    # `suffix:` (true for the column's name) add to the methods' names. `spin
    # run gen` reads the line; at run time it does nothing.
    # @example
    #   store_accessor :settings, :theme, :locale
    # @param store [Symbol] the json column
    # @param keys [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.store_accessor(store, *keys, prefix: nil, suffix: nil) = nil

    # Another name for an attribute: its reader, writer, `subject?` and dirty
    # methods, and in `where`, `order`, `pluck`, `find_by`, `update_all` and
    # the other query methods. `spin run gen` reads the line; at run time it
    # does nothing.
    # @example
    #   alias_attribute :subject, :title
    # @param new_name [Symbol]
    # @param old_name [Symbol] a column or an `attribute`
    # @return [nil]
    # @api public
    def self.alias_attribute(new_name, old_name) = nil

    # Attributes that are set when a record is created and never after:
    # writing one of a saved record raises ReadonlyAttributeError, as in a
    # Rails application with the defaults of 7.1 and later. `update_all`
    # writes them. `spin run gen` reads the line; at run time it does nothing.
    # @example
    #   attr_readonly :account_id
    # @param names [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.attr_readonly(*names) = nil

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
    # children's column; inferred `post_id`), `primary_key:` (this table's
    # column that the key holds the value of, `id` without it) and
    # `dependent:` -- `:destroy`
    # (each child is loaded and destroyed, so its callbacks and its own
    # `dependent:` run), `:delete_all` (one DELETE) or `:nullify` (one
    # UPDATE setting the key to NULL; the column must be nullable), applied
    # by {#destroy} before its DELETE in the same transaction, at the place
    # of this line among the {.before_destroy} callbacks. While there
    # is a child, `:restrict_with_error` keeps the record ({#destroy}
    # answers false, with an error on the base) and
    # `:restrict_with_exception` raises {DeleteRestrictionError}. Without
    # `dependent:` the database's foreign key decides (`on_delete:` in the
    # schema). A model, column or option that does not exist stops the
    # generator with the file and line. An option written with Rails' own
    # default (`strict_loading: false`) or nil says nothing.
    #
    # A record holds what is built on the association or added to it while
    # one of the two is unsaved: `post.comments.build(body: "x")` is in
    # `post.comments` after the rows, and `post.save` saves it after the
    # post, in one transaction; a child that is not valid makes the post
    # invalid ("Comments is invalid"). A child that was saved before and
    # changed is saved with the post only with `autosave: true`, which also
    # destroys those that {#mark_for_destruction} marked. `autosave: false`
    # saves none. `validate: false` leaves the children out of the post's
    # {#valid?}; one that does not save still stops its save.
    #
    # `post.comments << comment`, `create`, `post.comments = [...]` and
    # `comment_ids = [...]` save at once when the post is saved. `delete`,
    # `clear`, `delete_all` and `=` take rows off the post by `dependent:`
    # (without it they set the key to NULL) and `destroy` and `destroy_all`
    # destroy them. All of these reach only the rows that the scope shows.
    #
    # The children hold their owner: `post.comments.first.post` is the post
    # itself, without a query, also after `includes`, `build`, `create` and
    # `<<`. The {.belongs_to} that leads back is found as Rails finds it:
    # by this model's name (or `as:`) and the same key, when neither line
    # has a `foreign_key:` and the belongs_to no scope. `inverse_of:` names
    # it otherwise, and `inverse_of: false` turns it off.
    #
    # A lambda after the name is the scope of the association, a query on the
    # children: `has_many :latest, -> { order(id: :desc) }, class_name:
    # "Comment"`. The reader has it, and so have `includes`, `joins` (its
    # conditions), `dependent:` and `latest_ids`; `build` and `create` start
    # with the values of its `where`. It may take this record
    # (`->(post) { where("stars >= ?", post.least) }`): `includes` then
    # sends one query for each record, and `joins` raises. So does
    # `includes` of a scope with a `limit`, which would be one for all the
    # records together. `group` is not read; write `distinct`. The scope
    # stands beside this record's key; `unscope(where: :post_id)` takes the
    # key off for the reader, and `includes` still loads by it.
    #
    # `through:` names another association of this model (a has_many,
    # has_one or belongs_to) and reads the records an association of that
    # model leads to: `has_many :tags, through: :taggings` reads each
    # Tagging's `tag` (or `tags`; `source:` names it otherwise) as one
    # Relation over Tag, joined with `taggings`: `order(taggings: { id:
    # :desc })` and `where(taggings: { ... })` work on it, and as in Rails a
    # tag comes once for each tagging (`post.tags.distinct` has each once).
    # `joins(:taggings, :tags)` joins the taggings twice, the second time
    # under an alias; the other order raises.
    # The scopes of the associations on the way hold too. Either may be a
    # through itself; `source_type: "Post"` picks the model of a polymorphic
    # source. A through of a has_many of join records is written as any
    # has_many, but that `delete`, `destroy_all` and the others remove the
    # join records and never a tag; any other through is only read, and
    # writing it raises. It takes no `foreign_key:`, no `counter_cache:`
    # (that goes on the {.belongs_to}) and of `dependent:` only the
    # `:restrict_with_` ones.
    # @example
    #   has_many :comments, dependent: :destroy
    #   has_many :drafts, class_name: "Post", foreign_key: :author_id
    #   has_many :tags, through: :taggings
    #   has_many :labels, through: :taggings, source: :tag
    #   has_many :comments, as: :commentable
    #   has_many :edited_posts, class_name: "Post", inverse_of: :editor
    #   has_many :invoices, dependent: :restrict_with_error
    #   has_many :latest_comments, -> { order(id: :desc) }, class_name: "Comment"
    # @param name [Symbol] the reader's name
    # @param scope [Proc, nil] a lambda with a query on the children
    # @param dependent [Symbol, nil] `:destroy`, `:delete_all`, `:nullify`,
    #   `:restrict_with_error` or `:restrict_with_exception`
    # @param class_name [String, Symbol, nil] the children's model
    # @param foreign_key [Symbol, String, nil] the children's key column
    #   (inferred; with `inverse_of:`, that association's)
    # @param primary_key [Symbol, String, nil] the column of this table that
    #   the key holds the value of
    # @param through [Symbol, nil] the association of this model that leads
    #   to the records
    # @param source [Symbol, nil] the association of the model between that
    #   reads them, with `through:`
    # @param source_type [String, nil] the model they are of, when that is a
    #   polymorphic {.belongs_to}
    # @param as [Symbol, nil] the children's polymorphic {.belongs_to}
    # @param foreign_type [Symbol, String, nil] with `as:`, their type column
    #   (inferred `<as>_type`)
    # @param inverse_of [Symbol, String, false, nil] the {.belongs_to} of the
    #   children that is given this record
    # @param autosave [Boolean, nil] true saves changed children with the
    #   record as new ones, false saves neither; new ones only without it
    # @param validate [Boolean] whether the record is invalid with a child it
    #   would save
    # @return [nil]
    # @api public
    def self.has_many(name, scope = nil, dependent: nil, class_name: nil, foreign_key: nil, primary_key: nil,
                      through: nil, source: nil, source_type: nil, as: nil, foreign_type: nil, inverse_of: nil,
                      validate: true, autosave: false, strict_loading: false, index_errors: false,
                      disable_joins: false, counter_cache: false)
      dependent_line__assoc(name) unless dependent.nil?
      association_line__assoc(name, :many)
      nil
    end

    # Declares that the records of this model and of another go together many
    # to many, by a table of the two ids: `has_and_belongs_to_many :tags`
    # reads the tags whose id stands beside this record's in `posts_tags`,
    # the names of both tables in alphabetical order. The join table needs no
    # model and no id column (`create_table :posts_tags, id: false`); the
    # other model may have the line too, or not. Read as text by the
    # generator, like {.has_many}: alone on its line, literal options only.
    #
    # `post.tags` is a Relation over Tag, joined with the table, so a tag
    # that stands there twice comes twice. `post.tags << tag`, `create`,
    # `delete`, `clear`, `post.tags = [...]` and `post.tag_ids = [...]` write
    # its rows and never delete a tag; those of a new record are written when
    # it is saved, and {#destroy} deletes the rows of the record first.
    # Such a row has no validation and no callback, and only its created_at
    # and updated_at are filled in: for more, give the table an id and a model
    # and write `has_many :tags, through: :taggings`.
    # @example
    #   has_and_belongs_to_many :tags
    #   has_and_belongs_to_many :shown_tags, -> { where(hidden: false) }, class_name: "Tag"
    #   has_and_belongs_to_many :friends, class_name: "User", join_table: :friendships,
    #                                     association_foreign_key: :friend_id
    # @param name [Symbol] the reader's name
    # @param scope [Proc, nil] a lambda with a query on the other model, as
    #   {.has_many}'s
    # @param class_name [String, Symbol, nil] the other model (inferred `Tag`)
    # @param join_table [Symbol, String, nil] the table of the ids
    # @param foreign_key [Symbol, String, nil] its column for this record's id
    #   (inferred `<singular of this table>_id`)
    # @param association_foreign_key [Symbol, String, nil] its column for the
    #   other's (inferred `tag_id`)
    # @param autosave [Boolean, nil] as {.has_many}'s
    # @param validate [Boolean] as {.has_many}'s
    # @return [nil]
    # @api public
    def self.has_and_belongs_to_many(name, scope = nil, class_name: nil, join_table: nil, foreign_key: nil,
                                     association_foreign_key: nil, validate: true, autosave: false,
                                     strict_loading: false)
      association_line__assoc(name, :many)
      nil
    end

    # Declares that each record has at most one child: `has_one :profile`
    # reads `Profile.find_by(user_id: id)` (nil when there is none). Read as
    # text by the generator, like {.has_many}: alone on its line, literal
    # options only, the same options; a
    # has_one on a foreign key replaces the has_many the key would give.
    # The two records hold each other (`inverse_of:`, as {.has_many}'s):
    # `user.profile.user` is the user itself, and `profile.user.profile` the
    # profile.
    #
    # `user.profile = profile` saves the profile at once when the user is
    # saved, and the one before goes by `dependent:` (without it its key
    # becomes NULL); one that does not save raises {RecordNotSaved} and
    # leaves the one before. nil takes it off. `user.build_profile(bio: "x")`
    # answers a new one that `user.save` saves, `user.create_profile` (and
    # `create_profile!`) a saved one; `user.reload_profile` reads it again
    # and `user.reset_profile` forgets it. A new user saves its profile after
    # itself, and is invalid with one that is ("Profile is invalid"). Of a
    # has_one with `through:` there are only the reader, `reload_` and
    # `reset_`.
    # @example
    #   has_one :profile, dependent: :destroy
    #   has_one :last_comment, -> { order(id: :desc) }, class_name: "Comment"
    # @param name [Symbol] the reader's name
    # @param scope [Proc, nil] a lambda with a query, as {.has_many}'s; the
    #   first record of its order is the child
    # @param dependent [Symbol, nil] `:destroy`, `:delete`, `:nullify`,
    #   `:restrict_with_error` or `:restrict_with_exception`
    # @param class_name [String, Symbol, nil] the child's model (inferred
    #   `Profile`)
    # @param foreign_key [Symbol, String, nil] the child's key column
    #   (inferred `<singular of this table>_id`)
    # @param primary_key [Symbol, String, nil] as {.has_many}'s
    # @param foreign_type [Symbol, String, nil] as {.has_many}'s
    # @param inverse_of [Symbol, String, false, nil] as {.has_many}'s
    # @param as [Symbol, nil] the child's polymorphic {.belongs_to}, as
    #   {.has_many}'s
    # @param through [Symbol, nil] reads the one record an association of
    #   this model leads to (D152), as {.has_many}'s through:
    # @param source [Symbol, nil] that association's name, with through:
    # @param source_type [String, nil] as {.has_many}'s
    # @param autosave [Boolean, nil] as {.has_many}'s
    # @param validate [Boolean] true validates a changed child too
    # @return [nil]
    # @api public
    def self.has_one(name, scope = nil, dependent: nil, class_name: nil, foreign_key: nil, primary_key: nil,
                     through: nil, source: nil, source_type: nil, as: nil, foreign_type: nil, inverse_of: nil,
                     validate: false, autosave: false, strict_loading: false, disable_joins: false, touch: false,
                     required: false)
      dependent_line__assoc(name) unless dependent.nil?
      association_line__assoc(name, :one)
      nil
    end

    # Declares the parent a record points to: `belongs_to :author` reads
    # `Author.find_by(id: author_id)` and keeps it until `author_id`
    # changes or {#reload}. Read as text by the generator, like {.has_many}:
    # alone on its line, literal options only.
    #
    # `record.author = author` (also `new(author: author)`) stores the
    # author's id in `author_id` and keeps the record; nil clears the key,
    # and another model's record raises ArgumentError. An unsaved author
    # leaves the key nil until this record's {#save}, which saves the author
    # first, in the same transaction; one that is not valid makes this
    # record invalid ("Author is invalid"). A saved and changed author is
    # saved with this record only with `autosave: true`.
    # `record.build_author(name: "x")`, `create_author` and `create_author!`
    # make one and assign it, `reload_author` reads it again and
    # `reset_author` forgets it.
    #
    # Unless `optional: true`, the record is invalid while the key is nil
    # or 0 ("can't be blank" on `author_id`; {.validates_foreign_key}). With
    # a scope it is also when the scope shows no parent for a key that
    # changed ("must exist").
    # `counter_cache: true` keeps the parent's `<children>_count` column
    # (`posts.comments_count`, or `<has_many name>_count` when the parent
    # declares one over this key) in step: +1 after create, -1 after
    # destroy (from the key the row holds, read inside destroy's
    # transaction), and a move to another parent counted on both sides; the
    # update and both counts run in one transaction. The parent this record
    # holds shows the new count too, before the after_ callbacks run and
    # with nothing to save; a rollback leaves it there ({#reload} reads the
    # row's), as in Rails. The column must exist;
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
    # `class_name:`, `primary_key:` or `counter_cache:` with it
    # (docs/design.md D94); `foreign_type:` and `foreign_key:` name columns
    # of other names.
    #
    # `default:` is a lambda with the record as `self`, whose value the
    # record gets before each validation while its parent is nil, at the
    # place of this line among the {.before_validation} callbacks.
    # `dependent:` removes the parent after this record's own DELETE, at the
    # place of this line among the {.after_destroy} ones:
    # `:destroy` with its callbacks (one that keeps it keeps this record
    # too), `:delete` without.
    # @example
    #   belongs_to :post, counter_cache: true
    #   belongs_to :author, class_name: "User", optional: true
    #   belongs_to :commentable, polymorphic: true
    #   belongs_to :creator, class_name: "User", default: -> { Current.user }
    # @param name [Symbol] the reader's and the writer's name
    # @param scope [Proc, nil] a lambda with a query, as {.has_many}'s: a
    #   parent outside it is nil; not with `polymorphic: true`
    # @param class_name [String, Symbol, nil] the parent's model (inferred
    #   from the name)
    # @param foreign_key [Symbol, String, nil] this table's key column
    #   (inferred `<name>_id`)
    # @param primary_key [Symbol, String, nil] the parent's column that the
    #   key holds the value of (`id` without it)
    # @param foreign_type [Symbol, String, nil] with `polymorphic: true`, the
    #   type column (inferred `<name>_type`)
    # @param inverse_of [Symbol, String, false, nil] the parent's {.has_one}
    #   or {.has_many} that is given this record: a new one is then saved
    #   with the parent too
    # @param autosave [Boolean, nil] true saves a changed parent with the
    #   record, false not even a new one
    # @param validate [Boolean] true validates a saved parent too
    # @param default [Proc, nil] what the record belongs to when nothing says
    # @param dependent [Symbol, nil] `:destroy` or `:delete`
    # @param required [Boolean] the opposite of `optional:`
    # @param optional [Boolean] skip the foreign key validation
    # @param counter_cache [Boolean] count the children on the parent
    # @param polymorphic [Boolean] the parent's model is in `<name>_type`
    # @param touch [Boolean, Symbol] {#touch} the parent (the object this
    #   record holds, or one read) after this record is saved, destroyed or
    #   touched (a Symbol: that column of the parent as well); not with
    #   `polymorphic: true` (docs/design.md D146)
    # @return [nil]
    # @api public
    def self.belongs_to(name, scope = nil, class_name: nil, foreign_key: nil, primary_key: nil, optional: false,
                        required: true, default: nil, dependent: nil, counter_cache: false, polymorphic: false,
                        foreign_type: nil, touch: false, inverse_of: nil, validate: false,
                        autosave: false, strict_loading: false)
      dependent_parent_line__assoc(name) unless dependent.nil?
      default_line__assoc(name) unless default.nil?
      association_line__assoc(name, :parent)
      nil
    end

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
    def self.delegated_type(name, types:, dependent: nil, optional: false)
      dependent_parent_line__assoc(name) unless dependent.nil?
      association_line__assoc(name, :parent)
      nil
    end

    # The callbacks an association line stands for, at its place among the
    # model's own as in Rails: the `dependent:` of a has_many or has_one
    # before the DELETE, a belongs_to's after it, its `default:` before the
    # validation. The generated model has what each does, by name.
    # @api private
    def self.dependent_line__assoc(name)
      assoc = Key.string_of(name)
      framework_line__callbacks(:destroy, :before, proc { |record| record.run_dependent__assoc(assoc) }, true)
    end

    # @api private
    def self.dependent_parent_line__assoc(name)
      assoc = Key.string_of(name)
      framework_line__callbacks(:destroy, :after, proc { |record| record.run_dependent_parent__assoc(assoc) }, false)
    end

    # @api private
    def self.default_line__assoc(name)
      assoc = Key.string_of(name)
      framework_line__callbacks(:validation, :before, proc { |record| record.run_default__assoc(assoc) }, false)
    end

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

    # Rails' line of ApplicationRecord, the class above every model:
    # `spin run gen` reads it. Its methods are inherited, and what it
    # declares (scopes, validations, callbacks, `include` of a concern) holds
    # for each model below it.
    # @example
    #   class ApplicationRecord < ActiveRecord::Base
    #     primary_abstract_class
    #   end
    # @return [nil]
    # @api public
    def self.primary_abstract_class = nil

    # Rails' `self.abstract_class = true`, for a class of app/models that has
    # no table and that models inherit from; read by `spin run gen`.
    # @param abstract [Boolean]
    # @return [nil]
    # @api public
    def self.abstract_class=(abstract)
      nil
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
    # line from the model file, so it does nothing at run time. nil turns the
    # locking by a `lock_version` column off.
    # @param name [Symbol, String, nil]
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
    # model (D151), so it does nothing at run time. The association then
    # saves as with `autosave: true`. A has_many or has_one only; `reject_if:` takes only `:all_blank`.
    # @param names [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.accepts_nested_attributes_for(*names, allow_destroy: false, reject_if: :none, update_only: false)
      nil
    end

    # The ids `tag_ids=` takes (D152), as Rails reads them: an Integer or a
    # String, or an Array of them; nil and blank ones (the hidden ""
    # collection_check_boxes sends) are dropped. What is no number is 0, the
    # id of no record, so that it is not found.
    # @api private
    def self.collection_ids(value)
      out = Array.new(0) { 0 }
      given = value.is_a?(Array) ? value : [value]
      given.each do |v|
        case v
        when nil, false then next
        when Integer then out << v
        when String then out << v.strip.to_i unless v.strip.empty?
        else out << 0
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
    # `validate: true` or `validate: { allow_nil: true }`. The labels and the
    # options are literals, or constants of the class, of its concerns or of
    # another model (`Device::IOS`), with `.freeze`, `.map`, `.index_by` or
    # `.index_with` and `&:itself`, `&:to_s` or `&:to_sym` after them. The
    # form before Rails 8, `enum role: [...], _prefix: true`, is read too. At
    # run time this method does nothing; it exists so the model file loads.
    # @example
    #   enum :role, %i[member administrator bot], default: :member
    #   enum :status, { draft: 0, published: 5 }, prefix: true
    #   enum :kind, %w[note link].index_by(&:itself)
    #   enum :state, open: 0, shut: 1
    # @param name [Symbol] the integer, string or text column
    # @param values [Array<Symbol, String>, Hash{Symbol => Integer, String}]
    # @return [nil]
    # @api public
    def self.enum(name = nil, values = nil, **options) = nil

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
      framework_line__callbacks(:create, :before, proc { |record| record.fill_secure_token(name, length) }, true)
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
      return SECURE_TOKEN_LENGTHS[key] if SECURE_TOKEN_LENGTHS.key?(key)

      above = INHERITED_RULES[model_name]
      unless above.nil?
        above.each do |name|
          key = "#{name}:#{attribute}"
          return SECURE_TOKEN_LENGTHS[key] if SECURE_TOKEN_LENGTHS.key?(key)
        end
      end
      MINIMUM_TOKEN_LENGTH
    end

    # The Thread.current key of the TransactionLog of this thread's open
    # transaction, for its end and the after_commit / after_rollback callbacks.
    TRANSACTION_LOG_KEY = :cybertrain_transaction_log

    # nil when nothing was written.
    def self.log__transaction = Thread.current[TRANSACTION_LOG_KEY]

    def self.log_made__transaction
      log = Model.log__transaction
      return log unless log.nil?

      made = TransactionLog.new
      Thread.current[TRANSACTION_LOG_KEY] = made
      made
    end

    # The DB.after_savepoint_rollback hook: what was written since the
    # savepoint `serial` is undone. Its records end as those of a rolled
    # back transaction do, but that one written before it too stays what it
    # was then, as Rails has it.
    # @api private
    def self.undo_savepoint__transaction(serial)
      log = Model.log__transaction
      return nil if log.nil?

      log.log_targets.each { |target| target.undo_target(serial) }
      undone = log.split_log(serial)
      begin
        Model.end_records__transaction(undone.log_records, undone.log_befores, false)
      ensure
        log.undo_plain(serial)
      end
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
      log = Model.log__transaction
      return nil if log.nil?

      Thread.current[TRANSACTION_LOG_KEY] = nil
      log.log_targets.each do |target|
        target.undo_target(0) unless committed
        target.commit_target
      end
      begin
        Model.end_records__transaction(log.log_records, Array.new(log.log_records.size) { "" }, committed)
      ensure
        log.undo_plain(0) unless committed
      end
    end

    # `befores` are what the record of each write had done before it in a
    # transaction that goes on, "" for nothing.
    def self.end_records__transaction(list, befores, committed)
      chosen = Model.chosen_records__transaction(list)
      records = Model.unique_records__transaction(list)
      runs = records.map { |record| list[chosen[record.row_key__transaction]].object_id == record.object_id }
      kept = Array.new(0) { "" }
      seen = {}
      i = -1
      list.each do |record|
        i += 1
        kept << befores[i] unless seen.key?(record.object_id)
        seen[record.object_id] = true
      end
      entered_new = records.map { |record| record.entered_new__transaction }
      actions = records.map { |record| record.end__transaction }
      i = -1
      records.each do |record|
        i += 1
        record.settle__transaction(committed) if kept[i] == ""
      end
      begin
        i = -1
        records.each do |record|
          i += 1
          record.run_callbacks__transaction(committed, actions[i]) if runs[i]
        end
      ensure
        i = -1
        records.each do |record|
          i += 1
          record.restore__transaction(actions[i], entered_new[i], kept[i])
        end unless committed
      end
      nil
    end

    # "Post:5" => the index in list of the record that runs the row's
    # callbacks. The list has a record once per write: the row's last writer
    # is the candidate, unless it would replace one that destroyed the row.
    # @api private
    def self.chosen_records__transaction(list)
      chosen = {}
      i = -1
      list.each do |record|
        i += 1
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
      chosen
    end

    # @api private
    def self.unique_records__transaction(list)
      seen = {}
      records = Array.new(0) { Model.new }
      list.each do |record|
        next if seen.key?(record.object_id)

        seen[record.object_id] = true
        records << record
      end
      records
    end

    # The DB.before_commit hook: the before_commit callbacks of the records
    # the transaction wrote so far, on the instances after_commit runs on.
    # Costs a program that declares none a look at an empty Hash.
    # @api private
    def self.run_before_commit_callbacks__transaction
      return nil if BEFORE_COMMIT_MODELS.empty?

      log = Model.log__transaction
      return nil if log.nil?

      # A callback that saves adds to the list.
      written = log.log_records.dup
      chosen = Model.chosen_records__transaction(written)
      Model.unique_records__transaction(written).each do |record|
        row = record.row_key__transaction
        record.run_before_commit__transaction if written[chosen[row]].object_id == record.object_id
      end
      nil
    end

    def self.validators_for(model_name)
      own = VALIDATORS[model_name]
      own = Array.new(0) { Validator.new(:base, :presence) } if own.nil?
      above = INHERITED_RULES[model_name]
      return own if above.nil?

      list = Array.new(0) { Validator.new(:base, :presence) }
      above.each do |name|
        rules = VALIDATORS[name]
        rules.each { |v| list << v } unless rules.nil?
      end
      own.each { |v| list << v }
      list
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
    # Whether this record's writes are noted for the end of their
    # transaction: its classes declare callbacks (D139).
    # @api private
    def transactional_record__sti? = Model.table__callbacks(model_names__sti).transactional_callbacks?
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
    # new_record?, destroyed?, to_param and errors:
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
    # Declared associations (has_many / has_one / belongs_to): what the
    # `dependent:` or `default:` of the one called name does
    # (dependent_line__assoc), the caches {#reload} clears, and counter_cache.
    # counter_cache_created / _destroyed / _was / _moved have no stub: only
    # the generated callback blocks call them, and a block's record is typed
    # Cybertrain::Model, so a stub here would be the method they call.
    def destroy_dependents__assoc(name) = nil
    def destroy_parent_of__assoc(name) = nil
    def assign_default__assoc(name) = nil
    def reset_association_caches = nil
    # Validations (docs/design.md D48): the generated model answers uniqueness
    # with a query, if: / unless: through a `case` over the names the model
    # file gives, and `validate :method` lines by calling each method. A
    # hand-written model has no uniqueness conflicts, every condition true
    # and no custom validations.
    def unique_value_taken?(attr, value, scope_attr, scope_value, exclude_id, case_sensitive) = false
    def validation_condition?(name) = true
    def run_custom_validations(context) = nil
    # The value of a rule's option that names a method of the record
    # (`inclusion: { in: :states }`); gen's answers for the names that are no
    # attribute, those it made of lambdas among them.
    # @api private
    def validation_value__rule(name) = read_attribute(name)
    # What a rule validates, the value of the record's public method of that
    # name; gen's answers for the names read_attribute has not
    # (Gen::ValidatedRead).
    # @api private
    def validated_value__rule(name) = read_attribute(name)
    # What a uniqueness rule compares its scope `name` with: a column's own
    # value, whatever a reader of the model answers, or an association's
    # record, which where takes for its key.
    # @api private
    def scope_value__rule(name)
      value = read_attribute(name)
      return value if !value.nil? || column?(Key.string_of(name))

      validated_value__rule(name)
    end
    # Whether a rule takes that value for blank, and its length; gen's
    # answer for an attachment and a rich text.
    # @api private
    def validated_blank__rule?(name, value) = Validator.blank?(value)
    # @api private
    def validated_size__rule(name, value) = Validator.length_of(value)
    # The records of the has_one associations that this validation has read.
    # @api private
    def keeps_value__rule?(name) = @kept_values__rule.nil? ? false : @kept_values__rule.key?(name)
    # @api private
    def kept_value__rule(name) = @kept_values__rule.nil? ? nil : @kept_values__rule[name]
    # @api private
    def keep_value__rule(name, value)
      kept = @kept_values__rule
      kept = { base: [nil, 0, "", true][0] } if kept.nil?
      kept[name] = value
      @kept_values__rule = kept
      value
    end
    # The text a message: lambda gives, through the method gen made of it.
    # @api private
    def validation_message__rule(name, data) = ""
    # Calls the method gen made of a validates_each block.
    # @api private
    def run_each__rule(name, attr, value) = nil
    # unique_value_taken? for a `scope:` of several columns; written by gen
    # for a model that has one.
    # @api private
    def unique_in_scopes__rule?(attr, value, scopes, exclude_id, case_sensitive)
      raise ArgumentError, "uniqueness of #{attr}: scope: has several columns (#{scopes.join(", ")}), and #{model_name} " \
                           "has no method for them: write the rule in its file in app/models and run spin run gen"
    end
    # The context an associated record is validated in: the one given to
    # valid?, but not :create or :update, which are the record's own (Rails).
    # @api private
    def associated_context__rule(context) = context == :create || context == :update ? nil : context
    # The hooks gen writes for has_one_attached / has_many_attached
    # (cybertrain/storage, D166): the files assigned before a save are
    # attached after it, a destroy purges the record's files, and
    # url_for / image_tag of an attachment answer its path.
    # @api private
    def save_attachments__storage = nil
    # @api private
    def upload_attachments__storage = nil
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
    # The end of a transaction this record was saved in: what the save
    # wrote besides the row (attachments, rich texts; for associations
    # AssociationTarget) is to be written again after a rollback.
    # @api private
    def settle_attachments__storage(committed) = nil
    # @api private
    def settle_rich_texts__text(committed) = nil
    # What gen writes for a has_many :through that is written (D152): the row
    # between this record and the one with the id.
    # @api private
    def collection_add__assoc(name, id)
      raise ArgumentError, "#{model_name} has no association #{name} to add to"
    end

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
      # The id a new record was given, which a rollback leaves it.
      @kept_id__write = 0
      @destroyed__record = false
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
      @enlists__transaction = false
      # Whether destroy is running, and the key by which the destroy of
      # another record took this one with it ("" for none).
      @destroying__callbacks = false
      @destroyed_by__assoc = ""
      # Associations (cybertrain/model/association_writes.rb): whether this
      # record or one it belongs with was given and is to be saved with the
      # other; and what is held for that, nil until there is something.
      @linked__assoc = false
      @state__assoc = nil
      # The columns whose last assigned value was malformed, and those whose
      # stored cell could not be read (D188).
      @malformed_names__cast = Model::NO_COLUMNS
      @malformed_rejected__cast = false
      # What numbers were assigned as, where that is not what they became.
      @number_inputs__cast = NumberInput::NONE
      @validation_context = nil
      @kept_values__rule = nil
      @unreadable_names__cast = Model::NO_COLUMNS
    end

    # Whether the belongs_to over `_key` has a scope and shows no parent for
    # a key that is not saved yet; of a model with one, the generated class's.
    # @api private
    def parent_hidden__assoc?(_key) = false

    # What a transaction notes of a destroy that found no row: another
    # deleted it, so no after_commit runs, as in Rails.
    ROW_GONE = "gone"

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

    # What the generated writers of an attr_readonly attribute call first.
    # @api private
    def check_readonly__attribute(name)
      raise ReadonlyAttributeError, "#{name} is marked as readonly" if @persisted
    end

    # Gives a new record the defaults that `attribute` lines have for
    # columns, written over by the generated class.
    # @api private
    def assign_defaults__attribute = nil

    # Gives the `attribute` declarations without a column their defaults
    # back, which is what `reload` does to them. A model with one overrides
    # this.
    # @api private
    def reset_attributes__attribute = nil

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
      # restore_attributes and restore_x!.
      unless malformed || @number_inputs__cast.empty?
        @number_inputs__cast = @number_inputs__cast.reject { |x| x.input_attr.to_s == column }
      end
      return nil if !malformed && @malformed_names__cast.empty?

      kept = Array.new(0) { "" }
      @malformed_names__cast.each { |c| kept << c unless c == column }
      kept << column if malformed
      @malformed_names__cast = kept
      nil
    end

    # The generated write_attribute's call after it wrote a numeric
    # attribute that has a numericality rule: remembers `value` where it is
    # not the number it was cast to, or is to be rounded to the column's
    # `scale` before it is compared.
    # @api private
    def number_input__cast(attr, value, cast, scale = -1)
      same = case value
             when nil, false then true
             when Integer then cast.is_a?(Integer) && value == cast
             when Float then cast.is_a?(Float) && value == cast && scale < 0
             else false
             end
      return nil if same && @number_inputs__cast.empty?

      kept = @number_inputs__cast.reject { |x| x.input_attr == attr }
      kept << NumberInput.new(attr, value, cast, scale) unless same
      @number_inputs__cast = kept
      nil
    end

    # What numericality asks about, Rails' `<attr>_before_type_cast`: the
    # value `attr` was assigned while it is still what that became, else
    # `value`, the attribute's own.
    # @api private
    def number_given__cast(attr, value)
      @number_inputs__cast.each { |x| return x.input_value if x.input_attr == attr && x.input_cast == value }
      value
    end

    # The scale that value is rounded to before it is compared, -1 for none.
    # @api private
    def number_scale__cast(attr, value)
      @number_inputs__cast.each { |x| return x.input_scale if x.input_attr == attr && x.input_cast == value }
      -1
    end

    # Whether the attribute holds what a value that is no number was cast to.
    # @api private
    def number_unread__cast?(attr, value)
      @number_inputs__cast.any? { |x| x.input_attr == attr && x.input_cast == value && x.unread? }
    end

    # What the generated clear_changes_information calls: the values are as
    # good as read from the database.
    # @api private
    def number_inputs_cleared__cast
      @number_inputs__cast = NumberInput::NONE
      nil
    end

    # `record.dup` is a new record with this one's values, as in Rails: it
    # has no id, errors, timestamps, associations or attachments, its
    # locking column starts again, and `save` inserts it. A saved record's
    # copy is given the values, not what they were assigned as.
    #
    # after_initialize runs before the copy is a new record and before its
    # timestamps go, which Rails' callbacks can see too.
    # @api private
    def initialize_dup(other)
      super
      if @persisted
        @number_inputs__cast = NumberInput::NONE
        @malformed_names__cast = Model::NO_COLUMNS
        @malformed_rejected__cast = false
      end
      @id = 0
      @kept_id__write = 0
      @destroyed__record = false
      @errors = nil
      @validation_context = nil
      @kept_values__rule = nil
      @missing_columns = Model::NO_COLUMNS
      @unreadable_names__cast = Model::NO_COLUMNS
      @action__transaction = ""
      @entered_new__transaction = false
      @enlists__transaction = false
      @destroying__callbacks = false
      @destroyed_by__assoc = ""
      @linked__assoc = false
      @state__assoc = nil
      start_copy__record
      copied__callbacks
      @persisted = false
      write_attribute(:created_at, nil) if column?("created_at")
      write_attribute(:updated_at, nil) if column?("updated_at")
      lock = locking_column__lock
      write_attribute(lock.to_sym, 0) unless lock == ""
    end

    # What only the generated class knows of a copy's start: the changes are
    # counted from the columns' defaults, and what waits for a save of the
    # original (nested records, attachments) and what was loaded for it
    # stay with the original.
    # @api private
    def start_copy__record = nil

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

    # @return [Boolean] whether {#destroy} or {#destroy!} removed the record's
    #   row
    # @api public
    def destroyed? = @destroyed__record

    # {#destroyed?}, which a column `destroyed` has another answer to.
    # @api private
    def destroyed__record? = @destroyed__record

    # @return [Boolean] whether the record has no row yet; false for one that
    #   {#destroy} removed, as in Rails
    # @api public
    def new_record?
      !@persisted && !@destroyed__record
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
    # rule declared with {.validates}, then the {.validate} methods, then
    # the {.after_validation} callbacks. The context is the one given
    # (`valid?(:account_setup)`), else `:create` for a new record and
    # `:update` for a persisted one; rules with `on:` run in theirs only,
    # the others in every context.
    # @param context [Symbol, nil]
    # @return [Boolean] true when no errors were added and no callback
    #   halted
    # @raise [StrictValidationFailed] when a `strict: true` rule fails
    # @api public
    def valid?(context = nil)
      case context
      when Array then raise ArgumentError, "valid? takes one context; ask for each of them"
      end
      errors.clear
      @malformed_rejected__cast = false
      ctx = context.nil? ? (new_record? ? :create : :update) : context
      before = @validation_context
      @validation_context = ctx
      outcome = :refused
      begin
        outcome = run_event_in__callbacks(callbacks_of_record, :validation, ctx)
      ensure
        @validation_context = before
      end
      # An after_validation callback may have added errors.
      outcome == :done && errors.empty?
    end

    # The context the record is being validated in (`:create`, `:update` or
    # the one given to {#valid?}); nil outside of a validation.
    # @return [Symbol, nil]
    # @api public
    def validation_context = @validation_context

    # The rules of {#valid?}: whether the record broke none.
    # @api private
    def validate_rules__callbacks(ctx)
      # The table model's rules, then each STI subclass's (D164).
      @kept_values__rule = nil
      names = model_names__sti
      i = 0
      while i < names.size
        Model.validators_for(names[i]).each { |v| v.validate(self, ctx) }
        i += 1
      end
      run_custom_validations(ctx)
      @kept_values__rule = nil
      validate_unlined__assoc(ctx)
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
    # ActiveRecord order. Returns false (and writes nothing) when invalid,
    # or when a callback stopped it (`throw :abort`). With callbacks, all
    # of it is one transaction: an exception out of one undoes the write.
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
    # @return [Boolean] false when invalid (see {#errors}) or stopped by a
    #   callback
    # `context:` validates in that context instead of `:create` /
    # `:update` (`save(context: :account_setup)`); `validate: false` skips
    # validation (and before_validation) altogether.
    # @param context [Symbol, nil]
    # @raise [DB::Error] when SQLite refuses the write (a NOT NULL or foreign
    #   key constraint, a missing column)
    # @api public
    def save(context: nil, validate: true)
      save_outcome__callbacks(context, validate) == :saved
    end

    # What a save came to: :saved, :invalid, or :stopped by a callback.
    # @api private
    def save_outcome__callbacks(context, validate)
      # As in Rails, a destroyed record is not saved again.
      return :stopped if @destroyed__record

      table = callbacks_of_record
      # With others that were given to it, in one transaction (D152).
      return linked_outcome__assoc(table, context, validate) if @linked__assoc
      return save_with_callbacks(table, context, validate) if table.transactional_callbacks?
      return :invalid if validate && !valid?(context)

      write_outcome__callbacks(table)
    end

    # The block's outcome, in a transaction rolled back unless it is :saved.
    # @api private
    def transaction_outcome__callbacks(immediate, &block)
      outcome = :stopped
      Cybertrain::DB.transaction(immediate: immediate) do |_c|
        outcome = block.call
        raise Cybertrain::DB::Rollback unless outcome == :saved

        nil
      end
      outcome
    end

    # A save of a model with callbacks: one transaction, joining the open
    # one, whose rollback puts the record back as it was (D139). It takes
    # SQLite's write lock at its start, as a callback may read before the
    # row is written. The validation is inside when it has callbacks (they
    # may write), else before: an invalid record then waits for no lock.
    # @api private
    def save_with_callbacks(table, context, validate)
      inside = validate && table.callbacks_for?(:validation)
      return :invalid if validate && !inside && !valid?(context)

      return joined_outcome__callbacks(table, context, inside) if Cybertrain::DB.in_transaction?

      # Not for a record still to be validated, which may store nothing.
      upload_attachments__storage unless inside
      transaction_outcome__callbacks(true) do
        inside && !valid?(context) ? :invalid : write_outcome__callbacks(table)
      end
    end

    # The save inside a transaction the application opened. As in Rails, a
    # DB::Rollback a callback raises ends this save only: it answers false,
    # and what the transaction wrote stays, this record's row too.
    # @api private
    def joined_outcome__callbacks(table, context, inside)
      return :invalid if inside && !valid?(context)

      write_outcome__callbacks(table)
    rescue Cybertrain::DB::Rollback
      :stopped
    end

    # @api private
    def write_outcome__callbacks(table)
      # A callback may give it one to save with it.
      return linked_write__assoc(table) if @linked__assoc || table.transactional_callbacks?

      run_event__callbacks(table, :save) == :done ? :saved : :stopped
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
    # @raise [RecordNotSaved] when a callback stopped the save
    # @api public
    def save!(context: nil, validate: true)
      outcome = save_outcome__callbacks(context, validate)
      raise_invalid__cast if outcome == :invalid
      raise RecordNotSaved, "Failed to save the record" unless outcome == :saved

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
      name = attribute_column_of(attr)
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
      run_event__callbacks(callbacks_of_record, :touch) unless touched.empty?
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

      # As Rails, a touch runs the transaction callbacks (D139), and is
      # undone by an exception out of after_touch: in a transaction of its
      # own when none is open.
      if transactional_record__sti? && Cybertrain::DB.outside_app_transaction?
        done = Cybertrain::DB.transaction(immediate: true) { |_c| touch_columns__touch(touched, time) }
        return done == true
      end
      touch_columns__touch(touched, time)
    rescue Cybertrain::DB::Rollback
      false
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
      run_event__callbacks(callbacks_of_record, :touch)
      true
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
      return update_rows__assoc?(attrs, false) if @persisted && writes_rows__assoc?(attrs)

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
      return update_rows__assoc?(attrs, true) if @persisted && writes_rows__assoc?(attrs)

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
        name = attribute_column_of(key)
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

    # Runs {.before_destroy}, and among them, where their lines stand, the
    # `dependent:` of {.has_many} and {.has_one}; deletes the row; runs
    # {.after_destroy}, a {.belongs_to}'s `dependent:` among them; all in one
    # transaction (joining one already open): a raise anywhere rolls
    # every step back and the record stays {#persisted?}. Afterwards the
    # record keeps its attributes and id but is no longer {#persisted?}.
    #
    # `throw :abort` in a before_destroy callback stops it: it returns
    # false with nothing deleted. So does a `dependent: :destroy` child
    # that a callback of its own keeps.
    #
    # A record that was never saved has no row: destroy then runs no
    # callbacks, sends no DELETE and returns false. One whose destroy is
    # running answers true and does nothing, so two records that destroy
    # each other run their callbacks once.
    # @return [Boolean]
    # @api public
    def destroy = destroyed__callbacks?(false)

    # {#destroy}; strict lets the RecordNotDestroyed of a child out. Only
    # what runs before the COMMIT is meant: one that an after_commit
    # callback raises goes on, since the row is gone.
    # @api private
    def destroyed__callbacks?(strict)
      if @destroying__callbacks
        # Answered once, as in Rails: a third call destroys again.
        @destroying__callbacks = false
        return true
      end
      return false unless @persisted

      @destroying__callbacks = true
      begin
        run_destroy__callbacks(strict)
      ensure
        @destroying__callbacks = false
      end
    end

    # @api private
    def run_destroy__callbacks(strict)
      table = callbacks_of_record
      outcome = :none

      begin
        if Cybertrain::DB.in_transaction?
          outcome = joined_destroy__callbacks(table, strict)
        else
          Cybertrain::DB.transaction(immediate: table.transactional_callbacks?) do |_c|
            outcome = destroy_outcome__callbacks(table, strict)
            raise Cybertrain::DB::Rollback unless outcome == :done

            nil
          end
        end
      rescue StandardError => e
        # A model with callbacks is restored by its rollback (D139), and
        # stays destroyed when the raise came from an after_commit, after
        # the DELETE was committed.
        @persisted = true unless table.transactional_callbacks?
        raise e
      end
      outcome == :done
    end

    # @api private
    def destroy_outcome__callbacks(table, strict)
      run_event__callbacks(table, :destroy)
    rescue RecordNotDestroyed => e
      raise e if strict

      :refused
    end

    # What `dependent: :restrict_with_error` does while the association
    # `name` has a record: an error on the base, and the record stays.
    # @api private
    def dependents_refused__assoc(name, one)
      text = I18n.human_attribute_name(errors.model_key, name).downcase
      type = one ? :"restrict_dependent_destroy.has_one" : :"restrict_dependent_destroy.has_many"
      errors.add(:base, type, { record: text })
      throw :abort
    end

    # The same of `dependent: :restrict_with_exception`.
    # @api private
    def dependents_raise__assoc(name, _one)
      raise DeleteRestrictionError, "Cannot delete record because of dependent #{name}"
    end

    # What the callbacks of association lines call (dependent_line__assoc).
    # @api private
    def run_dependent__assoc(name) = destroy_dependents__assoc(name)

    # @api private
    def run_dependent_parent__assoc(name) = destroy_parent_of__assoc(name)

    # @api private
    def run_default__assoc(name) = assign_default__assoc(name)

    # Notes that the destroy of the record its column `key` names takes this
    # one with it, so that its counter_cache is left alone; "" ends that.
    # @api private
    def destroyed_by__assoc!(key)
      @destroyed_by__assoc = key
      nil
    end

    # What `has_many ..., dependent: :destroy` does to each of its records:
    # one that a callback keeps raises.
    # @api private
    def destroy_with_owner__assoc!(key)
      destroyed_by__assoc!(key)
      begin
        destroy!
      ensure
        destroyed_by__assoc!("")
      end
      nil
    end

    # What `has_one ..., dependent: :destroy` does to its record: the owner
    # is kept when a callback keeps this one.
    # @api private
    def destroy_one__assoc(key)
      destroyed_by__assoc!(key)
      begin
        destroy
      ensure
        destroyed_by__assoc!("")
      end
      throw :abort if @persisted
      nil
    end

    # What a child's `belongs_to ..., dependent: :destroy` does to this
    # record, its parent: the child is kept when a callback keeps this one.
    # @api private
    def destroy_parent__assoc
      return nil unless @persisted
      raise Cybertrain::DB::Rollback unless destroy

      nil
    end

    # Of `dependent: :delete`: the row, without callbacks.
    # @api private
    def delete_parent__assoc
      return nil unless @persisted

      table = Cybertrain::DB::Dialect.quote_ident(self.class.table_name)
      sql = "DELETE FROM #{table} WHERE #{Cybertrain::DB::Dialect.quote_ident("id")} = ?"
      binds = Cast.empty_binds
      binds << @id
      statement = statement_name__sql("Destroy")
      Cybertrain::DB.with { |c| c.execute(sql, binds, statement) }
      @persisted = false
      @destroyed__record = true
      note_write__transaction(Model::ROW_GONE)
      nil
    end

    # As joined_outcome__callbacks.
    # @api private
    def joined_destroy__callbacks(table, strict)
      destroy_outcome__callbacks(table, strict)
    rescue Cybertrain::DB::Rollback
      :refused
    end

    # Like {#destroy}, but raises when nothing was deleted (the record was
    # never saved, is destroyed already, or a callback stopped it).
    # @return [true]
    # @raise [RecordNotDestroyed]
    # @api public
    def destroy!
      return true if destroyed__callbacks?(true)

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
      @number_inputs__cast = NumberInput::NONE
      @unreadable_names__cast = Model::NO_COLUMNS
      load_row(found[0])
      reset_attributes__attribute
      @missing_columns = Model::NO_COLUMNS
      reset_association_caches
      forget_targets__assoc
      loaded__callbacks
      self
    end

    # Records are equal when they are the same model and the same saved row.
    # An unsaved record is equal to itself alone.
    # @param other [Object]
    # @return [Boolean]
    # @api public
    def ==(other)
      return true if equal?(other)
      return false unless other.is_a?(Model)
      @id != 0 && @id == other.id && model_name == other.model_name
    end

    # As a Hash's key, and for an Array's uniq, `-`, `&` and `|`: records are
    # the same as {#==} says, and an unsaved one is itself alone.
    # @api public
    def eql?(other) = equal?(other) || self == other

    # @return [Integer]
    # @api public
    def hash = @id == 0 ? object_id.hash : [model_name, @id].hash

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
    # @param options [Hash, nil] the options below as one Hash, for the `super(options.merge(...))` of a
    #   model's own `def as_json(options = {})`; there `only: []` is none. With keywords beside it, both
    #   hide and both add
    # @param only [Array<Symbol, String>, Symbol] columns to keep (all when empty)
    # @param except [Array<Symbol, String>, Symbol] columns to drop
    # @param methods [Array<Symbol, String>, Symbol] view methods to add
    # @param include [Symbol, Array<Symbol, Hash>, Hash{Symbol => Hash}] associations to add
    # @return [Hash{String => Object}]
    # @raise [ArgumentError] for a method or an association the model does not have
    # @api public
    def as_json(options = nil, only: Model::NO_JSON_NAMES, except: Model::NO_JSON_NAMES,
                methods: Model::NO_JSON_NAMES, include: Model::NO_JSON_NAMES)
      unless options.nil?
        raise ArgumentError, "as_json takes a Hash of options, not #{options.class.name}" unless options.is_a?(Hash)

        given = { only: only }
        given[:except] = except
        given[:methods] = methods
        given[:include] = include
        asked = Model.json_options__render(options, given)
        return json_with(Model.json_only__render(asked[:only]), Model.json_names(asked[:except]),
                         Model.json_names(asked[:methods]), asked[:include])
      end

      kept = Model.json_names(only)
      # `super(only: only & [:id, :name])` with nothing left: no column, where
      # `only:` was asked for. Without, it may be the model's own default.
      kept << "" if kept.empty? && only.is_a?(Array) && !only.equal?(NO_JSON_NAMES) && json_only_asked__render?
      json_with(kept, Model.json_names(except), Model.json_names(methods), include)
    end

    # {#as_json} as a JSON String, e.g. for `render json: @article.to_json`;
    # takes {#as_json}'s options, as keywords or as a Hash, and asks the
    # model's own as_json where there is one, as in Rails. What that holds is
    # written as `render json:` writes it. A record inside a Hash or an Array
    # is written by `render json: { article: @article }`, or goes in as its
    # as_json, `{ article: @article.as_json }.to_json`, which shows what only
    # an own to_json hides.
    # @return [String]
    # @raise [ArgumentError] for a record inside another value that to_json or
    #   JSON.generate writes, and for a keyword {#as_json} does not have
    # @api public
    def to_json(options = nil, **given)
      Model.check_json_state(options)
      shown = json_asked__render(Model.json_options__render(options, given), given)
      JSON.generate(shown)
    end

    # What Ruby's json gives to a record or a relation that it finds inside
    # another value is a state of its own, without the options of the caller:
    # `{ user: user }.to_json(except: [:token])` would show the token. An own
    # to_json that hands the state on to super ends here too. to_json takes
    # `**given` and not each option by its name, or Spinel's json would not
    # call it there and write `"#<User>"` (spikes/NOTES.md rule 138).
    # @api private
    def self.check_json_state(options)
      return nil if options.nil? || options.is_a?(Hash)

      raise ArgumentError, "to_json: a record or a relation inside another value does not get the options, so it could " \
                           "show a column that except: names. Write render json: { posts: posts }, or " \
                           "{ posts: posts.as_json }.to_json; what only the model's own to_json hides, as_json " \
                           "shows: name it in except:"
    end

    # The record for JSON.generate: by its own as_json, else its columns.
    # `given`: the options that were written as keywords.
    # @api private
    def json_asked__render(asked, given)
      return RenderJson.json_shaped(as_json_with__render(asked)) if Model.own_json__render?(self, :as_json)

      given.each_key do |name|
        next if JSON_OPTION_NAMES.include?("#{name}")

        raise ArgumentError, "to_json: unknown option #{name}: (only:, except:, methods: and include: are)"
      end
      shown = json_with(Model.json_names(asked[:only]), Model.json_names(asked[:except]),
                        Model.json_names(asked[:methods]), asked[:include])
      # Columns alone are plain, and an infinite one raises.
      asked.key?(:methods) || asked.key?(:include) ? RenderJson.json_shaped(shown) : shown
    end

    # The same for one of a list, where an own to_json counts too.
    # @api private
    def json_listed__render(asked, given)
      return json_asked__render(asked, given) unless Model.own_to_json__render?(self)

      shown = json_shown__render(JSON.parse(Model.to_json_of__render(self)), Model.json_names(asked[:only]),
                                 Model.json_names(asked[:except]), Model.json_names(asked[:methods]), asked[:include])
      RenderJson.json_shaped(shown)
    end

    # The options that as_json and to_json know.
    JSON_OPTION_NAMES = %w[only except methods include].freeze

    # An own as_json, given the options that were asked for and no other: one
    # it was not asked for would take the place of the model's own
    # (`super({ only: [:id] }.merge(options))`).
    # @api private
    def as_json_with__render(asked)
      return Model.as_json_of__render(self) if asked.empty?
      return as_json(**asked) unless asked.key?(:only)

      outer = Thread.current[:cybertrain_json_only]
      Thread.current[:cybertrain_json_only] = self
      begin
        as_json(**asked)
      ensure
        Thread.current[:cybertrain_json_only] = outer
      end
    end

    # Whether this very record's own as_json is running with an `only:` from
    # render json: or to_json.
    # @api private
    def json_only_asked__render? = equal?(Thread.current[:cybertrain_json_only])

    # The options of a Hash and of the keywords beside it as one Hash with
    # Symbols for keys, without the empty ones. Of an option in both, neither
    # is dropped: `only:` is what both keep, the others are added up.
    # @api private
    def self.json_options__render(options, given)
      asked = { only: nil }
      asked.delete(:only)
      unless options.nil?
        options.each do |key, value|
          name = "#{key}".to_sym
          # Written in a Hash, `only: []` is no column.
          value = [""] if name == :only && value.is_a?(Array) && value.empty?
          asked[name] = value unless json_unset__render?(value)
        end
      end
      given.each do |name, value|
        next if json_unset__render?(value)

        asked[name] = asked.key?(name) ? json_both__render(name, asked[name], value) : value
      end
      asked
    end

    # @api private
    def self.json_unset__render?(value)
      case value
      when nil then true
      when Array, Hash then value.empty?
      else false
      end
    end

    # @api private
    def self.json_both__render(name, first, second)
      case name
      when :only
        kept = json_names(first) & json_names(second)
        kept.empty? ? [""] : kept
      when :except, :methods then json_names(first) + json_names(second)
      when :include
        out = []
        [first, second].each { |each| each.is_a?(Array) ? each.each { |item| out << item } : out << each }
        out
      else second
      end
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
        include.each { |name, opts| association_json(out, name.to_s, opts) }
      when Array
        include.each do |name|
          case name
          when Hash then name.each { |inner, opts| association_json(out, inner.to_s, opts) }
          else association_json(out, name.to_s, nil)
          end
        end
      else
        Model.json_names(include).each { |name| association_json(out, name, nil) }
      end
      out
    end

    # Whether the application wrote the value's as_json or to_json (`name`):
    # in its class, a superclass or a module. Every object has a to_json from
    # the json library. Not by `value.method(name)`: a column or a member of a
    # Struct may be named `method`, or `class`. `name` is :as_json or :to_json.
    # @api private
    def self.own_json__render?(value, name)
      kind = value.class
      kind = Kernel.instance_method(:class).bind(value).call unless kind.is_a?(Class)
      # Nor `kind.ancestors`: Spinel refuses to build it in a program one of
      # whose classes has an `ancestors` of its own that takes arguments.
      Module.instance_method(:ancestors).bind(kind).call.each do |owner|
        written = "#{owner}"
        return false if written == "Cybertrain::Model" || written == "Object"
        next if written.start_with?("JSON::") || written.start_with?("ActiveSupport::")
        # Each name written out: given a variable, Spinel compiles a table of
        # every method of every class (1.8 MB of C), and asks for each of them
        # in every round of its type inference (spikes/NOTES.md rule 143).
        found = if name == :as_json
                  owner.method_defined?(:as_json, false)
                else
                  owner.method_defined?(:to_json, false)
                end
        return true if found
      end
      false
    end

    # The value's own to_json, given an empty Hash of options as Rails gives
    # one, which `def to_json(options)` and `options.merge(...)` ask for; none
    # where it takes keywords or nothing.
    # @api private
    def self.to_json_of__render(value)
      "#{value.to_json({})}"
    rescue ArgumentError => e
      raise unless takes_no_hash__render?(e)

      "#{value.to_json}"
    end

    # The value's own as_json, the same way.
    # @api private
    def self.as_json_of__render(value)
      value.as_json({})
    rescue ArgumentError => e
      raise unless takes_no_hash__render?(e)

      value.as_json
    end

    # @api private
    def self.takes_no_hash__render?(error)
      error.message.start_with?("wrong number of arguments (given 1, expected 0")
    end

    # Whether a record that stands in other JSON is written by its own
    # to_json: only without an own as_json, which Rails asks for there.
    # @api private
    def self.own_to_json__render?(record)
      !own_json__render?(record, :as_json) && own_json__render?(record, :to_json)
    end

    # `shown`, which is what the model's own as_json or to_json answers, takes
    # the place of the columns, so that one it leaves out goes nowhere: `only:`
    # and `except:` choose among its keys, `methods:` and `include:` add.
    # @return [Object] a Hash, or what else it answers
    # @api private
    def json_shown__render(shown, only, except, methods, include)
      case shown
      when Hash
        out = {}
        shown.each do |key, value|
          name = "#{key}"
          next unless only.empty? || only.include?(name)

          out[name] = value unless except.include?(name)
        end
        return out if methods.empty? && include.nil?

        no_column = Array.new(0) { "" }
        no_column << ""
        json_with(no_column, Array.new(0) { "" }, methods, include).each { |key, value| out[key] = value }
        return out
      end
      shown
    end

    # Puts one included association into out as JSON: its record (opts, a Hash
    # of as_json's options, or nil), an Array of them, or nil.
    # @api private
    def association_json(out, name, opts)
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
      when Model
        out[name] = value.json_included__render(only, except, methods, nested) unless value.json_running__render?
      when Array
        list = []
        value.each do |r|
          next if !r.is_a?(Model) || r.json_running__render?

          list << r.json_included__render(only, except, methods, nested)
        end
        out[name] = list if value.empty? || !list.empty?
      when nil
        unless attribute_or_method?(name.to_sym)
          message = "as_json: #{model_name} has no association #{name}"
          raise ArgumentError, message
        end
        out[name] = nil
      end
      nil
    end

    # Whether the record stands inside what an own as_json or to_json of its
    # class included: a post's own as_json includes the author, whose own
    # includes the posts. Rails ends there, since an `include:` of its own asks
    # neither method; here the association back is left out.
    # @api private
    def json_running__render?
      "#{Thread.current[:cybertrain_own_json]}".include?(" #{self.class.name} ")
    end

    # A record in an `include:`: by its own as_json, else its own to_json,
    # else its columns.
    # @api private
    def json_included__render(only, except, methods, include)
      written = Model.own_json__render?(self, :as_json)
      text = !written && Model.own_json__render?(self, :to_json)
      return json_with(only, except, methods, include) unless written || text

      outer = "#{Thread.current[:cybertrain_own_json]}"
      Thread.current[:cybertrain_own_json] = "#{outer} #{self.class.name} "
      begin
        shown = text ? JSON.parse(Model.to_json_of__render(self)) : Model.as_json_of__render(self)
      ensure
        Thread.current[:cybertrain_own_json] = outer
      end
      json_shown__render(shown, only, except, methods, include)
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
      @enlists__transaction = false
      action
    end

    # @api private
    def settle__transaction(committed)
      settle_attachments__storage(committed)
      settle_rich_texts__text(committed)
      nil
    end

    # Whether this record is noted for the end of the open transaction.
    # @api private
    def tracked__transaction? = @action__transaction != ""

    # Has this record noted for the end of the transaction it is about to be
    # written in, callbacks or not: it is part of a save that is undone as a
    # whole.
    # @api private
    def enlist__transaction!
      @enlists__transaction = true
      nil
    end

    # Saves a nested record in its parent's save, and answers whether no
    # callback stopped it. It was validated with the parent, as in Rails.
    # @api private
    def saved_nested__nested?
      enlist__transaction!
      save_outcome__callbacks(nil, false) == :saved
    end

    # After a rollback (and its after_rollback callbacks), puts the record
    # back as it was before the transaction, as Rails'
    # restore_transaction_record_state: one that was new is new again (no
    # id, its changes pending), whatever it did afterwards; a destroyed one
    # is persisted again; an updated one has its changes pending again
    # (those of its last save, when it saved more than once).
    # @api private
    def restore__transaction(action, entered_new, before)
      gone = action == "destroy" || action == Model::ROW_GONE
      if before != ""
        # Undone to a savepoint after an earlier write, which stays.
        undone = gone && before != "destroy" && before != Model::ROW_GONE
        @persisted = true if undone
        @destroyed__record = false if undone
        changes_rolled_back__dirty unless gone
        @action__transaction = before
        @enlists__transaction = true
      elsif entered_new
        undo_create__transaction
      elsif gone
        @persisted = true
        @destroyed__record = false
      elsif action == "update"
        changes_rolled_back__dirty
      end
      nil
    end

    # Undoes the last write noted of a record without callbacks: its destroy
    # when it is destroyed, else its creation.
    # @api private
    def undo_plain__transaction
      return undo_create__transaction unless @destroyed__record

      @persisted = true
      @destroyed__record = false
      nil
    end

    # @api private
    def undo_create__transaction
      @persisted = false
      @destroyed__record = false
      @id = @kept_id__write
      changes_rolled_back__dirty
      nil
    end

    private

    # Enlists the record at each write, so the row's last writer is known; of
    # a record without callbacks only the creation and the destroy, which a
    # rollback undoes.
    # Only inside DB.transaction, whose end runs the callbacks (a BEGIN sent
    # through Connection#begin! has no such end).
    def note_write__transaction(action)
      plain = !@enlists__transaction && !transactional_record__sti?
      return nil if plain && action == "update"
      return nil if Cybertrain::DB.outside_app_transaction?
      return Model.log_made__transaction.log_plain(self, Cybertrain::DB.savepoint_serial) if plain

      before = @action__transaction
      if before == ""
        @action__transaction = action
        @entered_new__transaction = action == "create"
      elsif action == "destroy" || action == Model::ROW_GONE
        @action__transaction = action
      end
      Model.log_made__transaction.log_write(self, Cybertrain::DB.savepoint_serial, before)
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

    # The write of an event, inside its callbacks: :done, or :refused when
    # it answers no.
    def event_body__callbacks(table, event, context)
      case event
      when :validation then return :refused unless validate_rules__callbacks(context)
      when :save then return save_body__callbacks(table)
      when :create then create_body__callbacks
      when :update then update_body__callbacks
      when :destroy then destroy_body__callbacks
      end
      :done
    end

    def save_body__callbacks(table)
      save_unlined__assoc(true)
      written = run_event__callbacks(table, @persisted ? :update : :create)
      return :refused if written == :refused

      # Not without a row: an around_create that did not yield.
      if @persisted
        save_unlined__assoc(false)
        save_attachments__storage
        save_rich_texts__text
      end
      :done
    end

    def create_body__callbacks
      insert_row
      # The after_* callbacks see the write as saved changes (Rails 5.1+).
      changes_applied__dirty
      note_write__transaction("create")
      write_dues__assoc if @linked__assoc
      nil
    end

    def update_body__callbacks
      update_row
      # `validate: false`: saved as it was cast.
      @malformed_names__cast = Model::NO_COLUMNS
      @number_inputs__cast = NumberInput::NONE
      changes_applied__dirty
      note_write__transaction("update")
      nil
    end

    # The rows of the join tables that name this record go before it: the
    # generated model's, when it has a has_and_belongs_to_many.
    def delete_join_rows__assoc = nil

    def destroy_body__callbacks
      delete_join_rows__assoc
      sql = "DELETE FROM #{Cybertrain::DB::Dialect.quote_ident(self.class.table_name)} WHERE #{Cybertrain::DB::Dialect.quote_ident("id")} = ?"
      binds = Cast.empty_binds
      binds << @id
      lock = locking_column__lock
      statement = statement_name__sql("Destroy")
      was = 0
      unless lock == ""
        was = lock_value__lock(lock)
        sql += " AND #{Cybertrain::DB::Dialect.quote_ident(lock)} = ?"
        binds << was
      end
      deleted = Cybertrain::DB.with do |c|
        c.execute(sql, binds, statement)
        c.changes
      end
      stale_unless_one__lock(deleted, lock, was, "destroy") unless lock == ""
      @persisted = false
      @destroyed__record = true
      purge_attachments__storage
      delete_rich_texts__text
      note_write__transaction(deleted == 0 ? Model::ROW_GONE : "destroy")
      nil
    end

    # created_at/updated_at are filled in when the table has them and the
    # record does not already carry a value (as ActiveRecord does).
    def insert_row
      now = Model.now_string
      write_attribute(:created_at, now) if column?("created_at") && read_attribute(:created_at).nil?
      write_attribute(:updated_at, now) if column?("updated_at") && read_attribute(:updated_at).nil?
      row = to_row
      # The id it was given, as Rails keeps it; the database makes one for
      # the others.
      kept = @id != 0
      @kept_id__write = @id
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
      @persisted = true
      @malformed_names__cast = Model::NO_COLUMNS
      @number_inputs__cast = NumberInput::NONE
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

require "cybertrain/model/callbacks"
require "cybertrain/model/bulk_writes"
require "cybertrain/model/sanitize"
require "cybertrain/model/secure_password"
require "cybertrain/model/typed"
require "cybertrain/model/association_target"
require "cybertrain/model/association_writes"
require "cybertrain/render_json"
require "cybertrain/stale_object_error"
require "cybertrain/dirty"

Cybertrain::DB.before_commit { Cybertrain::Model.run_before_commit_callbacks__transaction }
Cybertrain::DB.after_transaction { |committed| Cybertrain::Model.run_transaction_callbacks(committed) }
Cybertrain::DB.after_savepoint_rollback { |serial| Cybertrain::Model.undo_savepoint__transaction(serial) }
require "cybertrain/key"
