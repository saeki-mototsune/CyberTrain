# The methods of Cybertrain::Template::Interpreter that every value has, those
# of nil, true and false, and what `each` and the methods of a Range of
# Integers and of an Integer do without a list of its numbers.
module Cybertrain
  module Template
    class Interpreter
      # What Ruby and Active Support define on nil, true and false, beside the
      # methods below. nil has no other method, and a call of one may be rescued;
      # these it has, so that a `rescue` or an `||` must not hide that they are
      # missing here.
      PLAIN_METHODS = %w[! != !~ & <=> == === ^ | __id__ __send__ acts_like? as_json blank? class class_eval clone
                         deep_dup define_singleton_method display dup duplicable? enum_for eql? equal? extend freeze
                         frozen? hash html_safe? in? inspect instance_eval instance_exec instance_of? instance_values
                         instance_variable_defined? instance_variable_get instance_variable_names
                         instance_variable_set instance_variables is_a? itself kind_of? method methods nil? object_id
                         presence presence_in present? private_methods protected_methods public_method public_methods
                         public_send remove_instance_variable respond_to? send singleton_class singleton_method
                         singleton_methods tap then to_enum to_json to_param to_query to_s to_yaml try try!
                         with_options yield_self].freeze
      # The block methods of a Range of Integers that need no list of them.
      NUMBER_LOOPS = %i[each find_each each_with_index reverse_each with_index find detect any? all? none?].freeze
      NIL_METHODS = %w[=~ rationalize to_a to_c to_d to_f to_h to_i to_r].freeze

      private

      # --- every value ------------------------------------------------------------

      def any_method(recv, sym, name, args, node)
        return included?(recv, args, node) if sym == :in?

        no_args(args, node, name)
        case sym
        when :nil? then recv.nil?
        when :present? then !blank?(recv)
        when :blank? then blank?(recv)
        else blank?(recv) ? nil : recv
        end
      end

      # `x.in?(list)`
      def included?(value, args, node)
        unknown_call(node, "wrong number of arguments for 'in?'") unless args.size == 1
        list = args[0]
        wanted = list_of(value)
        case list
        when Array then return array_method(list, :include?, "include?", wanted, node)
        when Hash then return hash_method(list, :include?, "include?", wanted, node)
        when Range then return range_method(list, :include?, "include?", wanted, node)
        when Cybertrain::Params then return params_method(list, :include?, "include?", wanted, node)
        when Cybertrain::Errors then return errors_method(list, :include?, "include?", wanted, node)
        when SafeString, String then return string_method(list.to_s, :include?, "include?", wanted, node)
        end
        fail_at(node, "the argument of in? must respond to include?, got #{type_name(list)}")
      end

      # --- nil, true and false ------------------------------------------------------

      def nil_method(sym, name, args, node)
        # Whatever it asks for.
        return nil if sym == :try

        plain_missing(nil, name, node) unless %i[to_s to_a to_h to_i to_f inspect].include?(sym)
        no_args(args, node, name)
        case sym
        when :to_s then ""
        when :to_a
          out = []
          out
        when :to_h then Interpreter.empty_hash
        when :to_i then 0
        when :to_f then 0.0
        when :inspect then "nil"
        end
      end

      def truth_method(value, sym, name, args, env, node)
        case sym
        when :to_s, :inspect
          no_args(args, node, name)
          return value.to_s
        when :try
          unknown_call(node, "wrong number of arguments for 'try'") if args.empty?
          asked = symbol_key(args[0])
          return nil unless PLAIN_METHODS.include?(asked.name)

          return call_method(value, asked, asked.name, args.drop(1), @no_kwargs, nil, env, node)
        end
        plain_missing(value, name, node)
      end

      # A method of nil, true or false that is not here.
      def plain_missing(value, name, node)
        known = PLAIN_METHODS.include?(name) || (value.nil? && NIL_METHODS.include?(name))
        unknown_call(node, "undefined method '#{name}' for #{type_name(value)}") if known
        undefined(node, name, type_name(value))
      end

      # --- Ranges of Integers ---------------------------------------------------------

      def integer_range?(r) = r.begin.is_a?(Integer)

      # How many Integers a Range that starts with one has, -1 for no end.
      def range_count(r, node)
        high = r.end
        case high
        when nil then return -1
        when Float then return -1 if high.infinite? == 1
        end
        from = first_integer(r)
        last = range_last(high, r.exclude_end?, node)
        last < from ? 0 : last - from + 1
      end

      def first_integer(r)
        low = r.begin
        case low
        when Integer then return low
        end
        0
      end

      # The methods of such a Range that need no list.
      def counted_range(r, sym, name, args, node)
        from = first_integer(r)
        count = range_count(r, node)
        case sym
        when :each, :find_each
          no_args(args, node, name)
          r
        when :size, :length, :count
          no_args(args, node, name)
          count < 0 ? Float::INFINITY : count
        when :empty?, :none?
          no_args(args, node, name)
          count == 0
        when :any?
          no_args(args, node, name)
          count != 0
        when :min
          no_args(args, node, name)
          count == 0 ? nil : from
        when :max
          no_args(args, node, name)
          range_max(r, from, count, node)
        when :sum
          no_args(args, node, name)
          fail_at(node, "cannot convert endless range to an array") if count < 0
          # One of the two is even.
          ends = from + from + count - 1
          count.even? ? (count / 2) * ends : count * (ends / 2)
        when :first, :take
          wanted = size_arg(args, node, name)
          numbers(count < 0 || wanted < count ? wanted : count, from, 1)
        else # last
          wanted = size_arg(args, node, name)
          fail_at(node, "cannot get the last element of endless range") if count < 0
          wanted = count if wanted > count
          numbers(wanted, from + count - wanted, 1)
        end
      end

      def range_max(r, from, count, node)
        fail_at(node, "cannot get the maximum of endless range") if count < 0
        high = r.end
        case high
        when Float
          fail_at(node, "cannot exclude non Integer end value") if r.exclude_end?
          return high if high >= from.to_f
        end
        count == 0 ? nil : from + count - 1
      end

      # --- loops over Integers ----------------------------------------------------------

      # exec_each over a Range of Integers.
      def exec_each_number(n, env, r, fresh)
        names = n.inames
        patterns = n.ib.ikind == INode::K_PARAMS
        from = first_integer(r)
        count = range_count(r, n)
        i = 0
        while count < 0 || i < count
          next_turn(env, fresh)
          if patterns
            bind_turn(n, env, from + i, i)
          else
            env[names[0]] = from + i unless names.empty?
            env[names[1]] = n.iint == 1 ? i : nil if names.size > 1
          end
          exec_nodes(n.ikids, env)
          break if @flow != 0 && left_loop?

          i += 1
        end
        nil
      end

      # block_values over from, from + by ...: count of them, -1 for no end. What
      # the block gives is not kept, so want is none of WANT_VALUES. numbered:
      # whether the block's second argument is the turn's number, from first on.
      def block_numbers(block, env, from, by, count, numbered, first, want)
        names = block.inames
        hidden = hidden_by(names, block.ilater, env)
        saved = save_locals(env, hidden)
        fresh = fresh_locals(env, block.ipairs, block.ilater)
        found = []
        depth = @tracks ? open_scope(hidden, fresh, saved) : -1
        begin
          i = 0
          while count < 0 || i < count
            item = from + (i * by)
            next_turn(env, fresh)
            if numbered
              pair = list_of(item)
              pair << first + i
              bind_arguments(block, env, pair)
            else
              bind_item(block, env, item)
            end
            value = body_value(block, env)
            i += 1
            break if @flow == INode::JUMP_BREAK

            value = end_flow if @flow != 0
            if want != WANT_NONE && truthy?(value) == (want == WANT_TRUE)
              found << item
              break
            end
          end
        ensure
          end_block(env, depth, hidden, fresh, saved)
        end
        found
      end

      # A NUMBER_LOOPS method of a Range of Integers.
      def number_loop(r, sym, args, block, env, node)
        want = WANT_NONE
        case sym
        when :find, :detect, :any?, :none? then want = WANT_TRUE
        when :all? then want = WANT_FALSE
        end
        first = sym == :with_index ? first_number(args, node) : 0
        no_args(args, node, sym.name) unless sym == :with_index
        numbered = sym == :each_with_index || sym == :with_index
        from = first_integer(r)
        count = range_count(r, node)
        by = 1
        if sym == :reverse_each
          fail_at(node, "can't iterate from nil") if count < 0
          from = from + count - 1
          by = -1
        end
        found = block_numbers(block, env, from, by, count, numbered, first, want)
        case sym
        when :find, :detect then found.empty? ? nil : found[0]
        when :any? then !found.empty?
        when :all?, :none? then found.empty?
        else r
        end
      end
    end
  end
end
