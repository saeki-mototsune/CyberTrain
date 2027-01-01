require "cybertrain/db/error"

# The exceptions of the models but {Cybertrain::StaleObjectError} and
# {Cybertrain::SoleRecordExceeded}. Rails' names of them are in
# cybertrain/active_record.rb.
module Cybertrain
  # Raised by `find` and {Model#reload} when no row has the id. A
  # controller answers it with a 404 (public/404.html) unless a `rescue_from`
  # takes it.
  # @api public
  class RecordNotFound < RecordError
    # @return [String, nil] the class name of the model that was asked, nil
    #   when the exception was raised without one
    attr_reader :model
    # @return [String, nil] `"id"`, whatever the finder looked for
    attr_reader :primary_key
    # @return [Integer, nil] the one id that `find` looked for: a number,
    #   where Rails has the value as it was given; nil for text that is no
    #   number, for several ids and of the other finders
    attr_reader :id

    def initialize(message = nil, model = nil, primary_key = nil, id = nil)
      @model = model
      @primary_key = primary_key
      @id = id
      super(message)
    end
  end

  # Raised when a record loaded through `select(...)` is asked for a
  # column the select left out: its reader, {Model#read_attribute}, or a
  # belongs_to reader that needs the foreign key. The message is Rails'
  # (`missing attribute 'title' for Post`), and so is the parent.
  # @api public
  class MissingAttributeError < NoMethodError
  end

  # Raised when an attribute that {Model.attr_readonly} names is written on a
  # saved record (ActiveRecord::ReadonlyAttributeError).
  # @api public
  class ReadonlyAttributeError < RecordError
  end

  # Raised when `new`, `create`, `update` or `assign_attributes` is given a
  # name the model has no writer for, as Rails' UnknownAttributeError:
  # "unknown attribute 'titel' for Post." A NoMethodError, as in Rails. An
  # application raises it with the record and the name, as in Rails, or with a
  # message.
  # @api public
  class UnknownAttributeError < NoMethodError
    # @return [Model, FormObject, nil] the record that was written to
    attr_reader :record
    # @return [String, nil] the name it has no writer for
    attr_reader :attribute

    def initialize(given = nil, attribute = nil)
      @record = nil
      name = "#{attribute}"
      @attribute = attribute.nil? ? nil : name
      case given
      when nil then super(attribute.nil? ? nil : "unknown attribute '#{name}'.")
      when Validated
        @record = given
        super("unknown attribute '#{name}' for #{given.model_name}.")
      else super("#{given}")
      end
    end
  end

  # Raised by {Model#destroy!} when the record was not deleted.
  # @api public
  class RecordNotDestroyed < RecordError
    # @return [Model, nil] the record that was not deleted
    attr_reader :record

    def initialize(message = nil, record = nil)
      @record = record
      super(message)
    end
  end

  # Raised by {Model#destroy} when the record has children under an
  # association with `dependent: :restrict_with_exception`
  # (ActiveRecord::DeleteRestrictionError): "Cannot delete record because of
  # dependent comments". It takes the association's name, as Rails'.
  # @api public
  class DeleteRestrictionError < RecordError
    def initialize(name = nil)
      super(name.nil? ? "Delete restriction error." : "Cannot delete record because of dependent #{name}")
    end
  end

  # Raised by {Model#save!} (and `create!`, `update!`) when a callback
  # stopped the save of a valid record: "Failed to save the record". A
  # controller answers it with a 422 unless a `rescue_from` takes it.
  # @api public
  class RecordNotSaved < RecordError
    # @return [Model, nil] the record that was not saved
    attr_reader :record

    def initialize(message = nil, record = nil)
      @record = record
      super(message)
    end
  end

  # Raised by {Model#save!} when validation fails; the message is
  # `"Validation failed: "` plus the record's full messages. An application
  # raises it with the record, as in Rails (`raise RecordInvalid.new(post)`,
  # with the errors the record has), or with a message.
  # @api public
  class RecordInvalid < RecordError
    # @return [Model, FormObject, nil] the invalid record
    attr_reader :record

    def initialize(given = nil, record = nil)
      @record = record
      case given
      when Validated
        @record = given
        super(given.invalid_message__cast)
      when nil then super("Record invalid")
      else super("#{given}")
      end
    end
  end

  # Raised by {FormObject#validate!}, as Rails' ActiveModel::ValidationError:
  # "Validation failed: Data can't be blank".
  # @api public
  class ValidationError < StandardError
    # @return [FormObject, nil] the form object that is not valid
    attr_reader :model

    def initialize(given = nil)
      @model = nil
      case given
      when Validated
        @model = given
        super(given.invalid_message__cast)
      when nil then super("Validation failed")
      else super("#{given}")
      end
    end
  end
end
