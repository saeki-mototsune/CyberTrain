# Cybertrain::Dirty: the helpers behind a generated model's dirty tracking
# (docs/design.md D137, Gen::DirtyEmitter). Kept off Cybertrain::Model so
# their names reach neither a model's columns nor its scopes.
module Cybertrain
  module Dirty
    # The empty name list the dirty hooks fill.
    # @api private
    def self.no_names = Array.new(0) { "" }

    # `[before, after]`, an entry of `changes`: the values as the readers
    # answer them, so one Hash holds a Time pair beside a String pair
    # (Spinel keeps each value's own class in a polymorphic slot).
    # @api private
    def self.pair_of(before, after) = [before, after]

    # The empty Hash `changes` fills.
    # @api private
    def self.no_changes
      h = { "" => Dirty.pair_of(nil, nil) }
      h.delete("")
      h
    end

    # Whether a json attribute differs from its snapshot's text: never
    # while it is unread (Cast::JSON_PENDING); otherwise compared as the
    # JSON Cast.json_text generates, so the database's spelling of the same
    # object (MySQL's `{"k": 1}`) is no change, and a Hash changed in place
    # is one.
    # @api private
    def self.json_changed?(value, was_text)
      return false if value.equal?(Cast::JSON_PENDING)

      Cast.json_text(value) != Dirty.canonical_json(was_text)
    end

    # Whether two snapshot texts of a json attribute hold different objects.
    # @api private
    def self.json_text_changed?(a, b)
      return false if a == b

      Dirty.canonical_json(a) != Dirty.canonical_json(b)
    end

    # `text` parsed and generated again (nil for nil).
    # @api private
    def self.canonical_json(text)
      return nil if text.nil?

      Cast.json_text(Cast.hash_or_nil(text))
    end
  end
end
