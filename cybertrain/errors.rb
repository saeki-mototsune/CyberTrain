require "json"
require "cybertrain/i18n"

module Cybertrain
  # Raised by a rule declared with `strict: true`, and by {Errors#add} with it,
  # instead of adding the message to the record's errors; the message is the
  # full message (`"Name can't be blank"`), as Rails'
  # ActiveModel::StrictValidationFailed.
  # @api public
  class StrictValidationFailed < StandardError
  end

  # One error of a record, as Rails' ActiveModel::Error: what {Errors#each}
  # gives. The message is the text in the locale the error was added in.
  # @api public
  class AttributeError
    # The options of errors.add that are no detail of the error.
    # @api private
    NO_DETAIL = [:message, :if, :unless, :on, :allow_nil, :allow_blank, :strict].freeze

    # @return [Symbol] `:title`, or `:base` for the record as a whole
    # @api public
    attr_reader :attribute
    # @return [Symbol, String] `:blank`, `:too_short`; the text itself where
    #   errors.add was given one
    # @api public
    attr_reader :type
    # @return [Hash{Symbol => Object}] what errors.add was given beside the
    #   type: `{ count: 8 }`
    # @api public
    attr_reader :options
    # @return [String] `"can't be blank"`
    # @api public
    attr_reader :message
    # {#message}, for {Errors}' own methods. There Spinel does not know the
    # element's class from the start, and `error.message` would take in the
    # `message` of every exception, Net::SMTP's among them: an application
    # with cybertrain/mailer then compiled twice as many methods, and was
    # refused for a Hash elsewhere.
    # @api private
    def text__errors = @message

    # @api private
    def initialize(model_key, attribute, type, options, message)
      @model_key = model_key
      @attribute = attribute
      @type = type
      @options = options
      @message = message
    end

    # "Title can't be blank", through `errors.format` with the attribute's
    # human name ({I18n.full_message}), in the current locale. A `:base`
    # message stands alone.
    # @return [String]
    # @api public
    def full_message = I18n.full_message(@model_key, @attribute, @message)

    # `{ error: :too_short, count: 8 }`, an entry of {Errors#details}.
    # @return [Hash{Symbol => Object}]
    # @api public
    def details
      out = { error: [@type, 0, 0.0, true, nil][0] }
      @options.each { |key, value| out[key] = value unless NO_DETAIL.include?(key) }
      out
    end

    # Whether the error is one of that attribute, of that type and with those
    # options, as far as they are given.
    # @param attribute [Symbol]
    # @param type [Symbol, String, nil]
    # @param options [Hash{Symbol => Object}]
    # @return [Boolean]
    # @api public
    def match?(attribute, type = nil, **options)
      return false unless @attribute == attribute.to_sym && (type.nil? || @type == type)

      options.all? { |key, value| @options.key?(key) && @options[key] == value }
    end

    # Whether that is the whole of the error: no option is left out.
    # @return [Boolean]
    # @api public
    def strict_match?(attribute, type, **options)
      return false unless @attribute == attribute.to_sym && @type == type

      shown = details
      shown.size == options.size + 1 && options.all? { |key, value| shown.key?(key) && shown[key] == value }
    end

    # @return [String]
    # @api public
    def inspect = "#<ActiveModel::Error attribute=#{@attribute}, type=#{@type}, message=#{@message}>"

    # The same error under another attribute.
    # @api private
    def moved_to__errors(model_key, attribute)
      AttributeError.new(model_key, attribute, @type, @options, @message)
    end
  end

  # The errors of one record (ActiveModel::Errors), in the order they were
  # added. Every model has one, {Model#errors}, cleared and refilled by
  # {Model#valid?}.
  #
  # An attribute is a Symbol; a String names the same one. In a template:
  # `article.errors.any?`, `article.errors.full_messages`,
  # `article.errors[:title]`, `article.errors.each do |error|`.
  # @api public
  class Errors
    # No options, a Hash that takes a value of any kind.
    # @api private
    NO_OPTIONS = { message: ["", :x, 0, 0.0, true, nil][0] }
    NO_OPTIONS.delete(:message)

    # @param model_key [String] the model's dictionary key
    #   (`Inflector.underscore(model_name)`: `"post"`), which
    #   {#full_messages} names attributes by; {Model#errors} passes it
    # @param record [Model, FormObject, nil] whose errors they are: what
    #   `%{value}` of a text is read from
    def initialize(model_key = "", record = nil)
      @model_key = model_key
      @record = record
      # Seeded with its element type, then emptied (spikes/NOTES.md rule 9).
      @list = [AttributeError.new("", :base, :invalid, NO_OPTIONS, "")]
      @list.clear
    end

    # Adds an error to an attribute; `:base` for the record as a whole. A
    # Symbol is a key of `errors.messages`, looked up as the rules' own
    # messages are (`errors.add(:slug, :blank)`); the options fill its
    # `%{...}`, `count:` picking the plural form too. `%{value}` is the
    # record's value of the attribute. The options alone are `:invalid`'s:
    # `errors.add(:slug, message: "is in use")`. `strict: true` raises
    # {StrictValidationFailed} instead.
    # @example
    #   before_validation { |r| r.errors.add(:base, "Pick a date") if r.starts_on.nil? }
    # @param attr [Symbol, String]
    # @param message [String, Symbol, Hash] e.g. `"is taken"`, shown after the
    #   humanized attribute by {#full_messages}; `:invalid` when left out
    # @param options [Hash{Symbol => Object}] with a Symbol, `message:` says it
    #   in other words: `errors.add(:slug, :taken, message: "is in use")`
    # @return [AttributeError] the error added
    # @raise [ArgumentError] for a `message:` that is no String or Symbol
    # @api public
    def add(attr, message = :invalid, options = {})
      name = attr.to_sym
      given = options
      type = [message, :invalid, ""][0]
      text = +""
      case message
      when Symbol then text << text_of__add(name, message, options)
      when Hash
        given = NO_OPTIONS.dup
        message.each { |key, value| given[key] = value }
        type = :invalid
        text << text_of__add(name, :invalid, given)
      else
        type = message.to_s
        text << message.to_s
      end
      kept = NO_OPTIONS
      unless given.empty?
        kept = NO_OPTIONS.dup
        given.each { |key, value| kept[key] = value }
      end
      error = AttributeError.new(@model_key, name, type, kept, text)
      raise StrictValidationFailed, error.full_message if kept[:strict] == true

      @list << error
      error
    end

    # The error of a rule of the framework, whose text is made already.
    # @api private
    def add_made__errors(attr, type, options, text)
      kept = NO_OPTIONS
      unless options.empty?
        kept = NO_OPTIONS.dup
        options.each { |key, value| kept[key] = value }
      end
      @list << AttributeError.new(@model_key, attr, type, kept, text)
      nil
    end

    # The text of a type. The record's value is read for a text that shows it
    # alone, as reading it may call a method of the application.
    # @api private
    def text_of__add(attr, type, options)
      text = I18n.error_template(@model_key, attr, type, options)
      record = @record
      if record.nil? || options.key?(:value) || !text.include?("%{value}")
        return I18n.error_text(@model_key, attr, text, options, nil)
      end

      value = attr == :base ? nil : record.shown_value__errors(attr)
      I18n.error_text(@model_key, attr, text, options, "#{value}")
    end

    # Puts one error in place of whatever the attribute has: what a
    # malformed assigned value says instead of the messages about the empty
    # value it was cast to (Model#add_malformed_errors__cast, D188).
    # @api private
    def replace_messages__cast(attr, type, text)
      made = AttributeError.new(@model_key, attr, type, NO_OPTIONS, text)
      at = @list.index { |error| error.attribute == attr }
      if at.nil?
        @list << made
      else
        @list = @list.reject { |error| error.attribute == attr }
        @list.insert(at, made)
      end
      nil
    end

    # @param attr [Symbol, String]
    # @return [Array<String>] the messages for that attribute, `[]` if none
    # @api public
    def [](attr)
      name = attr.to_sym
      out = Array.new(0) { "" }
      @list.each { |error| out << error.text__errors if error.attribute == name }
      out
    end

    # @return [Array<String>] {#[]}
    # @api public
    def messages_for(attr) = self[attr]

    # @return [Boolean] true when there are no errors
    # @api public
    def empty? = @list.empty?

    # @return [Boolean] {#empty?}
    # @api public
    def blank? = @list.empty?

    # @return [Integer] the number of errors, over every attribute
    # @api public
    def size = @list.size

    # @return [Integer] {#size}
    # @api public
    def length = @list.size

    # Removes every error.
    # @return [nil]
    # @api public
    def clear
      @list.clear
      nil
    end

    # Removes the errors of an attribute, those of a type alone when one is
    # given.
    # @param attr [Symbol, String]
    # @param type [Symbol, String, nil]
    # @return [Array<String>, nil] their messages, nil for none
    # @api public
    def delete(attr, type = nil, **options)
      gone = where(attr, type, **options)
      return nil if gone.empty?

      @list = @list.reject { |error| error.match?(attr, type, **options) }
      gone.map(&:text__errors)
    end

    # @param attr [Symbol, String]
    # @return [Boolean] true when the attribute has an error
    # @api public
    def key?(attr)
      name = attr.to_sym
      @list.any? { |error| error.attribute == name }
    end

    # @return [Boolean] {#key?}
    # @api public
    def include?(attr) = key?(attr)

    # @return [Boolean] {#key?}
    # @api public
    def has_key?(attr) = key?(attr)

    # @return [Array<Symbol>] the attributes that have errors, in the
    #   order they were first added
    # @api public
    def attribute_names
      out = Array.new(0) { :base }
      @list.each { |error| out << error.attribute unless out.include?(error.attribute) }
      out
    end

    # @return [Array<Symbol>] {#attribute_names}
    # @api public
    def keys = attribute_names

    # The errors of an attribute, of a type and with options when they are
    # given.
    # @example
    #   @article.errors.where(:title, :too_short).first&.options
    # @return [Array<AttributeError>]
    # @api public
    def where(attr, type = nil, **options)
      @list.select { |error| error.match?(attr, type, **options) }
    end

    # Whether that very error is there: with a Symbol, its options too
    # (`added?(:title, :too_short, count: 8)`).
    # @param attr [Symbol, String]
    # @param type [Symbol, String] a type or a message
    # @return [Boolean]
    # @api public
    def added?(attr, type = :invalid, **options)
      case type
      when Symbol then @list.any? { |error| error.strict_match?(attr, type, **options) }
      else self[attr].include?(type.to_s)
      end
    end

    # Whether the attribute has an error of that type, or with that message.
    # @return [Boolean]
    # @api public
    def of_kind?(attr, type = :invalid)
      case type
      when Symbol then !where(attr, type).empty?
      else self[attr].include?(type.to_s)
      end
    end

    # The model's dictionary key (`"post"`), `""` for an Errors made
    # without one.
    # @return [String]
    # @api public
    def model_key = @model_key

    # "Title can't be blank": {AttributeError#full_message} of each.
    # @example
    #   @article.errors.full_messages.join(", ")
    # @return [Array<String>]
    # @api public
    def full_messages = @list.map(&:full_message)

    # @return [Array<String>] {#full_messages}
    # @api public
    def to_a = full_messages

    # @param attr [Symbol, String]
    # @return [Array<String>] the full messages of one attribute
    # @api public
    def full_messages_for(attr) = where(attr).map(&:full_message)

    # The full message that a text makes for an attribute.
    # @return [String]
    # @api public
    def full_message(attr, message) = I18n.full_message(@model_key, attr.to_sym, message)

    # The text of a type for an attribute, without adding it.
    # @return [String]
    # @api public
    def generate_message(attr, type = :invalid, options = {}) = text_of__add(attr.to_sym, type, options)

    # @example
    #   @article.errors.messages   # => { title: ["can't be blank"] }
    # @return [Hash{Symbol => Array<String>}]
    # @api public
    def messages = to_hash

    # The messages by attribute, the full ones with `true`.
    # @param full_messages [Boolean]
    # @return [Hash{Symbol => Array<String>}]
    # @api public
    def to_hash(full_messages = false)
      out = { base: Array.new(0) { "" } }
      out.delete(:base)
      @list.each do |error|
        out[error.attribute] = Array.new(0) { "" } unless out.key?(error.attribute)
        out[error.attribute] << (full_messages ? error.full_message : error.text__errors)
      end
      out
    end

    # @param options [Hash{Symbol => Object}] `full_messages: true`
    # @return [Hash{Symbol => Array<String>}]
    # @api public
    def as_json(options = nil)
      full = false
      case options
      when Hash then full = options[:full_messages] == true
      end
      to_hash(full)
    end

    # @return [String]
    # @api public
    def to_json(*_args) = JSON.generate(to_hash)

    # @example
    #   @article.errors.details   # => { title: [{ error: :too_short, count: 8 }] }
    # @return [Hash{Symbol => Array<Hash>}]
    # @api public
    def details
      out = { base: [NO_OPTIONS] }
      out.delete(:base)
      @list.each do |error|
        if out.key?(error.attribute)
          out[error.attribute] << error.details
        else
          out[error.attribute] = [error.details]
        end
      end
      out
    end

    # @return [Hash{Symbol => Array<AttributeError>}]
    # @api public
    def group_by_attribute = @list.group_by(&:attribute)

    # The errors themselves.
    # @return [Array<AttributeError>]
    # @api public
    def objects = @list

    # Adds an error of another record, under `attribute:` when it is given.
    # @param error [AttributeError]
    # @return [nil]
    # @api public
    def import(error, attribute: nil)
      name = error.attribute
      name = attribute.to_sym unless attribute.nil?
      @list << error.moved_to__errors(@model_key, name)
      nil
    end

    # Adds the errors of another record.
    # @param other [Errors]
    # @return [nil]
    # @api public
    def merge!(other)
      return nil if other.equal?(self)

      other.objects.each { |error| import(error) }
      nil
    end

    # Takes the errors of another record in place of its own.
    # @param other [Errors]
    # @return [nil]
    # @api public
    def copy!(other)
      kept = other.objects.dup
      @list = Array.new(0) { AttributeError.new("", :base, :invalid, NO_OPTIONS, "") }
      kept.each { |error| import(error) }
      nil
    end

    # The messages alone, without the record and its attributes.
    # @return [String]
    # @api public
    def inspect = "#<ActiveModel::Errors [#{@list.map(&:inspect).join(", ")}]>"

    # Yields every error.
    # @example
    #   @article.errors.each { |error| puts "#{error.attribute}: #{error.message}" }
    # @yieldparam error [AttributeError]
    # @api public
    def each(&block)
      @list.each(&block)
      self
    end

    # Enumerable's methods, a line each, as in cybertrain/relation/records.rb.
    # With `include Enumerable` in a class that every model has, Spinel takes
    # the block of a `map` whose receiver it does not know for one of these,
    # and refused the scope `->(titles) { titles.map { |t| where(title: t) } }`.
    # @!group List methods
    def any?(&blk) = blk.nil? ? !@list.empty? : @list.any?(&blk)
    def none?(&blk) = blk.nil? ? @list.empty? : @list.none?(&blk)
    def one?(&blk) = blk.nil? ? @list.size == 1 : @list.one?(&blk)
    def all?(&blk) = @list.all?(&blk)
    def count(&blk) = blk.nil? ? @list.size : @list.count(&blk)
    def first(count = nil) = count.nil? ? @list.first : @list.first(count)
    def take(count) = @list.first(count)
    def drop(count) = @list.drop(count)
    def entries = @list.dup
    def map(&blk) = @list.map(&blk)
    def collect(&blk) = @list.map(&blk)
    def flat_map(&blk) = @list.flat_map(&blk)
    def collect_concat(&blk) = @list.flat_map(&blk)
    def filter_map(&blk) = @list.filter_map(&blk)
    def select(&blk) = @list.select(&blk)
    def filter(&blk) = @list.select(&blk)
    def find_all(&blk) = @list.select(&blk)
    def reject(&blk) = @list.reject(&blk)
    def partition(&blk) = @list.partition(&blk)
    def group_by(&blk) = @list.group_by(&blk)
    def sort_by(&blk) = @list.sort_by(&blk)
    def min_by(&blk) = @list.min_by(&blk)
    def max_by(&blk) = @list.max_by(&blk)
    def find(&blk) = @list.detect(&blk)
    def detect(&blk) = @list.detect(&blk)
    def find_index(&blk) = @list.index(&blk)
    def take_while(&blk) = @list.take_while(&blk)
    def drop_while(&blk) = @list.drop_while(&blk)
    def uniq(&blk) = @list.uniq(&blk)
    def sum(first = 0, &blk) = @list.sum(first, &blk)
    def to_h(&blk) = @list.to_h(&blk)
    def each_with_index(&blk) = @list.each_with_index(&blk)
    def each_with_object(memo, &blk) = @list.each_with_object(memo, &blk)
    def each_entry(&blk) = @list.each(&blk)
    def reverse_each(&blk) = @list.reverse_each(&blk)
    def each_slice(count, &blk) = @list.each_slice(count, &blk)
    def each_cons(count, &blk) = @list.each_cons(count, &blk)
    def zip(other) = @list.zip(other)
    def inject(first, &blk) = @list.inject(first, &blk)
    def reduce(first, &blk) = @list.inject(first, &blk)
    def index_by(&blk) = @list.to_h { |error| [blk.call(error), error] }
    def member?(attr) = key?(attr)
    # @!endgroup
  end
end
