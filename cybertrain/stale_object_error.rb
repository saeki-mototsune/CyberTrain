require "cybertrain/db/error"

module Cybertrain
  # Raised when a save, destroy or touch of a record that locks
  # optimistically finds its row changed by another write since the record
  # read it (its locking column moved on) or gone, as Rails'
  # ActiveRecord::StaleObjectError (docs/design.md D147).
  # @api public
  class StaleObjectError < RecordError
    # @return [Model] the stale record
    attr_reader :record
    # @return [String] "update", "destroy" or "touch"
    attr_reader :attempted_action

    def initialize(record = nil, attempted_action = nil)
      @record = record
      @attempted_action = attempted_action
      return super("Stale object error.") if record.nil? || attempted_action.nil?

      super("Attempted to #{attempted_action} a stale object: #{record.model_name}.")
    end
  end
end
