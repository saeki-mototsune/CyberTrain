# Per-request attributes, as Rails' ActiveSupport::CurrentAttributes
# (docs/design.md D157):
#
#     # app/models/current.rb
#     class Current < Cybertrain::CurrentAttributes
#       attribute :user, :request_id
#     end
#
#     Current.user = user          # in a before_action
#     Current.user&.name           # anywhere later in the same request
#
# `attribute` does nothing when the program runs: `spin run gen` reads
# the class and writes its reader and writer per name (at the end of
# gen/concerns.rb), over one Hash of the thread's (`Thread.current`).
# Every request and every job run starts with none set (reset_all,
# called where the thread's locale is reset).
module Cybertrain
  class CurrentAttributes
    # The Thread.current key of the thread's values ("Current.user" =>
    # value; spikes/NOTES.md rule 34: one Hash, its values of any class).
    KEY = :cybertrain_current_attributes

    # Declares attributes: read by `spin run gen`, nothing at run time.
    # @param names [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.attribute(*names) = nil

    # The thread's values, made on first use.
    # @return [Hash{String => Object}]
    # @api private
    def self.thread_values
      found = Thread.current[KEY]
      return found unless found.nil?

      fresh = {}
      Thread.current[KEY] = fresh
      fresh
    end

    # The value set under key on this thread, nil when none.
    # @api private
    def self.read_value(key)
      found = Thread.current[KEY]
      return nil if found.nil?

      found[key]
    end

    # Sets key on this thread; answers value.
    # @api private
    def self.write_value(key, value)
      CurrentAttributes.thread_values[key] = value
      value
    end

    # Unsets keys on this thread (a class's own `reset`).
    # @param keys [Array<String>]
    # @return [nil]
    # @api private
    def self.clear_values(keys)
      found = Thread.current[KEY]
      keys.each { |k| found.delete(k) } unless found.nil?
      nil
    end

    # Unsets every attribute of every class on this thread: at the start
    # of each request and job run.
    # @return [nil]
    # @api public
    def self.reset_all
      Thread.current[KEY] = nil
      nil
    end
  end
end
