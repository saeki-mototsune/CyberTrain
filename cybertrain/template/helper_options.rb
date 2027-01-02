# Cybertrain::Template::HelperOptions -- the `options = {}` that Rails'
# helpers end with. In Ruby the keywords of such a call and a Hash in braces
# in that place are one and the same:
#
#   content_tag :p, "x", class: "a"
#   content_tag :p, "x", { class: "a" }
#   content_tag :p, "x", attributes
#
# The interpreter hands a helper the two apart, as args and kwargs. A helper
# reads merged for its options and positional for the arguments before them.
require "cybertrain/cast"
require "cybertrain/key"

module Cybertrain
  module Template
    # @api private
    module HelperOptions
      # The options by their names as text. `at` is the place of `options`
      # among the parameters, which tells it from a Hash that is another
      # argument (`link_to "x", { action: :index }`); -1 is that of the last
      # argument, for a helper that takes any number. Keywords are the
      # options when there are some: a Hash in braces beside them stays an
      # argument, and it is the helper that refuses it where it has no use
      # for one. `content_tag` with a block is the other way round and reads
      # its own.
      # @return [Hash{String => Object}]
      def self.merged(args, kwargs, at = -1)
        return kwargs unless in_braces?(args, kwargs, at)

        named(args[args.size - 1])
      end

      # The arguments without the Hash that merged takes.
      # @return [Array]
      def self.positional(args, kwargs, at = -1)
        return args unless in_braces?(args, kwargs, at)

        args[0, args.size - 1]
      end

      # Whether the last argument is the options. nil in their place is none.
      def self.in_braces?(args, kwargs, at)
        return false unless kwargs.empty?

        last = args.size - 1
        return false if last < 0 || (at >= 0 && at != last)

        given = args[last]
        case given
        when Hash then true
        when nil then at >= 0
        else false
        end
      end

      # Raises when a key of a Hash that is text is one of names: those are a
      # helper's own options, and text may come from a request
      # (docs/design.md D271).
      def self.symbols_only!(given, names)
        given.each_key do |key|
          next if key.is_a?(Symbol)

          name = Key.string_of(key)
          next unless names.include?(name)

          raise ArgumentError, "the option #{name} must not come from text: write '#{name}: value', with a Symbol"
        end
        nil
      end

      # A Hash with its keys as text, as the interpreter's keywords have them.
      # @return [Hash{String => Object}]
      def self.named(given)
        out = Cast.empty_hash
        case given
        when Hash then given.each_key { |key| out[Key.string_of(key)] = given[key] }
        end
        out
      end
    end
  end
end
