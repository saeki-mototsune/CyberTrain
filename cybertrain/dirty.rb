# Cybertrain::Dirty: the helpers behind a generated model's dirty tracking
# (docs/design.md D138, Gen::DirtyEmitter). Kept off Cybertrain::Model so
# their names reach neither a model's columns nor its scopes.
module Cybertrain
  module Dirty
    @partial_updates = true

    # What Cybertrain::Model's stub of `changed_names__dirty` answers: no
    # change, and, compared by identity, "not tracked", so that `save`
    # writes every column of a model gen did not write (D161).
    # @api private
    UNTRACKED = Array.new(0) { "" }

    # Whether `save` UPDATEs only the changed columns (Rails' partial
    # updates, on by default since 0.6, D161). See Model.partial_updates.
    # @api private
    def self.partial_updates
      @partial_updates
    end

    # @api private
    def self.partial_updates=(on)
      @partial_updates = on
    end

    # The empty name list the dirty hooks fill.
    # @api private
    def self.no_names = Array.new(0) { "" }

    # `[before, after]`, an entry of `changes`: the values as the readers
    # answer them, so one Hash holds a Time pair beside a String pair
    # (Spinel keeps each value's own class in a polymorphic slot).
    # @api private
    def self.pair_of(before, after) = [before, after]

    # An empty Hash of values by column.
    # @api private
    def self.no_values
      h = { "" => ["", 0, 0.0, true, nil][0] }
      h.delete("")
      h
    end

    # @api private
    NO_VALUES = no_values

    # The empty Hash `changes` fills.
    # @api private
    def self.no_changes
      h = { "" => Dirty.pair_of(nil, nil) }
      h.delete("")
      h
    end

    # Whether a json attribute differs from its snapshot's text: never
    # while it is unread (Cast::JSON_PENDING); otherwise compared as
    # objects, as Rails' json type does, so the database's spelling of the
    # same object (MySQL's `{"k": 1}`) and another key order are no change,
    # and a Hash changed in place is one.
    # @api private
    def self.json_changed?(value, was_text)
      return false if value.equal?(Cast::JSON_PENDING)

      value != Cast.hash_or_nil(was_text)
    end

    # Whether two snapshot texts of a json attribute hold different objects.
    # @api private
    def self.json_text_changed?(a, b)
      return false if a == b

      Cast.hash_or_nil(a) != Cast.hash_or_nil(b)
    end
  end
end
