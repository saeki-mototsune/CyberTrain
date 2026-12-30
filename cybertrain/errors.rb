require "cybertrain/i18n"

module Cybertrain
  # Validation messages of one record, keyed by attribute (ActiveModel::Errors).
  # Every model has one, {Model#errors}, cleared and refilled by
  # {Model#valid?}.
  #
  # Keys are the Symbols the validations use (`:title`); a String key is a
  # different key. In a template: `article.errors.any?`,
  # `article.errors.full_messages`, `article.errors[:title]`.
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
      # Seeded with its element types, then emptied (spikes/NOTES.md rule 9).
      @messages = { base: Array.new(0) { "" } }
      @messages.delete(:base)
    end

    # Adds a message for an attribute; `:base` for the record as a whole. A
    # Symbol is a key of `errors.messages`, looked up as the rules' own
    # messages are (`errors.add(:slug, :blank)`); the options fill its
    # `%{...}`, `count:` picking the plural form too. `%{value}` is the
    # record's value of the attribute. The options alone are `:invalid`'s:
    # `errors.add(:slug, message: "is in use")`.
    # @example
    #   before_validation { |r| r.errors.add(:base, "Pick a date") if r.starts_on.nil? }
    # @param attr [Symbol]
    # @param message [String, Symbol, Hash] e.g. `"is taken"`, shown after the
    #   humanized attribute by {#full_messages}; `:invalid` when left out
    # @param options [Hash{Symbol => Object}] with a Symbol, `message:` says it
    #   in other words: `errors.add(:slug, :taken, message: "is in use")`
    # @return [nil]
    # @raise [ArgumentError] for a `message:` that is no String or Symbol
    # @api public
    def add(attr, message = :invalid, options = {})
      text = +""
      case message
      when Symbol then text << text_of__add(attr, message, options)
      when Hash
        given = NO_OPTIONS.dup
        message.each { |key, value| given[key] = value }
        text << text_of__add(attr, :invalid, given)
      else text << message.to_s
      end
      list = @messages[attr]
      if list.nil?
        @messages[attr] = [text]
      else
        list << text
      end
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

    # Puts one message in place of whatever the attribute has: what a
    # malformed assigned value says instead of the messages about the empty
    # value it was cast to (Model#add_malformed_errors__cast, D188).
    # @api private
    def replace_messages__cast(attr, message)
      @messages[attr] = [message]
      nil
    end

    # @param attr [Symbol]
    # @return [Array<String>] the messages for that attribute, `[]` if none
    # @api public
    def [](attr)
      list = @messages[attr]
      list.nil? ? Array.new(0) { "" } : list
    end

    # @return [Boolean] true when there is at least one message
    # @api public
    def any?
      !@messages.empty?
    end

    # @return [Boolean] true when there are no messages
    # @api public
    def empty?
      @messages.empty?
    end

    # @return [Integer] the number of messages, over every attribute
    # @api public
    def count
      n = 0
      @messages.each_value { |list| n += list.size }
      n
    end

    # Removes every message.
    # @return [nil]
    # @api public
    def clear
      @messages.clear
      nil
    end

    # @param attr [Symbol]
    # @return [Boolean] true when the attribute has a message
    # @api public
    def key?(attr)
      @messages.key?(attr)
    end

    # @return [Array<Symbol>] the attributes that have messages, in the
    #   order they were first added
    # @api public
    def keys
      @messages.keys
    end

    # The model's dictionary key (`"post"`), `""` for an Errors made
    # without one.
    # @return [String]
    # @api public
    def model_key = @model_key

    # "Title can't be blank": each message through `errors.format` with the
    # attribute's human name ({I18n.full_message}), in the current locale:
    # `activerecord.attributes.<model>.<attr>`, else the attribute
    # humanized (`:article_id` gives `"Article ..."`). A `:base` message
    # stands alone, as in Rails.
    # @example
    #   @article.errors.full_messages.join(", ")
    # @return [Array<String>]
    # @api public
    def full_messages
      out = Array.new(0) { "" }
      key = @model_key
      @messages.each do |attr, list|
        list.each { |message| out << I18n.full_message(key, attr, message) }
      end
      out
    end

    # The messages alone, without the record and its attributes.
    # @return [String]
    # @api public
    def inspect
      texts = Array.new(0) { "" }
      each { |attr, message| texts << "#<ActiveModel::Error attribute=#{attr}, message=#{message}>" }
      "#<ActiveModel::Errors [#{texts.join(", ")}]>"
    end

    # Yields every message with its attribute.
    # @yieldparam attr [Symbol]
    # @yieldparam message [String]
    # @api public
    def each
      @messages.each do |attr, list|
        list.each { |message| yield attr, message }
      end
    end
  end
end
