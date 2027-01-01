require "cybertrain/cast"
require "cybertrain/decimal_units"
require "cybertrain/errors"
require "cybertrain/i18n"

module Cybertrain
  # The base of an app's own record validator, Rails' ActiveModel::Validator
  # (the name Cybertrain::Validator is taken by the rules below):
  #
  #     class GoodnessValidator < Cybertrain::RecordValidator
  #       def validate(record)
  #         record.errors.add(:base, "is evil") if record.read_attribute(:name) == "Evil"
  #       end
  #     end
  #
  #     class Person
  #       validates_with GoodnessValidator, fields: [:first_name]
  #     end
  #
  # gen reads the `validates_with` line and writes
  # `GoodnessValidator.new({ fields: [:first_name] }).validate(self)` into the
  # model's run_own_rule__rule: Spinel cannot find a class by name at run
  # time. The options are copied as written, so they must be literals.
  # @api public
  class RecordValidator
    # The options of the `validates_with` line (or of the rule, for an
    # {EachValidator}), without on: / if: / unless:.
    # @return [Hash{Symbol => Object}]
    # @api public
    attr_reader :options

    # @param options [Hash{Symbol => Object}]
    def initialize(options = {})
      @options = options
    end

    # Adds to record.errors when the record is invalid. Override it.
    # @param record [Cybertrain::Model]
    # @return [nil]
    # @api public
    def validate(record) = nil
  end

  # The base of a validator for single attributes, Rails'
  # ActiveModel::EachValidator: `validates :email, email: true` calls
  # `EmailValidator#validate_each(record, :email, value)` (gen writes the
  # call, as for {RecordValidator}). allow_nil: and allow_blank: on the line
  # skip the value here, as in Rails.
  # @api public
  class EachValidator < RecordValidator
    # The attributes of the `validates` line.
    # @return [Array<Symbol>]
    attr_reader :attributes

    # @param options [Hash{Symbol => Object}] `attributes:` and the rest
    def initialize(options = {})
      attrs = Array.new(0) { :base }
      rest = { attributes: [true, false, 0, 0.0, "", :x, nil][0] }
      rest.delete(:attributes)
      options.each do |key, value|
        if key == :attributes
          case value
          when Array then value.each { |a| attrs << a.to_s.to_sym }
          when Symbol then attrs << value
          end
        else
          rest[key] = value
        end
      end
      super(rest)
      @attributes = attrs
    end

    # Calls {#validate_each} for each attribute, skipping nil with
    # allow_nil: true and blank with allow_blank: true.
    def validate(record)
      @attributes.each do |attr|
        value = record.validated_value__rule(attr)
        next if value.nil? && options[:allow_nil] == true
        next if record.validated_blank__rule?(attr, value) && options[:allow_blank] == true

        validate_each(record, attr, value)
      end
      nil
    end

    # Adds to record.errors when value is invalid. Override it.
    # @param record [Cybertrain::Model]
    # @param attribute [Symbol]
    # @param value [Object]
    # @return [nil]
    # @api public
    def validate_each(record, attribute, value) = nil
  end

  # One validation rule, kept as data: Spinel cannot define validation
  # methods at runtime, so Model#valid? walks these instead. Model.validates
  # makes one per attribute and rule (Validator.build); the declared
  # belongs_to's foreign key gets one from Model.validates_foreign_key.
  #
  # kind is :presence, :absence, :length, :inclusion, :exclusion, :format,
  # :numericality, :comparison, :confirmation, :acceptance, :uniqueness,
  # :foreign_key, :association (what an association's line validates,
  # Model#validate_association__assoc) or :own (the place of a rule of the
  # application's among these, run by what gen wrote for its own_key__rule:
  # Validated#run_own_rule__rule). Unset options keep a
  # sentinel or nil: minimum / maximum / exact_length are -1, the Regexps and the
  # numericality limits nil (each read is guarded), message "" (the Rails
  # default then), scope_attr nil, the methods of if: and unless: and the
  # on: contexts empty Arrays (no condition, every context).
  class Validator
    # The keys Model.validates takes beside the rules, applied to each rule
    # of the line.
    COMMON_OPTIONS = [:allow_nil, :allow_blank, :on, :message, :if, :unless, :strict, :except_on]
    RULES = [:presence, :absence, :length, :inclusion, :exclusion, :format, :numericality, :comparison,
             :confirmation, :acceptance, :uniqueness]
    # Rails' order (NumericalityValidator::COMPARE_CHECKS): every failing
    # comparison adds its message.
    COMPARISONS = [:greater_than, :greater_than_or_equal_to, :equal_to, :less_than, :less_than_or_equal_to,
                   :other_than]

    # What an in: list and a comparison's limit may hold.
    LIST_KINDS = [0, 0.0, "", true, false, nil, Date.new(1970, 1, 1), Time.at(0)].freeze
    # The options of a rule that may name a method of the record (`in:
    # :names`), or be a lambda gen has made one of: Rails calls it for each
    # record. comparison's are in compare_attrs.
    ASKED_OPTIONS = {
      inclusion: [:in, :within], exclusion: [:in, :within], length: [:minimum, :maximum, :is],
      format: [:with, :without],
      numericality: [:only_integer, :greater_than, :greater_than_or_equal_to, :equal_to, :less_than,
                     :less_than_or_equal_to, :other_than]
    }.freeze
    # The rules whose error has the value among its options.
    SHOWS_VALUE = [:acceptance, :inclusion, :exclusion, :format, :numericality, :comparison, :uniqueness].freeze
    # length's own messages.
    LENGTH_MESSAGES = [:too_short, :too_long, :wrong_length].freeze

    attr_reader :attr, :kind
    # @api private
    attr_reader :own_key__rule

    def initialize(attr, kind, own_key = "")
      @attr = attr
      @kind = kind
      @own_key__rule = own_key
      @minimum = -1
      @maximum = -1
      @exact_length = -1
      # The values of an in: list, seeded with every kind one may be
      # (spikes/NOTES.md rule 9).
      @in_list = Array.new(0) { LIST_KINDS[0] }
      # The Range of an in:, by :in; none has no key.
      @ranges = { in: [1..2, 0, "", nil][0] }
      @ranges.delete(:in)
      @pattern = nil
      @without = nil
      @only_integer = false
      @only_numeric = false
      # numericality's odd: and even:.
      @parity = Array.new(0) { :odd }
      # Whether gen wrote the rule for the column's own range, which asks
      # about the value cast, not the one assigned (Model#number_given__cast).
      @of_column = false
      # A comparison limit as the model file wrote it (5, 5.5), for its
      # message.
      @limit_texts = { greater_than: "" }
      @limit_texts.delete(:greater_than)
      # comparison: each check's other attribute (a Symbol) or literal value
      # (Integer, Float, String, Date or Time), by check name; numericality's
      # limits, numbers, are here too.
      @compare_attrs = { greater_than: :x }
      @compare_attrs.delete(:greater_than)
      @compare_values = { greater_than: LIST_KINDS[0] }
      @compare_values.delete(:greater_than)
      # confirmation: the attribute holding the confirmation
      # (`password_confirmation`).
      @confirm_attr = :base
      # acceptance: the accepted values, as Strings (Rails' ["1", true]).
      @accept_list = ["1", "true"]
      @scope_attr = nil
      # uniqueness: the columns of a scope: of several.
      @more_scopes = Array.new(0) { :base }
      @case_sensitive = true
      # acceptance: skips nil unless allow_nil: false is given (Rails).
      @allow_nil = kind == :acceptance
      @allow_blank = false
      # Whether the line has an allow_nil: or an allow_blank:, and whether
      # that is allow_blank: false (length: reads both).
      @nil_said = false
      @blank_refused = false
      @on_list = Array.new(0) { :create }
      @except_list = Array.new(0) { :create }
      @strict = false
      @each_index = -1
      @each_method = :base
      # message:, and too_short:, too_long: and wrong_length: of a length: a
      # String, or a Symbol: a key of the dictionaries, or a method gen made
      # of a lambda (Validator.lifted_name?).
      @messages = { message: ["", :x, nil][0] }
      @messages.delete(:message)
      # The options of the rule that a method of the record answers, by
      # their names, and the others, for the copy resolved makes.
      @asked = { in: :x }
      @asked.delete(:in)
      @fixed = { in: [1..2, 0, "", nil, 0.0, :x, true, [1]][0] }
      @fixed.delete(:in)
      @if_list = Array.new(0) { :base }
      @unless_list = Array.new(0) { :base }
    end

    # The Validators of one `validates` call: `args` are its attribute
    # Symbols then its options Hash (Ruby passes the keywords as a trailing
    # Hash). One Validator per rule and attribute, every attribute of the
    # first rule before the second, as in Rails, and one for each key in
    # `custom` (a validator of the application's: its :own place); every
    # option is checked before any is made, so a bad line raises
    # ArgumentError and declares nothing.
    def self.build_all(args, custom = Array.new(0) { :base })
      attrs = Array.new(0) { :base }
      options = { presence: [true, false, 0, 0.0, "", :x, nil][0] }
      options.delete(:presence)
      args.each do |a|
        case a
        when Symbol then attrs << a
        when String then attrs << a.to_sym
        when Hash then a.each { |k, v| options[k.to_s.to_sym] = v }
        else raise ArgumentError, "validates takes attribute names and an options Hash"
        end
      end
      raise ArgumentError, "validates: no attribute given" if attrs.empty?

      options.each do |key, value|
        next if COMMON_OPTIONS.include?(key) || RULES.include?(key) || custom.include?(key)
        # A key switched off (`email: false`) names no validator, as in
        # Rails; gen leaves it out of custom_validation_keys.
        next if value == false || value.nil?

        names = (RULES + COMMON_OPTIONS).map { |k| "#{k}:" }.join(", ")
        raise ArgumentError, "validates: unknown option #{key}: (it takes #{names})"
      end
      if options.keys.select { |k| RULES.include?(k) || custom.include?(k) }.empty?
        names = RULES.map { |k| "#{k}:" }.join(", ")
        raise ArgumentError, "validates: give at least one rule (#{names})"
      end
      out = Array.new(0) { Validator.new(:base, :presence) }
      options.each do |key, value|
        if custom.include?(key)
          out << Validator.new(:base, :own, "rule #{key} #{attrs.join(",")}") unless value == false || value.nil?
          next
        end
        next unless RULES.include?(key)

        attrs.each do |attr|
          v = Validator.new(attr, key)
          v.apply_common(options)
          kept = v.apply_rule(value)
          out << v if kept
        end
      end
      out
    end

    # The Validators of one `validates_length_of` or another `_of` call:
    # `args` are its attributes, then the options of the rule `kind` and of
    # the line in one Hash.
    def self.build_of(kind, args)
      attrs = Array.new(0) { :base }
      options = { in: [true, false, 0, 0.0, "", :x, nil][0] }
      options.delete(:in)
      args.each do |a|
        case a
        when Symbol then attrs << a
        when String then attrs << a.to_sym
        when Hash then a.each { |k, v| options[k.to_s.to_sym] = v }
        else raise ArgumentError, "validates_#{kind}_of takes attribute names and options"
        end
      end
      raise ArgumentError, "validates_#{kind}_of: no attribute given" if attrs.empty?

      out = Array.new(0) { Validator.new(:base, :presence) }
      attrs.each do |attr|
        v = Validator.new(attr, kind)
        v.apply_hash(options)
        out << v
      end
      out
    end

    # The Validators of one `validates_each` call (kind :each, one per
    # attribute): each calls the call's block, number `index` of the
    # model's (Model#run_each_block), or the method gen made of it (with:).
    # It takes allow_nil:, allow_blank:, on:, except_on:, if: and unless:, as
    # Rails' does.
    def self.build_each(args, index)
      attrs = Array.new(0) { :base }
      options = { allow_nil: [true, false, 0, 0.0, "", :x, nil][0] }
      options.delete(:allow_nil)
      args.each do |a|
        case a
        when Symbol then attrs << a
        when String then attrs << a.to_sym
        when Hash then a.each { |k, v| options[k.to_s.to_sym] = v }
        else raise ArgumentError, "validates_each takes attribute names, an options Hash and a block"
        end
      end
      raise ArgumentError, "validates_each: no attribute given" if attrs.empty?

      options.each_key do |key|
        next if [:allow_nil, :allow_blank, :on, :except_on, :if, :unless, :with].include?(key)

        raise ArgumentError, "validates_each: unknown option #{key}: (it takes allow_nil:, allow_blank:, on:, " \
                             "except_on:, if:, unless:)"
      end
      out = Array.new(0) { Validator.new(:base, :presence) }
      attrs.each do |attr|
        v = Validator.new(attr, :each)
        v.apply_common(options)
        v.each_block(index, options[:with])
        out << v
      end
      out
    end

    # The `validates_each` block this rule calls, or the method in its place.
    def each_block(index, name)
      @each_index = index
      case name
      when Symbol then @each_method = name
      end
      nil
    end

    # Whether a method has the place of the block.
    def each_named? = @each_method != :base

    # allow_nil:, allow_blank:, on:, except_on:, message:, if:, unless: and
    # strict: from the `validates` line's options.
    def apply_common(options)
      options.each do |key, value|
        case key
        when :allow_nil
          @allow_nil = Validator.option_flag(key, value)
          @nil_said = true
        when :allow_blank
          @allow_blank = Validator.option_flag(key, value)
          @blank_refused = !@allow_blank
          @nil_said = true
        when :message then @messages[key] = Validator.option_text(key, value)
        when :on then @on_list = Validator.context_names(key, value)
        when :except_on then @except_list = Validator.context_names(key, value)
        when :strict then @strict = Validator.option_flag(key, value)
        when :if then @if_list = Validator.condition_names(key, value)
        when :unless then @unless_list = Validator.condition_names(key, value)
        end
      end
      nil
    end

    # The rule's own value: `true`, its Hash, or, as Rails has it, a list or a
    # Range for its in: and a Regexp for its with:. False when the rule is off
    # (`presence: false`, `uniqueness: false`), so build drops it.
    def apply_rule(value)
      @confirm_attr = "#{@attr}_confirmation".to_sym if @kind == :confirmation
      case value
      when true
        return true if Validator.takes_true?(@kind)

        raise ArgumentError, "validates: #{@kind}: takes a Hash of options"
      when false, nil
        false
      when Hash then apply_hash(value)
      when Array, Range then apply_short(:in, value)
      when Regexp then apply_short(:with, value)
      else
        raise ArgumentError, "validates: #{@kind}: takes true or a Hash of options"
      end
    end

    # The rule's Hash.
    def apply_hash(value)
      @confirm_attr = "#{@attr}_confirmation".to_sym if @kind == :confirmation
      value.each { |k, x| apply_or_ask(k.to_s.to_sym, x) }
      if @kind == :format && @pattern.nil? && @without.nil? && @asked.empty?
        raise ArgumentError, "validates: format: takes with: or without: a Regexp"
      end
      if (@kind == :inclusion || @kind == :exclusion) && !value.key?(:in) && !value.key?(:within)
        raise ArgumentError, "validates: #{@kind}: takes in: an Array or a Range"
      end
      if @kind == :comparison && @compare_attrs.empty? && @compare_values.empty?
        names = COMPARISONS.map { |k| "#{k}:" }.join(", ")
        raise ArgumentError, "validates: comparison: takes one of #{names}"
      end
      true
    end

    # `inclusion: %w[a b]`, `length: 2..5`, `format: /x/`.
    def apply_short(key, value)
      takes = key == :with ? [:format] : [:inclusion, :exclusion, :length, :numericality]
      raise ArgumentError, "validates: #{@kind}: takes true or a Hash of options" unless takes.include?(@kind)

      apply_rule_option(key, value)
      true
    end

    # Applies an option of the rule, or keeps the name of the record's method
    # that answers it (ASKED_OPTIONS).
    def apply_or_ask(key, value)
      case value
      when Symbol
        if ASKED_OPTIONS.key?(@kind) && ASKED_OPTIONS[@kind].include?(key)
          @asked[key] = value
          return nil
        end
      end
      @fixed[key] = value unless COMMON_OPTIONS.include?(key)
      apply_rule_option(key, value)
    end

    # What `validates!` says.
    def strict!
      @strict = true
      nil
    end

    # This rule with what the record answers for its options now.
    def resolved(record)
      made = Validator.new(@attr, @kind)
      made.take_messages(@messages, @strict, @nil_said, @blank_refused)
      @fixed.each { |key, value| made.apply_rule_option(key, value) }
      @asked.each do |key, name|
        value = record.validation_value__rule(name)
        if key == :only_integer
          made.apply_rule_option(key, !value.nil? && value != false)
        else
          made.apply_rule_option(key, value)
        end
      end
      made
    end

    def take_messages(messages, strict, nil_said, blank_refused)
      @messages = messages
      @strict = strict
      @nil_said = nil_said
      @blank_refused = blank_refused
      nil
    end

    # One key of a rule's Hash (`length: { maximum: 40 }`). An option of the
    # whole line (COMMON_OPTIONS) there is that rule's alone, in place of
    # the line's.
    def apply_rule_option(key, value)
      return apply_common({ key => value }) if COMMON_OPTIONS.include?(key)

      case @kind
      when :presence, :absence
        raise ArgumentError, "validates: #{@kind}: takes true or #{COMMON_OPTIONS.map { |k| "#{k}:" }.join(", ")} " \
                             "(got #{key}:)"
      when :length then apply_length(key, value)
      when :inclusion, :exclusion then apply_list(key, value)
      when :format then apply_format(key, value)
      when :numericality then apply_numericality(key, value)
      when :uniqueness then apply_uniqueness(key, value)
      when :comparison then apply_comparison(key, value)
      when :confirmation then apply_confirmation(key, value)
      when :acceptance then apply_acceptance(key, value)
      end
      nil
    end

    # comparison: `greater_than: :starts_on` (another attribute of the
    # record, or a method, a lambda's by gen) or a literal (Integer, Float,
    # String, Date or Time).
    def apply_comparison(key, value)
      unless COMPARISONS.include?(key)
        names = COMPARISONS.map { |k| "#{k}:" }.join(", ")
        raise ArgumentError, "validates: comparison: takes #{names} (got #{key}:)"
      end
      case value
      when Time then @compare_values[key] = value
      when Symbol then @compare_attrs[key] = value
      when Integer then @compare_values[key] = value
      when Float then @compare_values[key] = value
      when String then @compare_values[key] = value
      when Date then @compare_values[key] = value
      else
        raise ArgumentError, "validates: comparison: #{key}: takes an attribute name (a Symbol) or a number, " \
                             "String, Date or Time"
      end
      nil
    end

    def apply_confirmation(key, value)
      raise ArgumentError, "validates: confirmation: takes case_sensitive: (got #{key}:)" unless key == :case_sensitive

      @case_sensitive = Validator.option_flag(key, value)
      nil
    end

    # acceptance: `accept:` one value or an Array of them, compared as
    # Strings (`true` is "true").
    def apply_acceptance(key, value)
      raise ArgumentError, "validates: acceptance: takes accept: (got #{key}:)" unless key == :accept

      list = Array.new(0) { "" }
      case value
      when Array then value.each { |item| list << Validator.accepted_text(item) }
      else list << Validator.accepted_text(value)
      end
      raise ArgumentError, "validates: acceptance: accept: takes at least one value" if list.empty?

      @accept_list = list
      nil
    end

    def self.accepted_text(item)
      case item
      when String then item
      when Symbol then item.to_s
      when Integer then item.to_s
      when true then "true"
      when false then "false"
      else raise ArgumentError, "validates: acceptance: accept: takes Strings, Symbols, Integers or true / false"
      end
    end

    # The rules that take `true` alone (`presence: true`); the others need
    # a Hash of options.
    def self.takes_true?(kind)
      kind == :presence || kind == :absence || kind == :numericality || kind == :uniqueness ||
        kind == :confirmation || kind == :acceptance
    end

    def apply_length(key, value)
      case key
      when :minimum then @minimum = Validator.length_option(key, value)
      when :maximum then @maximum = Validator.length_option(key, value)
      when :is then @exact_length = Validator.length_option(key, value)
      when :in, :within
        case value
        when Range
          from = value.begin
          to = value.end
          @minimum = from.nil? ? -1 : Validator.length_option(key, from)
          unless to.nil?
            @maximum = Validator.length_option(key, to)
            @maximum -= 1 if value.exclude_end?
          end
        else raise ArgumentError, "validates: length: #{key}: takes an Integer Range"
        end
      when :too_short, :too_long, :wrong_length then @messages[key] = Validator.option_text(key, value)
      else
        raise ArgumentError, "validates: length: takes minimum:, maximum:, is:, in:, within:, too_short:, too_long: " \
                             "or wrong_length: (got #{key}:)"
      end
      nil
    end

    # inclusion / exclusion `in:` (or `within:`): an Array, or a Range whose
    # ends are numbers, Strings, Dates or Times (or none).
    def apply_list(key, value)
      unless key == :in || key == :within
        raise ArgumentError, "validates: #{@kind}: takes in: (got #{key}:)"
      end

      case value
      when Range then apply_range(value)
      when Array
        list = Array.new(0) { LIST_KINDS[0] }
        value.each do |item|
          case item
          when Time then list << item
          when Symbol then list << item.to_s
          when String, Integer, Float, Date, true, false, nil then list << item
          when Model then list << item
          else
            unless DecimalUnits.other_number?(item)
              raise ArgumentError, "validates: #{@kind}: in: takes Strings, numbers, true, false, nil, Dates, Times and records"
            end

            list << item
          end
        end
        @in_list = list
      else raise ArgumentError, "validates: #{@kind}: in: takes an Array or a Range"
      end
      nil
    end

    def apply_range(range)
      [range.begin, range.end].each do |at|
        next if at.nil? || Validator.type_name(at) != "Object"

        raise ArgumentError, "validates: #{@kind}: in: takes a Range of numbers, Strings, Dates or Times"
      end
      @ranges[:in] = [1..2, 0, "", nil, range][4]
      nil
    end

    def apply_format(key, value)
      # Rails wants it for a pattern with ^ or $; the pattern says it all.
      return nil if key == :multiline

      case value
      when Regexp
        case key
        when :with then @pattern = value
        when :without then @without = value
        else raise ArgumentError, "validates: format: takes with: or without: (got #{key}:)"
        end
      else raise ArgumentError, "validates: format: #{key}: takes a Regexp"
      end
      nil
    end

    def apply_numericality(key, value)
      case key
      when :only_integer
        @only_integer = Validator.option_flag(key, value)
        return nil
      when :only_numeric
        @only_numeric = Validator.option_flag(key, value)
        return nil
      when :odd, :even
        # Rails looks for the key alone; its value is as good as `true`.
        @parity << key
        return nil
      when :in
        case value
        when Range then return apply_range(value)
        else raise ArgumentError, "validates: numericality: in: takes a Range"
        end
      when :of_column__cast
        @of_column = true
        return nil
      end
      unless COMPARISONS.include?(key)
        names = ([:only_integer, :only_numeric, :odd, :even, :in] + COMPARISONS).map { |k| "#{k}:" }.join(", ")
        raise ArgumentError, "validates: numericality: takes #{names} (got #{key}:)"
      end
      text = Cast.str(value)
      unless Validator.number?(value) || (value.is_a?(String) && Validator.number_text?(text))
        raise ArgumentError, "validates: numericality: #{key}: takes a number"
      end

      @limit_texts[key] = text
      @compare_values[key] = Validator.number_from(value)
      nil
    end

    def apply_uniqueness(key, value)
      case key
      when :scope
        case value
        when Symbol then @scope_attr = value.to_sym
        when String then @scope_attr = value.to_sym
        when Array
          names = Array.new(0) { :base }
          value.each { |name| names << name.to_s.to_sym }
          if names.size == 1
            @scope_attr = names[0]
          else
            @more_scopes = names
          end
        else raise ArgumentError, "validates: uniqueness: scope: takes a column name or an Array of them"
        end
      when :case_sensitive then @case_sensitive = Validator.option_flag(key, value)
      else raise ArgumentError, "validates: uniqueness: takes scope: or case_sensitive: (got #{key}:)"
      end
      nil
    end

    def self.option_flag(key, value)
      case value
      when true then true
      when false then false
      else raise ArgumentError, "validates: #{key}: takes true or false"
      end
    end

    def self.option_text(key, value)
      case value
      when String, Symbol then value
      else raise ArgumentError, "validates: #{key}: takes a String or a Symbol, a key of errors.messages"
      end
    end

    # Whether the Symbol of a message: is a method gen made of a lambda
    # (ModelLift::RESERVED), not a key of the dictionaries.
    def self.lifted_name?(name)
      text = name.to_s
      text.start_with?("validates_") && text.include?("__")
    end

    def self.length_option(key, value)
      case value
      when Integer
        raise ArgumentError, "validates: length: #{key}: takes a count of 0 or more" if value < 0

        value.to_i
      else raise ArgumentError, "validates: length: #{key}: takes an Integer"
      end
    end

    # on: and except_on: a context name (`:create`, `:update` or one of the app's own,
    # given to valid? / save(context:)) or an Array of them.
    def self.context_names(key, value)
      out = Array.new(0) { :create }
      case value
      when Symbol then out << value
      when Array
        value.each do |item|
          case item
          when Symbol then out << item unless out.include?(item)
          else raise ArgumentError, "validates: #{key}: takes a context name (a Symbol) or an Array of them"
          end
        end
      else raise ArgumentError, "validates: #{key}: takes a context name (a Symbol) or an Array of them"
      end
      raise ArgumentError, "validates: #{key}: takes at least one context" if out.empty?

      out
    end

    # if: / unless: name methods of the model (the generated
    # validation_condition? calls it); a lambda cannot be called by name
    # under Spinel, so it is refused here as the generator refuses it.
    def self.condition_names(key, value)
      names = Array.new(0) { :base }
      items = [value]
      items = value if value.is_a?(Array)
      items.each do |item|
        case item
        when Symbol then names << item.to_sym
        when String then names << item.to_sym
        when nil then next
        else raise ArgumentError, "validates: #{key}: takes a Symbol method name or an Array of them"
        end
      end
      names
    end

    # Adds this rule's messages for `record` to its errors. `context` is
    # the one given to Model#valid?, else :create or :update (new_record? or
    # not). A rule with on: runs in those contexts only, one with if: / unless: when
    # record.validation_condition? says so; allow_nil skips a nil value,
    # allow_blank a nil or blank (whitespace-only String) one.
    def validate(record, context)
      return nil if !@on_list.empty? && !@on_list.include?(context)
      return nil if @except_list.include?(context)
      return record.validate_association__assoc(@attr.to_s, context) if @kind == :association

      @if_list.each { |name| return nil unless record.validation_condition?(name) }
      @unless_list.each { |name| return nil if record.validation_condition?(name) }

      value = record.validated_value__rule(@attr)
      return nil if value.nil? && @allow_nil

      blank = record.validated_blank__rule?(@attr, value)
      return nil if blank && @allow_blank
      return resolved(record).validate_value(record, value, blank) unless @asked.empty?

      validate_value(record, value, blank)
    end

    # The rule itself, its conditions met.
    def validate_value(record, value, blank)
      case @kind
      when :each
        if @each_method == :base
          record.run_each_block(@each_index, @attr, value)
        else
          record.run_each__rule(@each_method, @attr, value)
        end
      when :presence
        add_message(record, :blank) if blank
      when :absence
        add_message(record, :present) unless blank
      when :confirmation
        check_confirmation(record, value)
      when :acceptance
        add_message(record, :accepted) unless @accept_list.include?(Cast.str(value))
      when :comparison
        check_comparison(record, value, blank)
      when :foreign_key
        # 0 is the id of no saved record (Model#id before the first save),
        # "0" in a key kept in a string column.
        # The key stays blank, not Rails' required.
        # A parent that was given and is not saved yet is one: its save, or
        # this record's, fills the key in (D152).
        if blank || value == 0 || value == "0"
          add_message(record, :blank) unless record.key_to_come__assoc?(@attr.to_s)
        elsif record.parent_hidden__assoc?(@attr.to_s)
          # Only a parent whose association has a scope is looked for.
          add_message(record, :required)
        end
      when :length
        check_length(record, value)
      when :inclusion
        add_message(record, :inclusion) unless listed?(value)
      when :exclusion
        add_message(record, :exclusion) if listed?(value)
      when :format
        check_format(record, value)
      when :numericality
        check_number(record, given_number(record, value))
      when :uniqueness
        add_message(record, :taken) if taken?(record, value)
      end
      nil
    end

    def taken?(record, value) = record.taken__rule?(@attr, value, @scope_attr, @more_scopes, @case_sensitive)

    # What this rule says about its attribute as a JSON Schema: keywords go
    # into `out` (the property's so far, `enum` included), and what no
    # keyword says, or not in every case, into `notes` as a sentence.
    # Whether the value has to be there is refuses_value?'s to say.
    # @param out [Hash{String => Object}]
    # @param notes [Array<String>]
    # @param type [Symbol] the value's (Agent::Field#field_type), :none for
    #   an Array or an object
    # @param context [Symbol] :create or :update, as Model#valid? has it, or
    #   :any when the record may be either
    # @param names [Array<String>] the names the program knows: no other
    #   attribute is named in a sentence
    # @param filled [Boolean] whether the model may put a value in before it
    #   validates, so that a blank one is no mistake yet
    # @return [nil]
    # @api private
    def add_schema_keywords(out, notes, type, context, names, filled)
      runs = schema_context(context)
      return nil if runs == :never

      limits = Array.new(0) { "" }
      limits << "when #{runs}" unless runs == :always
      limits << "if #{@if_list.join(" and ")}" unless @if_list.empty?
      limits << "unless #{@unless_list.join(" or ")}" unless @unless_list.empty?
      if limits.empty?
        if (@kind == :presence || @kind == :foreign_key) && !filled
          # false is blank.
          out["enum"] = [nil, "", 0, [true]][3] if type == :boolean && @kind == :presence && !@allow_blank
          Validator.raise_schema_floor(out, "minLength", 1) if type == :string && !@allow_blank && !out.key?("enum")
          return nil
        end
        return nil if keywords_say_all?(out, type)
      end
      return nil if @kind == :presence && @allow_blank

      text = schema_sentence(names)
      return nil if text == ""

      text += ", or blank" if @allow_blank
      text += " (#{limits.join(", ")})" unless limits.empty?
      notes << "#{text}."
      nil
    end

    # Whether the rule adds an error for `value` in every record that
    # `context` stands for (as add_schema_keywords has it). False where that
    # depends on the record: a rule with if:, another attribute, the table's
    # rows, or `value` :given, which stands for one that is not known.
    # @param value [Object] as read_attribute gives it
    # @param context [Symbol]
    # @return [Boolean]
    # @api private
    def refuses_value?(value, context)
      return false if value == :given || schema_context(context) != :always || !@asked.empty?
      return false unless @if_list.empty? && @unless_list.empty?
      return false if value.nil? && @allow_nil

      blank = Validator.blank?(value)
      return false if blank && @allow_blank

      case @kind
      when :presence then blank
      when :foreign_key then blank || value == 0 || value == "0"
      when :acceptance then !@accept_list.include?(Cast.str(value))
      when :length then refuses_length?(value)
      when :inclusion then !listed?(value)
      when :exclusion then listed?(value)
      when :format then refuses_text?(value)
      when :numericality then refuses_number?(value)
      when :comparison then blank || refuses_compared?(value)
      else false
      end
    end

    def refuses_length?(value) = !length_faults(value.nil? ? -1 : Validator.length_of(value)).empty?

    def refuses_text?(value)
      text = value.nil? ? "" : Cast.str(value)
      re = @pattern
      return true if !re.nil? && !text.match?(re)

      re = @without
      !re.nil? && text.match?(re)
    end

    def refuses_number?(value)
      return true unless Validator.numeric?(value)
      return true if @only_integer && !Validator.integer_value?(value)
      return true if (@only_numeric && value.is_a?(String)) || !refused_parities(value).empty?
      return true if @ranges.key?(:in) && !Validator.in_range?(@ranges[:in], Validator.number_from(value))

      number = Validator.number_from(value)
      NUMBER_LIMITS.any? { |check| past_limit?(check, number) }
    end

    # Against the literals of a comparison: only; an attribute's value is
    # the record's.
    def refuses_compared?(value)
      COMPARISONS.each do |check|
        next unless @compare_values.key?(check)

        order = Validator.compare(value, @compare_values[check])
        return true if order.nil? || Validator.comparison_failed?(check, order)
      end
      false
    end

    # When the rule runs (on:) for a record `context` stands for: :always,
    # :never, or in one half of :any, :created or :updated.
    def schema_context(context)
      return schema_exception(context) unless @except_list.empty?
      return :always if @on_list.empty? || @on_list.include?(context)
      return :never unless context == :any

      created = @on_list.include?(:create)
      updated = @on_list.include?(:update)
      return :always if created && updated
      return :created if created

      updated ? :updated : :never
    end

    # schema_context of a rule with except_on:.
    def schema_exception(context)
      runs = [:create, :update].select { |x| (@on_list.empty? || @on_list.include?(x)) && !@except_list.include?(x) }
      return runs.include?(context) ? :always : :never unless context == :any
      return :always if runs.size == 2
      return :never if runs.empty?

      runs[0] == :create ? :created : :updated
    end

    # Writes the rule as keywords for a value of `type`; false when they
    # leave something for a sentence to say.
    def keywords_say_all?(out, type)
      return false unless @asked.empty?

      case @kind
      when :length
        # A blank value may be shorter than the minimum.
        return false if type != :string || (@allow_blank && (@minimum > 0 || @exact_length > 0))

        Validator.raise_schema_floor(out, "minLength", @minimum) if @minimum > 0
        Validator.lower_schema_ceiling(out, "maxLength", @maximum) if @maximum >= 0
        if @exact_length >= 0
          Validator.raise_schema_floor(out, "minLength", @exact_length)
          Validator.lower_schema_ceiling(out, "maxLength", @exact_length)
        end
        true
      when :inclusion then @ranges.key?(:in) ? range_keywords?(out, type) : list_keywords?(out, type)
      when :numericality
        return false unless type == :integer || type == :number

        number_keywords(out)
        !@limit_texts.key?(:other_than) && !(@only_integer && type == :number) && @parity.empty? &&
          (!@ranges.key?(:in) || range_keywords?(out, type))
      else false
      end
    end

    def range_keywords?(out, type)
      return false unless type == :integer || type == :number

      range = @ranges[:in]
      from = Validator.range_begin(range)
      to = Validator.range_end(range)
      return false unless (from.nil? || Validator.plain_number?(from)) && (to.nil? || Validator.plain_number?(to))

      Validator.raise_schema_floor(out, "minimum", from) unless from.nil?
      return true if to.nil?

      Validator.lower_schema_ceiling(out, Validator.range_open?(range) ? "exclusiveMaximum" : "maximum", to)
      true
    end

    def self.plain_number?(value)
      case value
      when Integer, Float then true
      else false
      end
    end

    # The ends of the Range among mixed values.
    def self.range_begin(range)
      case range
      when Range then range.begin
      end
    end

    def self.range_end(range)
      case range
      when Range then range.end
      end
    end

    def self.range_open?(range)
      case range
      when Range then range.exclude_end?
      else false
      end
    end

    # `enum`: the listed values of the attribute's own type (listed? matches
    # no other), those an earlier `enum` has as well.
    def list_keywords?(out, type)
      # `inclusion: { in: [true, false] }` says what the type does.
      return @in_list.include?(true) && @in_list.include?(false) if type == :boolean
      return false unless type == :string || type == :integer

      kept = Array.new(0) { [0, ""][0] }
      @in_list.each do |item|
        case item
        when String then kept << item if type == :string && Validator.schema_enum_has?(out, item)
        when Integer then kept << item if type == :integer && Validator.schema_enum_has?(out, item.to_s)
        end
      end
      return false if kept.empty?

      kept << "" if type == :string && @allow_blank && !kept.include?("")
      # Boxed before it is stored: with the Array itself, Spinel's type
      # inference does not converge in a program on the core alone.
      out["enum"] = [nil, "", 0, kept][3]
      true
    end

    def number_keywords(out)
      @limit_texts.each do |check, text|
        limit = text.include?(".") || text.include?("e") ? text.to_f : text.to_i
        case check
        when :greater_than then Validator.raise_schema_floor(out, "exclusiveMinimum", limit)
        when :greater_than_or_equal_to then Validator.raise_schema_floor(out, "minimum", limit)
        when :less_than then Validator.lower_schema_ceiling(out, "exclusiveMaximum", limit)
        when :less_than_or_equal_to then Validator.lower_schema_ceiling(out, "maximum", limit)
        when :equal_to
          Validator.raise_schema_floor(out, "minimum", limit)
          Validator.lower_schema_ceiling(out, "maximum", limit)
        end
      end
      nil
    end

    # The rule in words, without its final period; "" for none.
    def schema_sentence(names)
      return "Checked by the application" unless @asked.empty?

      case @kind
      when :presence, :foreign_key then "Must not be blank"
      when :absence then "Must be blank"
      when :length then "Must have #{length_words} characters"
      when :inclusion then "Must be #{list_words}"
      when :exclusion then "Must not be #{list_words}"
      when :format then "Must #{format_words}"
      when :numericality then "Must be #{number_words}"
      when :comparison then "Must be #{comparison_words(names)}"
      when :confirmation
        names.include?(@confirm_attr.to_s) ? "Must equal #{@confirm_attr} when that is given" : ""
      when :acceptance then "Must be one of #{@accept_list.join(", ")}"
      when :uniqueness
        return "Must be unique within its scope" unless @more_scopes.empty?

        sa = @scope_attr
        return "Must be unique" if sa.nil?

        names.include?(sa.to_s) ? "Must be unique for each #{sa}" : "Must be unique within its scope"
      when :each then "Checked by the application"
      else ""
      end
    end

    def length_words
      return @exact_length.to_s if @exact_length >= 0
      return "#{@minimum} to #{@maximum}" if @minimum >= 0 && @maximum >= 0

      @minimum >= 0 ? "at least #{@minimum}" : "at most #{@maximum}"
    end

    def list_words
      return "one of #{@in_list.map { |item| item.nil? ? "null" : item.to_s }.join(", ")}" unless @ranges.key?(:in)

      range = @ranges[:in]
      from = Validator.range_begin(range)
      to = Validator.range_end(range)
      words = Array.new(0) { "" }
      words << "#{Cast.str(from)} or more" unless from.nil?
      words << (Validator.range_open?(range) ? "less than #{Cast.str(to)}" : "#{Cast.str(to)} or less") unless to.nil?
      words.join(" and ")
    end

    def format_words
      words = Array.new(0) { "" }
      re = @pattern
      words << "match /#{re.source}/" unless re.nil?
      re = @without
      words << "not match /#{re.source}/" unless re.nil?
      words.join(" and ")
    end

    def number_words
      words = [@only_integer ? "a whole number" : "a number"]
      COMPARISONS.each do |check|
        words << "#{check.to_s.gsub("_", " ")} #{@limit_texts[check]}" if @limit_texts.key?(check)
      end
      @parity.each { |name| words << name.to_s }
      words << list_words if @ranges.key?(:in)
      words.join(", ")
    end

    def comparison_words(names)
      words = Array.new(0) { "" }
      COMPARISONS.each do |check|
        name = check.to_s.gsub("_", " ")
        if @compare_attrs.key?(check)
          other = @compare_attrs[check].to_s
          words << "#{name} #{names.include?(other) ? other : "another value of the record"}"
        end
        words << "#{name} #{Cast.str(@compare_values[check])}" if @compare_values.key?(check)
      end
      words.join(", ")
    end

    # Whether a property's `enum` has `text`; true without one.
    def self.schema_enum_has?(out, text)
      return true unless out.key?("enum")

      found = false
      listed = out["enum"]
      case listed
      when Array then listed.each { |item| found = true if Cast.str(item) == text }
      end
      found
    end

    # Puts a lower limit into a schema unless it has a higher one. Boxed
    # before it is stored, here and below: with the number itself, Spinel's
    # type inference does not converge in a program on every subsystem.
    def self.raise_schema_floor(out, key, limit)
      out[key] = [nil, "", 0, limit][3] if !out.key?(key) || Validator.number_of(out[key]) < Validator.number_of(limit)
      nil
    end

    # Puts an upper limit into a schema unless it has a lower one.
    def self.lower_schema_ceiling(out, key, limit)
      out[key] = [nil, "", 0, limit][3] if !out.key?(key) || Validator.number_of(out[key]) > Validator.number_of(limit)
      nil
    end

    # The message of the rule: message: when the line gives one, else type's
    # text in the dictionaries (I18n.error_message, Rails' key chain), looked
    # up now, in the current locale. options carry the limit: count: an
    # Integer (length, which picks the plural form), count_text:
    # numericality's limit as written ("1.5": no plural form). A text's
    # %{value} is the attribute's value, as Rails passes it.
    def add_message(record, type, options = {})
      add_message_on(record, @attr, type, options)
    end

    # add_message for the attribute `target` (confirmation's
    # `password_confirmation`); %{value} is still this rule's value.
    def add_message_on(record, target, type, options)
      errors = record.errors
      value = record.validated_value__rule(@attr)
      value = given_number(record, value) if @kind == :numericality
      given = @messages.key?(:message) ? @messages[:message] : @messages[type]
      detail = error_options(options, value)
      said = type
      case given
      when String
        text = I18n.error_text(errors.model_key, target, given, options, Cast.str(value))
        return add_text(record, target, type, detail, text)
      when Symbol
        if Validator.lifted_name?(given)
          data = message_data(errors.model_key, target, options, value)
          return add_text(record, target, type, detail, record.validation_message__rule(given, data))
        end
        said = given
      end
      add_text(record, target, type, detail,
               I18n.error_message(errors.model_key, target, said, options, Cast.str(value)))
    end

    # The options of the error, as Rails' validator of the rule gives them to
    # errors.add: the limit and, where the rule looks at the value itself, the
    # value.
    def error_options(options, value)
      out = Errors::NO_OPTIONS.dup
      options.each { |key, given| out[key] = given unless key == :count_text || key == :limit }
      out[:value] = value if SHOWS_VALUE.include?(@kind)
      out[:count] = options[:limit] if options.key?(:limit)
      out
    end

    # What Rails gives a message: lambda beside the record.
    def message_data(model_key, target, options, value)
      data = { model: [I18n.human_model_name(model_key), nil, 0, true, 0.0][0] }
      data[:attribute] = I18n.human_attribute_name(model_key, target.to_s)
      data[:value] = value
      data[:count] = options[:count] if options.key?(:count)
      data[:count] = options[:count_text] if options.key?(:count_text)
      data
    end

    # Adds an error with that text to target, or raises StrictValidationFailed
    # with its full message for a strict: rule.
    def add_text(record, target, type, options, text)
      errors = record.errors
      raise StrictValidationFailed, I18n.full_message(errors.model_key, target, text) if @strict

      errors.add_made__errors(target, type, options, text)
      nil
    end

    # Rails' ConfirmationValidator: nothing to check while the confirmation
    # is nil; else it must equal the value (ignoring case when
    # case_sensitive: false), or `<attr>_confirmation` gets "doesn't match
    # <Attr>".
    def check_confirmation(record, value)
      confirmed = record.read_attribute(@confirm_attr)
      return nil if confirmed.nil?

      given = Cast.str(confirmed)
      same = false
      unless value.nil?
        text = Cast.str(value)
        same = @case_sensitive ? text == given : text.downcase == given.downcase
      end
      return nil if same

      human = I18n.human_attribute_name(record.errors.model_key, @attr.to_s)
      add_message_on(record, @confirm_attr, :confirmation, { attribute: human })
    end

    # Rails' ComparisonValidator: a blank value is "can't be blank"; else
    # each check, in COMPARISONS order, against its attribute's value or
    # its literal. Values that do not compare (a number with a String, or
    # with nil) add Ruby's "comparison of Integer with String failed".
    def check_comparison(record, value, blank)
      if blank
        add_message(record, :blank)
        return nil
      end
      COMPARISONS.each do |check|
        next unless @compare_attrs.key?(check) || @compare_values.key?(check)

        other = @compare_values[check]
        other = record.validation_value__rule(@compare_attrs[check]) if @compare_attrs.key?(check)
        order = Validator.compare(value, other)
        if order.nil?
          text = "comparison of #{Validator.type_name(value)} with #{Validator.type_name(other)} failed"
          add_text(record, @attr, text, Errors::NO_OPTIONS, text)
          next
        end
        next unless Validator.comparison_failed?(check, order)

        add_message(record, check, { count_text: Cast.str(other), limit: other })
      end
      nil
    end

    # -1, 0 or 1 for two values of one kind (numbers, Strings, Dates,
    # Times), UNORDERED when a number is NaN (every comparison false, as
    # Ruby's), nil when they do not compare. Integers compare as Integers,
    # never through Float (two large ones stay apart).
    # A BigDecimal (an exact_decimal attribute) compares with any number by
    # the decimal digits of both (D187).
    def self.compare(a, b)
      return DecimalUnits.compare_digits(a, b) if DecimalUnits.other_number?(a) && !b.nil? && Validator.number?(b)
      return DecimalUnits.compare_digits(a, b) if DecimalUnits.other_number?(b) && !a.nil? && Validator.number?(a)

      case a
      when Time
        case b
        when Time then return Validator.order_of(a < b, a > b)
        end
      when Integer
        case b
        when Integer then return Validator.order_of(a < b, a > b)
        when Float
          return UNORDERED if b.nan?

          return Validator.order_of(a < b, a > b)
        end
      when Float
        case b
        when Integer
          return UNORDERED if a.nan?

          return Validator.order_of(a < b, a > b)
        when Float
          return UNORDERED if a.nan? || b.nan?

          return Validator.order_of(a < b, a > b)
        end
      when String
        case b
        when String then return Validator.order_of(a < b, a > b)
        end
      when Date
        case b
        when Date then return Validator.order_of(a < b, a > b)
        end
      end
      nil
    end

    # An Integer, a Float or a BigDecimal.
    def self.number?(value)
      case value
      when Integer, Float then true
      else DecimalUnits.other_number?(value)
      end
    end

    # compare's answer for NaN: only other_than passes against it.
    UNORDERED = 2

    # Whether a value that compares as `order` (compare's) fails `check`.
    def self.comparison_failed?(check, order)
      return check != :other_than if order == UNORDERED

      case check
      when :greater_than then order <= 0
      when :greater_than_or_equal_to then order < 0
      when :equal_to then order != 0
      when :less_than then order >= 0
      when :less_than_or_equal_to then order > 0
      else order == 0
      end
    end

    def self.order_of(less, greater)
      return -1 if less
      return 1 if greater

      0
    end

    # The class name Ruby's "comparison of X with Y failed" gives.
    def self.type_name(value)
      case value
      when nil then "nil"
      when Time then "Time"
      when Integer then "Integer"
      when Float then "Float"
      when String then "String"
      when Date then "Date"
      when true then "true"
      when false then "false"
      when Numeric then "BigDecimal"
      else "Object"
      end
    end

    # Rails' LengthValidator order: is:, then minimum:, then maximum:.
    def check_length(record, value)
      length_faults(value.nil? ? -1 : record.validated_size__rule(@attr, value)).each do |fault|
        count = fault == :wrong_length ? @exact_length : (fault == :too_short ? least_length : @maximum)
        add_message(record, fault, { count: count })
      end
      nil
    end

    # The messages a value's length breaks; size is -1 for nil. nil breaks
    # every limit but a maximum: with no allow_nil: and no allow_blank: beside
    # it, as in Rails.
    def length_faults(size)
      out = Array.new(0) { :too_short }
      out << :wrong_length if @exact_length >= 0 && size != @exact_length
      out << :too_short if least_length >= 0 && size < least_length
      out << :too_long if @maximum >= 0 && (size > @maximum || (size < 0 && @nil_said))
      out
    end

    # minimum:, or the 1 that `allow_blank: false` stands for beside a
    # maximum: alone.
    def least_length = @minimum < 0 && @blank_refused && @exact_length < 0 ? 1 : @minimum

    # Whether `value` is in the in: list or Range. A String matches a
    # String, a number a number (an Integer column's "3" from a form is
    # already 3). Of a list, each item has to be in it, as in Rails.
    def listed?(value)
      case value
      when Array
        value.each { |item| return false unless member?(item) }
        true
      else member?(value)
      end
    end

    def member?(value)
      return Validator.in_range?(@ranges[:in], value) if @ranges.key?(:in)

      @in_list.each { |item| return true if Validator.same?(item, value) }
      false
    end

    # Ruby's == for what a list holds.
    def self.same?(item, value)
      case item
      when nil then value.nil?
      when true then value == true
      when false then value == false
      when Model then item == value
      else !value.nil? && Validator.compare(value, item) == 0
      end
    end

    # Ruby's cover? for the ends of a Range that are numbers, Dates or Times,
    # its include? for Strings (`("a".."c")` has no "bb"), as Rails asks.
    def self.in_range?(range, value)
      from = Validator.range_begin(range)
      to = Validator.range_end(range)
      open = Validator.range_open?(range)
      return false if value.nil?
      return Validator.in_text_range?(from.to_s, to.to_s, open, value) if from.is_a?(String) && to.is_a?(String)

      unless from.nil?
        order = Validator.compare(value, from)
        return false if order.nil? || order == UNORDERED || order < 0
      end
      return true if to.nil?

      order = Validator.compare(value, to)
      return false if order.nil? || order == UNORDERED

      open ? order < 0 : order <= 0
    end

    def self.in_text_range?(from, to, open, value)
      return false unless value.is_a?(String)

      text = from
      while text.size <= to.size
        return !open && value == text if text == to
        return true if value == text

        text = text.succ
      end
      false
    end

    # with: must match and without: must not, on the value as a String, nil
    # as "" (Rails).
    def check_format(record, value)
      add_message(record, :invalid) if refuses_text?(value)
      nil
    end

    # What numericality asks about: the value as it was assigned, "12abc" or
    # 3.7 in an integer column, as in Rails (Model#number_given__cast), whatever
    # a reader the model wrote makes of it.
    def given_number(record, value)
      return value if @of_column

      stored = record.read_attribute(@attr)
      stored.nil? ? value : record.number_given__cast(@attr, stored)
    end

    # Rails' NumericalityValidator: not a number stops the rule, then
    # only_integer, then every failing comparison. A String is parsed as a
    # number (" 12 ", "-3", "1.5e2", "1_000"); only_integer takes an Integer
    # or an integer String ("12", "-3"), so a Float fails it as Rails' does.
    def check_number(record, value)
      return check_exact_number(record, value) if DecimalUnits.other_number?(value)

      unless Validator.numeric?(value) && !(@only_numeric && value.is_a?(String))
        add_message(record, :not_a_number)
        return nil
      end
      if @only_integer && !Validator.integer_value?(value)
        add_message(record, :not_an_integer)
        return nil
      end
      number = Validator.number_from(value)
      scale = @of_column ? -1 : record.number_scale__cast(@attr, record.read_attribute(@attr))
      case number
      when Float then number = Cast.round_digits(number, scale) if scale >= 0 && number.finite?
      end
      NUMBER_LIMITS.each do |check|
        next unless past_limit?(check, number)

        add_message(record, check, { count_text: @limit_texts[check], limit: @compare_values[check] })
      end
      check_parity_and_range(record, number)
    end

    # Whether the number fails the rule's limit of that name; NaN fails all
    # but other_than:.
    def past_limit?(check, number)
      return false unless @limit_texts.key?(check)

      order = Validator.compare(number, @compare_values[check])
      !order.nil? && Validator.comparison_failed?(check, order)
    end

    # numericality's odd:, even: and in:, in Rails' order, after the limits.
    def check_parity_and_range(record, value)
      refused_parities(value).each { |name| add_message(record, name) }
      if @ranges.key?(:in) && !Validator.in_range?(@ranges[:in], Validator.number_from(value))
        add_message(record, :in, { count_text: Validator.range_text(@ranges[:in]), limit: @ranges[:in] })
      end
      nil
    end

    # Those of odd: and even: that the value, as an Integer, is not.
    def refused_parities(value)
      return @parity if @parity.empty?

      odd = Validator.whole_of(value).odd?
      @parity.select { |name| (name == :odd) != odd }
    end

    # A number, or the one a String is, with a Float's 15 digits that Rails
    # compares by (0.1 + 0.2 is 0.3).
    def self.number_from(value)
      case value
      when String
        text = value.strip.delete("_")
        Validator.integer_text?(text) ? text.to_i : Validator.significant(text.to_f)
      when Float then Validator.significant(value)
      else value
      end
    end

    # `f` rounded to 15 significant digits.
    def self.significant(f)
      return f if !f.finite? || f.to_s.size < 17

      d = NumberHelper.parse_text(f.to_s)
      return f if d.nil? || d.digits.size <= 15 || d.point > 15

      Cast.round_digits(f, 15 - d.point)
    end

    # The value's whole part, which odd: and even: ask about.
    def self.whole_of(value)
      number = Validator.number_from(value)
      case number
      when Integer then number
      when Float then number.finite? ? number.to_i : 0
      else Cast.str(number).to_i
      end
    end

    def self.range_text(range)
      "#{Cast.str(Validator.range_begin(range))}#{Validator.range_open?(range) ? "..." : ".."}" \
        "#{Cast.str(Validator.range_end(range))}"
    end

    # check_number of a BigDecimal (an exact_decimal attribute, D187): each
    # limit is compared by its decimal text, so none is rounded to a Float.
    # A NaN or an Infinity is not a number.
    def check_exact_number(record, value)
      d = DecimalUnits.digits_of(value)
      if d.nil?
        add_message(record, :not_a_number)
        return nil
      end
      if @only_integer && !DecimalUnits.fits?(d, 0)
        add_message(record, :not_an_integer)
        return nil
      end
      NUMBER_LIMITS.each do |check|
        next unless @limit_texts.key?(check)

        text = @limit_texts[check]
        order = DecimalUnits.compare_digits(value, text)
        failed = case check
                 when :greater_than then order != 1
                 when :greater_than_or_equal_to then order == -1
                 when :equal_to then order != 0
                 when :less_than then order != -1
                 when :less_than_or_equal_to then order == 1
                 else order == 0
                 end
        add_message(record, check, { count_text: text }) if failed
      end
      check_parity_and_range(record, value)
    end

    # The limits in the order check_number tests them.
    NUMBER_LIMITS = [:greater_than, :greater_than_or_equal_to, :equal_to, :less_than, :less_than_or_equal_to,
                     :other_than].freeze

    def self.numeric?(value)
      case value
      when Integer then true
      when Float then true
      when String then Validator.number_text?(value.strip)
      else false
      end
    end

    def self.integer_value?(value)
      case value
      when Integer then true
      when String then Validator.integer_text?(value)
      else false
      end
    end

    def self.number_of(value)
      case value
      when Integer then value.to_f
      when Float then value
      when String then value.strip.to_f
      else 0.0
      end
    end

    # "12", "-3", "+7": a sign, then digits only.
    def self.integer_text?(text)
      i = text.start_with?("+") || text.start_with?("-") ? 1 : 0
      return false if i >= text.size

      while i < text.size
        ch = text[i, 1]
        return false unless ch >= "0" && ch <= "9"

        i += 1
      end
      true
    end

    # A decimal number as Ruby's Float() reads one: a sign, digits with an
    # optional fraction (".5" and "5.0", not "5."), an optional exponent, and
    # a `_` between two digits.
    def self.number_text?(given)
      return false if given.include?("_") && !grouped_digits?(given)

      text = given.delete("_")
      i = text.start_with?("+") || text.start_with?("-") ? 1 : 0
      digits = 0
      while i < text.size && text[i, 1] >= "0" && text[i, 1] <= "9"
        digits += 1
        i += 1
      end
      if i < text.size && text[i, 1] == "."
        i += 1
        fraction = 0
        while i < text.size && text[i, 1] >= "0" && text[i, 1] <= "9"
          fraction += 1
          i += 1
        end
        return false if fraction == 0

        digits += fraction
      end
      return false if digits == 0

      if i < text.size && (text[i, 1] == "e" || text[i, 1] == "E")
        i += 1
        i += 1 if i < text.size && (text[i, 1] == "+" || text[i, 1] == "-")
        exponent = 0
        while i < text.size && text[i, 1] >= "0" && text[i, 1] <= "9"
          exponent += 1
          i += 1
        end
        return false if exponent == 0
      end
      i == text.size
    end

    # Whether each `_` stands between two digits.
    def self.grouped_digits?(text)
      last = text.size - 1
      text.each_char.with_index do |ch, i|
        next unless ch == "_"
        return false if i == 0 || i == last || !digit?(text[i - 1, 1]) || !digit?(text[i + 1, 1])
      end
      true
    end

    def self.digit?(ch) = ch >= "0" && ch <= "9"

    # The white space beyond ASCII that Ruby's [[:space:]] has.
    WIDE_SPACES = "\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a" \
                  "\u2028\u2029\u202f\u205f\u3000"

    # Rails' blank?: nil, false, a String of white space only, an empty
    # Array or Hash, a relation without records.
    def self.blank?(value)
      case value
      when nil, false then true
      when String then blank_text?(value)
      when Array then value.empty?
      when Hash then value.empty?
      when Relation then value.collection_size__rule == 0
      else false
      end
    end

    def self.blank_text?(value)
      text = value.to_s # NOTES rule 62
      return true if Cast.blank_text?(text)
      # The first byte tells for most text: it is no space, or starts one of
      # WIDE_SPACES.
      first = text.getbyte(0).to_i
      return false if first > 32 && ![0xc2, 0xe1, 0xe2, 0xe3].include?(first)
      return false unless text.valid_encoding?

      text.each_char { |ch| return false unless WIDE_SPACES.include?(ch) || Cast.blank_text?(ch) }
      true
    end

    def self.length_of(value)
      case value
      when String then value.size
      when Array then value.size
      when Hash then value.size
      when Relation then value.collection_size__rule
      else value.to_s.size
      end
    end
  end
end
