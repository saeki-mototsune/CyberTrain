# cybertrain/active_model: the bases of an application's validators, the
# exceptions of a model's attributes and the types that cast a value, by
# Rails' names (docs/design.md D267). gen/app.rb requires it when a file of
# the application names one.
require "cybertrain/cast"
require "cybertrain/errors"
require "cybertrain/exception_lineage"
require "cybertrain/model/record_errors"
require "cybertrain/rails_error_names"
require "cybertrain/validator"

# As cybertrain/active_record does: an application may require this file alone.
Cybertrain::RailsErrorNames::OWN.each { |name, own| Cybertrain::ExceptionLineage::OTHER_NAMES[name] = own }

# Rails' namespace of the validations, as far as CyberTrain has it.
# @api public
module ActiveModel
  # {Cybertrain::RecordValidator} by Rails' name:
  # `class GoodnessValidator < ActiveModel::Validator`.
  # @api public
  class Validator < Cybertrain::RecordValidator
  end

  # {Cybertrain::EachValidator} by Rails' name:
  # `class EmailValidator < ActiveModel::EachValidator`.
  # @api public
  class EachValidator < Cybertrain::EachValidator
  end

  # @api public
  Errors = Cybertrain::Errors
  # @api public
  Error = Cybertrain::AttributeError
  # @api public
  MissingAttributeError = Cybertrain::MissingAttributeError
  # @api public
  UnknownAttributeError = Cybertrain::UnknownAttributeError
  # @api public
  StrictValidationFailed = Cybertrain::StrictValidationFailed
  # @api public
  ValidationError = Cybertrain::ValidationError

  # What a class with `include ActiveModel::Model` has is {Cybertrain::FormObject}'s:
  # gen reads the line and gives the class that superclass. The modules hold
  # nothing, and in a file that gen does not read the line does nothing.
  # @api public
  module Model
  end

  # {Model} by its other name.
  # @api public
  module API
  end

  # The validations of {Model} alone: `new` takes no values.
  # @api public
  module Validations
    # `before_validation` and `after_validation`.
    # @api public
    module Callbacks
    end
  end

  # `attribute :name, :type, default:`.
  # @api public
  module Attributes
  end

  # The types an application casts a value with outside a model
  # (`ActiveModel::Type::Boolean.new.cast(params[:all])`); nil for nil. They
  # take no `limit:`, `precision:` or `scale:`.
  # @api public
  module Type
    # @api public
    class Boolean
      FALSE_TEXTS = %w[0 f F false FALSE off OFF].freeze

      # false for false, 0 and the texts of {FALSE_TEXTS}, nil for nil and "",
      # true for the rest, as in Rails. (A boolean attribute of a model is
      # true for "1", "true", "t", "on" and "yes" alone.)
      # @return [Boolean, nil]
      # @api public
      def cast(value)
        case value
        when nil then nil
        when false then false
        when ::Integer then value != 0
        when ::String then value == "" ? nil : !FALSE_TEXTS.include?(value)
        when ::Symbol then !FALSE_TEXTS.include?(value.to_s)
        else true
        end
      end
    end

    # @api public
    class Integer
      # @return [Integer, nil]
      # @api public
      def cast(value) = Cybertrain::Cast.int_or_nil(value)
    end

    # @api public
    class Float
      # 1.0 for true, 0.0 for false, and "NaN", "Infinity" and "-Infinity"
      # as the numbers they name.
      # @return [Float, nil]
      # @api public
      def cast(value)
        case value
        when true then 1.0
        when false then 0.0
        when "NaN" then ::Float::NAN
        when "Infinity" then ::Float::INFINITY
        when "-Infinity" then -::Float::INFINITY
        else Cybertrain::Cast.float_or_nil(value)
        end
      end
    end

    # @api public
    class String
      # The text, "t" for true and "f" for false; nil only for nil.
      # @return [String, nil]
      # @api public
      def cast(value)
        case value
        when nil then nil
        when true then "t"
        when false then "f"
        else "#{value}"
        end
      end
    end

    # @api public
    class Date
      # nil for text that is no `YYYY-MM-DD` date or a time that starts with one.
      # @return [Date, nil]
      # @api public
      def cast(value) = Cybertrain::Cast.date_or_nil(value)
    end

    # @api public
    class DateTime
      # nil for text that is no ISO 8601 or RFC 2822 time.
      # @return [Time, nil]
      # @api public
      def cast(value) = Cybertrain::Cast.time_or_nil(value)
    end
  end
end
