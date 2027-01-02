require "cybertrain/errors"
require "cybertrain/generator/inflector"
require "cybertrain/validator"

module Cybertrain
  # What has rules and errors, with or without a table: the validations of
  # {Model} and their callbacks. It knows no database; what a rule asks of a
  # table is a stub here that Model overrides.
  #
  # Implementation: validations and callbacks are runtime data keyed by class
  # name, since Spinel cannot define methods at runtime.
  # @api public
  class Validated
    VALIDATORS = {}   # model name => Array<Validator>
    # model name => where the validators of each of the model's own calls that
    # declare rules (ModelScan.scan counts the same ones) start in its
    # VALIDATORS list (a concern's calls, spliced by gen/concerns.rb, are not
    # counted, and move these along).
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

    # Declares validations for one or more attributes, run by {#valid?}
    # (and so by {Model#save}) in declaration order, with those that
    # {.validate}, {.validates_with} and the others declare, with Rails' default English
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

    # The places of rules of the application's: Validators of kind :own, which
    # {#run_own_rule__rule} runs by their keys.
    # @api private
    def self.add_own_rules__rule(keys)
      built = Array.new(0) { Validator.new(:base, :own) }
      keys.each { |key| built << Validator.new(:base, :own, key) }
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

    # Written by gen/concerns.rb (`spin run gen`) around the `included`
    # body of a model concern it splices into this class:
    # until {.model_concern_insert_done}, the rules its `validates` calls
    # declare go before the model's own call number `validators_index`
    # (the count of the model's calls above the `include` line that declare
    # rules), not to the end, so they run where the `include` was written;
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
    # themselves, run by {#valid?} at the line's place among the other rules:
    # `validate :check_dates, :check_totals, on: :update, if: :published?,
    # unless: :imported?`. The generator reads the line as text (like
    # {Model.scope}) and writes `run_own_rule__rule` calling each method by
    # name. Symbol method names
    # defined in the model file, and `on:` / `if:` / `unless:` with
    # literal values; of a block or a lambda gen makes a method of the model.
    # A method that a later line names again runs there alone.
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
    def self.validate(*args)
      keys = Array.new(0) { "" }
      args.each { |a| keys << "#{a}" unless a.is_a?(Hash) }
      add_own_rules__rule(keys)
    end

    # Rails' `validates_with GoodnessValidator, fields: [:name]`: gen reads
    # the line and writes the call into run_own_rule__rule (see
    # {RecordValidator}). The options are literals; on:, if: and unless: work as on {.validate}.
    # @param args [Array<Class, Hash>]
    # @return [nil]
    # @api public
    def self.validates_with(*args)
      keys = Array.new(0) { "" }
      args.each { |a| keys << "with #{a.to_s.split("::").last}" unless a.is_a?(Hash) }
      add_own_rules__rule(keys)
    end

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
        return add_validators__rule(built) if built[0].each_named?

        raise ArgumentError, "validates_each takes a block"
      end

      # One list for every model: a block's index is its place in it, so an
      # STI subclass's blocks (D164) are found from any record.
      blocks = (EACH_BLOCKS[""] ||= [])
      built = Validator.build_each(args, blocks.size)
      blocks << block
      add_validators__rule(built)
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

    # The rules of a model in the order they run. Of those with one key
    # (`validate :a` written twice) the last alone.
    # @api private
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

    # Whether a rule after number `at` of the list is at the same key.
    # @api private
    def self.own_rule_below__rule?(list, at, key)
      i = at + 1
      while i < list.size
        return true if list[i].own_key__rule == key

        i += 1
      end
      false
    end

    # A subclass calls it with super().
    def initialize
      # Made on first use: a page that lists loaded records never validates
      # them, and an Errors (with its Hash and seed Array) per record was a
      # few dozen allocations per request.
      @errors = nil
      @validation_context = nil
      @kept_values__rule = nil
    end

    # The stubs are required: a base method calling a method only subclasses
    # define crashes the compiler (spikes/NOTES.md rule 3).

    def model_name = ""

    # Single table inheritance (D164): the class names from the table's
    # model down to this record's class ("User", "Admin"); a generated STI
    # subclass overrides it. Callbacks and validations run for each name;
    # secure tokens and the transaction row key are the table model's.
    # @api private
    def model_names__sti = [model_name]

    def read_attribute(name) = nil

    def write_attribute(name, value) = nil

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

    # Whether the SELECT that read the record gave it this name beside its
    # columns (cybertrain/model.rb).
    # @api private
    def selected_name__sql?(_name) = false

    # Validations (docs/design.md D48): the generated class answers if: /
    # unless: through a `case` over the names its file gives. A hand-written
    # one has every condition true.
    def validation_condition?(name) = true

    # Runs the rule of the application's that has that key in the rules of the
    # class `owner`: a {.validate} method ("check_dates"), a validator ("with
    # GoodnessValidator", "rule email email,backup"), {Model.validates_associated}
    # ("associated lines"), an enum's `validate:` ("enum state") or
    # has_secure_password ("password password"). gen writes it, a `case` over
    # the keys with the calls, as Spinel finds neither a method nor a class by
    # a name made at run time.
    # @raise [ArgumentError] for a line that gen did not read
    # @api private
    def run_own_rule__rule(owner, key, context)
      raise ArgumentError, "#{owner}: gen did not read the line of the validation \"#{key}\": write it in the " \
                           "class's own file in app/, or in a concern's included block, and run `cybertrain gen`"
    end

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

    # What `%{value}` shows in the text that `errors.add` is given: the value
    # of the record's method of that name, public or not. gen writes the names
    # that the tables of a template do not have (Gen::ValidatedRead).
    # Where no text of the application shows a value there is no such table:
    # that of a package shows an attribute, an association or a public method,
    # and nothing for another name.
    # @raise [NoMethodError] for a name the record does not have, as in Rails
    # @api private
    def shown_value__errors(name)
      unless attribute_or_method?(name)
        return nil unless all_names__errors?

        raise NoMethodError, "undefined method '#{name}' for an instance of #{model_name}"
      end

      value = read_attribute(name)
      value = read_association(name) if value.nil?
      value.nil? ? call_view_method(name) : value
    end

    # Whether gen has read the name of every method of the record, so that one
    # it does not know is none.
    # @api private
    def all_names__errors? = false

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

    # What only a class with a table has an answer for; Cybertrain::Model
    # overrides each. The block of a validates_each line is called there,
    # where its record is a model (spikes/NOTES.md rule 88).
    # @api private
    def run_each_block(index, attr, value) = nil

    # Whether another row holds the value (uniqueness).
    # @api private
    def taken__rule?(attr, value, scope_attr, more_scopes, case_sensitive) = false

    # @api private
    def validate_association__assoc(name, context) = nil

    # @api private
    def key_to_come__assoc?(column) = false

    # @api private
    def parent_hidden__assoc?(_key) = false

    # What numericality asks about, and the scale that is rounded to.
    # @api private
    def number_given__cast(attr, value) = value

    # @api private
    def number_scale__cast(attr, value) = -1

    # The context of a {#valid?} without one: :"" for none.
    # @api private
    def default_context__rule = :""

    # The start of a {#valid?}, before the callbacks, and the end of its
    # rules.
    # @api private
    def start_validation__rule = nil

    # @api private
    def finish_validation__rule(context) = nil

    # The validation messages from the last {#valid?} (or {Model#save}).
    # @return [Errors]
    # @api public
    def errors
      e = @errors
      return e unless e.nil?

      # The dictionary key full_messages and the validators look names
      # and messages up by ("post", "admin/post").
      e = Errors.new(Inflector.underscore(model_name), self)
      @errors = e
      e
    end

    # Clears {#errors}, runs the {.before_validation} callbacks, then every
    # rule in the order the lines declare them, those of {.validate} and
    # {.validates_with} among those of {.validates}, then the
    # {.after_validation} callbacks. The context is the one given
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
      start_validation__rule
      ctx = context.nil? ? default_context__rule : context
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
        rules = Validated.validators_for(names[i])
        k = 0
        while k < rules.size
          key = rules[k].own_key__rule
          if key == ""
            rules[k].validate(self, ctx)
          elsif !Validated.own_rule_below__rule?(rules, k, key)
            run_own_rule__rule(names[i], key, ctx)
          end
          k += 1
        end
        i += 1
      end
      @kept_values__rule = nil
      finish_validation__rule(ctx)
      errors.empty?
    end

    # {RecordInvalid}'s message and {ValidationError}'s.
    # @api private
    def invalid_message__cast = "Validation failed: #{errors.full_messages.join(", ")}"

    # The kind of the association that takes nested attributes, 0 for none; 3
    # for a form object's writer `name_attributes=`.
    # @api private
    def nested_kind__nested(name) = 0

    # @api private
    def nested_records__nested(name) = nil

    # The opposite of {#valid?} (which it runs, in the same context).
    # @param context [Symbol, nil]
    # @return [Boolean]
    # @api public
    def invalid?(context = nil) = !valid?(context)
  end
end

require "cybertrain/validated/callbacks"
