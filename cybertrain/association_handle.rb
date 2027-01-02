require "cybertrain/errors"
require "cybertrain/model"

# cybertrain/association_handle: `post.association(:author)` (docs/design.md
# D278). gen/app.rb requires it when a file of the application calls
# `association(:name)`, and gen writes what it asks of a record into the
# models that have an association of that name.
module Cybertrain
  # What a record holds in memory of one of its associations, as Rails'
  # ActiveRecord::Associations::Association.
  # @example
  #   comments.each { |comment| comment.association(:post).target = post }
  #   post.association(:comments).loaded?
  # @api public
  class AssociationHandle
    def initialize(owner, name)
      @handle_owner = owner
      @handle_name = name
    end

    # @return [Cybertrain::Model] the record the association is of
    # @api public
    def owner = @handle_owner

    # Whether the record holds it, so that reading it asks the database
    # nothing.
    # @api public
    def loaded? = @handle_owner.handle_loaded__assoc?(@handle_name)

    # What the record holds, without asking the database: the record or nil,
    # and for a has_many a list, which is empty while it is not loaded.
    # @api public
    def target = @handle_owner.handle_target__assoc(@handle_name)

    # Gives the record what the association is from now on, without a write
    # and without a change of a foreign key.
    # @api public
    def target=(value)
      @handle_owner.take_target__assoc(@handle_name, value)
    end

    # Forgets what the record holds: the next read asks the database.
    # @api public
    def reset
      @handle_owner.forget_handled__assoc(@handle_name)
      self
    end

    # Reads the association now, whatever the record held.
    # @return [AssociationHandle] this
    # @api public
    def reload
      reset
      reader
      self
    end

    # What the association's own method reads; a has_many's records.
    # @api public
    def reader = @handle_owner.read_association(@handle_name.to_sym)
  end

  class Model
    # What the record holds of its association `name`.
    # @return [Cybertrain::AssociationHandle]
    # @raise [ArgumentError] when it has none of that name
    # @api public
    def association(name)
      given = name.to_s
      raise ArgumentError, "Association named '#{given}' was not found on #{model_name}" unless handled__assoc?(given)

      AssociationHandle.new(self, given)
    end

    # What gen writes for a model with such an association.
    # @api private
    def handled__assoc?(_name) = false
    # @api private
    def handle_loaded__assoc?(_name) = false
    # @api private
    def handle_target__assoc(_name) = nil
    # @api private
    def take_target__assoc(_name, _value) = nil
    # @api private
    def forget_handled__assoc(_name) = nil
  end
end
