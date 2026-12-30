require "cybertrain/active_model"
require "cybertrain/cast"
require "cybertrain/model/record_errors"
require "cybertrain/permitted_params"
require "cybertrain/validated"

module Cybertrain
  # What a class of the application inherits from once it has `include
  # ActiveModel::Model` (or API, Validations, Attributes,
  # Validations::Callbacks): gen writes that, with the readers, the writers
  # and the tables of names, in gen/forms (docs/design.md D274). It has the
  # validations of {Validated} and no table.
  # @example
  #   class Signup
  #     include ActiveModel::Model
  #     include ActiveModel::Attributes
  #
  #     attribute :email, :string
  #     attribute :terms, :boolean, default: false
  #     validates :email, presence: true
  #   end
  #
  #   Signup.new(params.expect(signup: [:email, :terms])).valid?
  # @api public
  class FormObject < Validated
    # An attribute's name for people: `activemodel.attributes.<form>.<attr>`,
    # else the attribute humanized.
    # @return [String]
    # @api public
    def self.human_attribute_name(attr, options = {})
      I18n.human_attribute_name(Cybertrain::Inflector.underscore(self.name), attr)
    end

    # Declares an attribute with a type, cast as Rails casts it: :string,
    # :immutable_string, :binary, :integer, :big_integer, :float, :decimal (a
    # Float), :boolean, :date, :datetime, or none for any value. A lambda's
    # default is asked for each object. `spin run gen` reads the line; at run
    # time it does nothing.
    # @param name [Symbol]
    # @return [nil]
    # @api public
    def self.attribute(name, type = nil, default: nil) = nil

    # @param attrs [Hash, Params, nil] a value for each writer; a name without
    #   a public one is refused, as are parameters nothing permitted
    # @raise [UnknownAttributeError]
    # @raise [ForbiddenAttributesError]
    # @api public
    def initialize(attrs = nil)
      super()
      start_attributes__form
      return if attrs.nil?
      raise ArgumentError, "wrong number of arguments (given 1, expected 0)" unless mass_assigned__form?

      assign_attributes(attrs)
    end

    # `form.dup` has errors and attributes of its own.
    # @api private
    def initialize_dup(other)
      super
      @errors = nil
      @validation_context = nil
      @kept_values__rule = nil
      start_copy__form
    end

    # Calls the writer of each pair.
    # @param attrs [Hash, Params]
    # @raise [UnknownAttributeError]
    # @raise [ForbiddenAttributesError]
    # @api public
    def assign_attributes(attrs)
      unless mass_assigned__form?
        raise NoMethodError, "undefined method 'assign_attributes' for an instance of #{model_name}"
      end

      PermittedParams.assignable(attrs).each { |key, value| write_attribute(key.to_s.to_sym, value) }
      self
    end

    # @api public
    def attributes=(attrs)
      assign_attributes(attrs)
    end

    # false: a form object is never saved. An application that keeps what it
    # edits elsewhere writes its own.
    # @return [Boolean]
    # @api public
    def persisted? = false

    # @return [Array<Object>, nil] the id alone, nil without one
    # @api public
    def to_key = key_values__form

    # @return [String, nil] the id as a path has it, nil unless {#persisted?}
    # @api public
    def to_param
      key = to_key
      return nil if key.nil? || !persisted?

      key.map { |part| "#{part}" }.join("-")
    end

    # {#valid?}
    # @api public
    def validate(context = nil) = valid?(context)

    # {#valid?}, raising {ValidationError} instead of returning false.
    # @param context [Symbol, nil]
    # @return [true]
    # @raise [ValidationError]
    # @api public
    def validate!(context = nil)
      raise ValidationError.new(self) unless valid?(context)

      true
    end

    # @return [Symbol, nil] nil outside of a validation, and in one without a
    #   context
    # @api public
    def validation_context = @validation_context == :"" ? nil : @validation_context

    # --- what gen/forms overrides -------------------------------------------

    # @api private
    def dom_key__form = to_key

    # Gives the attributes their defaults.
    # @api private
    def start_attributes__form = nil

    # Gives a copy its own texts and lists, as Rails' attributes do.
    # @api private
    def start_copy__form = nil

    # Whether `new` and assign_attributes take values: with ActiveModel::Model
    # or API.
    # @api private
    def mass_assigned__form? = true

    # [id] in a class with a method `id`.
    # @api private
    def key_values__form = nil

    # @api private
    def write_attribute(name, value)
      raise UnknownAttributeError.new(self, "#{name}")
    end

    # @api private
    def validation_condition?(name)
      raise ArgumentError, "unknown condition :#{name} in #{model_name} (run `spin run gen`)"
    end

    # What a rule reads. A name that gen refused in no line (`validates(name,
    # ...)` in a loop) raises here, as in Rails, instead of passing as nil.
    # @api private
    def validated_value__rule(name)
      return call_view_method(name) if attribute_or_method?(name)

      raise NoMethodError, "undefined method '#{name}' for an instance of #{model_name}"
    end

    # A form's own public methods come before these.
    # @api private
    def call_view_method(name)
      case name
      when :persisted? then persisted?
      when :to_param then to_param
      when :model_name then model_name
      end
    end

    # @api private
    def attribute_or_method?(name)
      case name
      when :persisted?, :to_param, :model_name then true
      else false
      end
    end

    # What `raise ActiveRecord::RecordInvalid, form` makes. Spinel gives a
    # parameter of an exception the types that `new` calls have, and counts
    # none of `raise`; without this one it takes no form.
    # @api private
    def record_invalid__form = RecordInvalid.new(self)
  end

  # Rails' casts of an `attribute` line, which are not a column's: a
  # boolean is true for any text but those of ActiveModel::Type::Boolean, a
  # string is "t" for true. A decimal is a Float, as a model's.
  # @api private
  module FormCast
    BOOLEAN = ActiveModel::Type::Boolean.new
    STRING = ActiveModel::Type::String.new
    FLOAT = ActiveModel::Type::Float.new

    # A copy of what the attribute without a type holds.
    def self.copy(value)
      case value
      when Array, Hash, String then value.dup
      else value
      end
    end

    def self.boolean(value) = BOOLEAN.cast(value)
    def self.string(value) = STRING.cast(value)
    def self.float(value) = FLOAT.cast(value)
    def self.decimal(value) = Cast.float_or_nil(value)
    def self.integer(value) = Cast.int_or_nil(value)
    def self.date(value) = Cast.date_or_nil(value)
    def self.datetime(value) = Cast.time_or_nil(value)
  end
end
