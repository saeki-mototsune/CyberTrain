# Cybertrain::RequestList -- the Array that Params answers for what a client
# sent as a list, so that a query can tell it from an Array the application
# wrote (docs/design.md D266).
module Cybertrain
  # A list of the request: an Array in everything an application does with
  # one, `case v when Array` and `==` too. Where a method of a model takes an
  # Array as SQL text and its values (`where(["title = ?", title])`), or as
  # clauses (`merge(joins: [...])`), this one raises: its texts, and the names
  # of its keys, are whatever the client wrote. A new Array made of
  # its items (`list.map`, `list + [1]`) is the application's own.
  # @api private
  class RequestList < Array
    # Raises when `array`, about to be read as SQL text and its values, is a
    # list of the request, an empty one too. Every such place asks this, and
    # no other does. `safe` is what to write instead, and what it names.
    # @raise [ArgumentError]
    def self.refuse_as_sql!(array, safe, named = "column")
      return nil unless array.is_a?(RequestList)

      raise ArgumentError, "a list of the request is no SQL: name the #{named}, as in #{safe}"
    end

    # Array's own, written out: the compiler has no value for the one a
    # subclass inherits when a method ends in it (docs/spinel-feedback.md).
    def <<(item)
      push(item)
      self
    end

    # What `in [first, *]` takes apart, which the compiler asks a subclass for.
    def deconstruct = to_a
  end
end
