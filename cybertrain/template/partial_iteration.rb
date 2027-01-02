require "cybertrain/template/helper_object"

module Cybertrain
  module Template
    # `post_iteration` in the partial of a collection: where it is in it. One
    # for the whole collection, as in Rails.
    # @api private
    class PartialIteration < HelperObject
      attr_reader :turn_index, :turn_size, :turn_counter, :turn_name

      def initialize(size)
        @turn_size = size
        @turn_index = 0
        @turn_local = ""
        @turn_counter = ""
        @turn_name = ""
      end

      # That of a partial rendered once, which has no counter.
      NONE = PartialIteration.new(0)

      def next_turn
        @turn_index += 1
        nil
      end

      # Sets the names of the two locals beside the item's, which change only
      # in a list of records of several models.
      def named_after(local)
        return nil if local == @turn_local

        @turn_local = local
        @turn_counter = "#{local}_counter"
        @turn_name = "#{local}_iteration"
        nil
      end

      def helper_object_call(name_sym, args, kwargs)
        return super(name_sym, args, kwargs) unless args.empty? && kwargs.empty?

        case name_sym
        when :index then @turn_index
        when :size then @turn_size
        when :first? then @turn_index == 0
        when :last? then @turn_index == @turn_size - 1
        else super(name_sym, args, kwargs)
        end
      end
    end
  end
end
