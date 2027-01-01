# The part of Cybertrain::Template::Interpreter that evaluates statements for
# their value, and its loops, `next`, `break`, `rescue` and assignments.
#
# A `next` or `break` sets @flow and its value @flow_value, and evaluates to
# nil. Only a statement that holds one can set them, so only behind such a
# statement (K_FLOW) does a list of statements ask, and ends there. What runs
# a block or a loop then takes @flow back: for `next` it goes on with the next
# turn. A `break` out of a block also ends the method or helper the block was
# given to, so there @flow stays set until the call is over (eval_call), whose
# value is the `break`'s; meanwhile nothing else is rendered.
module Cybertrain
  module Template
    class Interpreter
      # What block_values goes for: every value; nothing; the first item whose
      # value is truthy, or falsy.
      WANT_VALUES = 0
      WANT_NONE = 1
      WANT_TRUE = 2
      WANT_FALSE = 3

      private

      # Takes a `next` or `break` back: its value.
      def end_flow
        value = @flow_value
        @flow = 0
        @flow_value = nil
        value
      end

      # While @flow is set, in a loop: whether it ends here (`break`) or only
      # the turn does (`next`).
      def left_loop?
        return true if @flow == INode::JUMP_BREAK

        end_flow
        false
      end

      # --- statements with a value ------------------------------------------------

      def eval_statement(n, env)
        k = n.ikind
        if k == INode::K_FLOW || k == INode::K_STMT then eval_expr(n.ia, env)
        elsif k == INode::K_JUMP
          @flow_value = eval_expr(n.ia, env)
          @flow = n.iint
          nil
        elsif k == INode::K_MULTI
          value = eval_expr(n.ia, env)
          bind_arguments(n, env, list_of(value))
          value
        elsif k == INode::K_STORE then store_value(n, env)
        elsif k == INode::K_RESCUE then rescued_value(n, env)
        elsif k == INode::K_WHILE then while_loop(n, env)
        elsif k == INode::K_FOR then for_loop(n, env)
        elsif k == INode::K_LOOP then endless_loop(n, env)
        elsif k == INode::K_NUMBERED then numbered_call(n, env)
        elsif k == INode::K_DEFAULT
          env[n.istr] = eval_expr(n.ia, env) unless env.key?(n.istr)
          nil
        else printed_value(n, env)
        end
      end

      # The value of several statements: the last one's.
      def eval_statements(nodes, env)
        last = nodes.size - 1
        return nil if last < 0

        i = 0
        while i < last
          eval_expr(nodes[i], env)
          return nil if @flow != 0

          i += 1
        end
        eval_expr(nodes[last], env)
      end

      # What stands between tags, or holds such, as a value: what Rails' output
      # buffer answers for a text and for `<%= x %>`.
      def printed_value(n, env)
        k = n.ikind
        if k == INode::K_TEXT
          @out << n.istr
          n.istr
        elsif k == INode::K_OUT || k == INode::K_OUT_RAW
          value = eval_expr(n.ia, env)
          text = k == INode::K_OUT ? to_output(value) : to_s_value(value)
          @out << text
          value
        elsif k == INode::K_IF
          eval_statements(truthy?(eval_expr(n.ia, env)) ? n.ikids : n.ikids2, env)
        elsif k == INode::K_UNLESS
          eval_statements(truthy?(eval_expr(n.ia, env)) ? n.ikids2 : n.ikids, env)
        elsif k == INode::K_CASE then eval_statements(case_branch(n, env), env)
        elsif k == INode::K_EACH then exec_each(n, env)
        elsif k == INode::K_BLOCK_CALL then exec_block_call(n, env)
        else fail_at(n, "cannot evaluate node kind #{k}")
        end
      end

      # --- loops --------------------------------------------------------------------

      def while_loop(n, env)
        stop = (n.iint & 1) == 1
        asks = (n.iint & 2) == 0
        while !asks || truthy?(eval_expr(n.ia, env)) != stop
          asks = true
          exec_nodes(n.ikids, env)
          return end_flow if @flow != 0 && left_loop?
        end
        nil
      end

      # Its variables are those around it.
      def for_loop(n, env)
        given = eval_expr(n.ia, env)
        items = @no_args
        # How many turns there are, -1 for no end, and the first Integer.
        count = 0
        from = 0
        counted = false
        case given
        when Array then items = given
        when Hash then items = hash_pairs(given)
        when Range
          counted = integer_range?(given)
          if counted
            from = first_integer(given)
            count = range_count(given, n)
          else
            items = range_items(given, n)
          end
        else undefined(n, "each", type_name(given))
        end
        i = 0
        while counted ? count < 0 || i < count : i < items.size
          bind_arguments(n, env, list_of(counted ? from + i : items[i]))
          exec_nodes(n.ikids, env)
          return end_flow if @flow != 0 && left_loop?

          i += 1
        end
        given
      end

      # `loop do`, which only a `break` ends.
      def endless_loop(n, env)
        block = call_block_of(n, env)
        fail_at(n, "loop takes a block") if block.nil?
        names = block.inames
        hidden = hidden_by(names, block.ilater, env)
        saved = save_locals(env, hidden)
        fresh = fresh_locals(env, block.ipairs, block.ilater)
        depth = @tracks ? open_scope(hidden, fresh, saved) : -1
        begin
          running = true
          while running
            next_turn(env, fresh)
            body_value(block, env)
            running = false if @flow != 0 && left_loop?
          end
        ensure
          end_block(env, depth, hidden, fresh, saved)
        end
        end_flow
      end

      # `x.map.with_index(1) { }` and the like.
      def numbered_call(n, env)
        recv = eval_expr(n.ia, env)
        return nil if recv.nil? && n.iint == 1

        from = first_number(eval_args(n, env), n)
        block = call_block_of(n, env)
        fail_at(n, "no block given to #{n.istr}") if block.nil?
        case recv
        when Range then recv = range_items(recv, n)
        end
        value = nil
        case recv
        when Array
          seconds = n.iflt > 0.0 ? @no_args : numbers(recv.size, from, 1)
          value = array_block_method(recv, n.isym, n.istr, @no_args, block, env, n, seconds)
        when Hash
          seconds = n.iflt > 0.0 ? @no_args : numbers(recv.size, from, 1)
          value = hash_block_method(recv, n.isym, n.istr, @no_args, block, env, n, seconds)
        else undefined(n, n.istr, type_name(recv))
        end
        @flow == 0 ? value : end_flow
      end

      # --- blocks of methods ----------------------------------------------------------

      # Runs the block for every item, and answers what want says: the block's
      # values, an empty Array, or one with the item found, if any. seconds: the
      # block's second argument for each item, or empty. What the block prints
      # goes to the page. After a `break` the answer is empty and @flow is set.
      #
      # Block parameters shadow outer names for the call and are restored after
      # it, as each's are; also when the block raises, as the console keeps one
      # environment from line to line.
      def block_values(block, env, items, seconds, want)
        names = block.inames
        hidden = hidden_by(names, block.ilater, env)
        saved = save_locals(env, hidden)
        fresh = fresh_locals(env, block.ipairs, block.ilater)
        paired = !seconds.empty?
        turns = @tracks || !fresh.empty?
        out = []
        depth = @tracks ? open_scope(hidden, fresh, saved) : -1
        begin
          i = 0
          while i < items.size
            item = items[i]
            next_turn(env, fresh) if turns
            if paired
              pair = list_of(item)
              pair << seconds[i]
              bind_arguments(block, env, pair)
            else
              bind_item(block, env, item)
            end
            value = body_value(block, env)
            i += 1
            if @flow == INode::JUMP_BREAK
              out = []
              break
            end
            value = end_flow if @flow != 0
            if want == WANT_VALUES
              out << value
            elsif want != WANT_NONE && truthy?(value) == (want == WANT_TRUE)
              out << item
              break
            end
          end
        ensure
          end_block(env, depth, hidden, fresh, saved)
        end
        out
      end

      # Two parameters take an Array apart, as each's do.
      def bind_item(block, env, item)
        names = block.inames
        if block.ib.ikind == INode::K_PARAMS
          bind_arguments(block, env, list_of(item))
        elsif names.size > 1
          case item
          when Array
            env[names[0]] = item[0]
            env[names[1]] = item[1]
          else
            env[names[0]] = item
            env[names[1]] = nil
          end
        elsif names.size == 1
          env[names[0]] = item
        end
        nil
      end

      # Runs a block's statements: the last one's value.
      def body_value(block, env)
        before = block.ikids2
        unless before.empty?
          exec_nodes(before, env)
          return nil if @flow != 0
        end
        eval_expr(block.ic, env)
      end

      # from, from + by ...: count of them.
      def numbers(count, from, by)
        out = []
        i = 0
        while i < count
          out << from + (i * by)
          i += 1
        end
        out
      end

      # The argument of `with_index`.
      def first_number(args, node)
        most_args(args, 1, node, "with_index")
        return 0 if args.empty? || args[0].nil?

        int_arg(args, 0, node, "with_index")
      end

      def repeated(value, count)
        out = []
        count.times { out << value }
        out
      end

      # The argument of `each_with_object`. `<<` makes a new String here, so one
      # would come back as it was.
      def memo_of(args, node)
        unknown_call(node, "wrong number of arguments for 'each_with_object'") unless args.size == 1
        memo = args[0]
        case memo
        when SafeString, String
          unknown_call(node, "each_with_object takes an Array or a Hash in templates, not a String: write map and join")
        end
        memo
      end

      # --- Integers -------------------------------------------------------------------

      def integer_block_method(n, sym, name, args, kwargs, block, env, node)
        case sym
        when :times, :upto, :downto, :step
          run = integer_run(n, sym, name, args, kwargs, node)
          if run.empty?
            block_values(block, env, integer_items(n, sym, name, args, kwargs, node), @no_args, WANT_NONE)
          else
            block_numbers(block, env, run[0], run[1], run[2], false, 0, WANT_NONE)
          end
          n
        else
          integer_method(n, sym, name, args, kwargs, node)
          no_block(node, "Integer", name)
        end
      end

      # What `3.times`, `1.upto(3)`, `3.downto(1)` and `1.step(9, 2)` go over.
      def integer_items(n, sym, name, args, kwargs, node)
        run = integer_run(n, sym, name, args, kwargs, node)
        return numbers(run[2], run[0], run[1]) unless run.empty?

        given = step_arguments(args, kwargs, node)
        float_step(n..n, n, given[0], given[1], node)
      end

      # The limit and the step of `step`.
      def step_arguments(args, kwargs, node)
        most_args(args, 2, node, "step")
        given = []
        given << (args.empty? ? kwargs["to"] : args[0])
        given << (args.size > 1 ? args[1] : (kwargs.key?("by") ? kwargs["by"] : 1))
        unknown_call(node, "'step' needs a limit in templates") if given[0].nil?
        given
      end

      # That as its first Integer, the step and how many there are; empty for
      # a step that is a Float.
      def integer_run(n, sym, name, args, kwargs, node)
        case sym
        when :times
          no_args(args, node, name)
          return steps(0, n - 1, 1)
        when :upto then return steps(n, limit_of(args, node, name), 1)
        when :downto then return steps(n, limit_of(args, node, name), -1)
        end
        given = step_arguments(args, kwargs, node)
        by = given[1]
        case by
        when Float then return Array.new(0) { 0 }
        end
        unit = int_arg(given, 1, node, name)
        fail_at(node, "step can't be 0") if unit == 0
        limit = given[0]
        case limit
        when Float then return steps(n, unit > 0 ? limit.floor : limit.ceil, unit)
        end
        steps(n, int_arg(given, 0, node, name), unit)
      end

      def limit_of(args, node, name)
        most_args(args, 1, node, name)
        limit = args.empty? ? nil : args[0]
        case limit
        when Float then return name == "upto" ? limit.floor : limit.ceil
        end
        int_arg(args, 0, node, name)
      end

      def steps(from, to, by)
        way = by > 0 ? to - from : from - to
        [from, by, way < 0 ? 0 : (way / by.abs) + 1]
      end

      # --- rescue ---------------------------------------------------------------------

      # `x rescue y`. What x set and printed before it raised stays, as in Ruby.
      # A SyntaxError and an UnknownCall are of the template itself, for what the
      # language may just lack here, so they are no value.
      def rescued_value(n, env)
        depth = @stack.stack_scopes.size
        value = nil
        failed = false
        begin
          value = eval_expr(n.ia, env)
        rescue Cybertrain::Template::SyntaxError, Cybertrain::Template::UnknownCall => e
          raise e
        rescue StandardError
          failed = true
        end
        return value unless failed

        end_flow
        leave_scopes(env, depth)
        eval_expr(n.ib, env)
      end

      # --- assignments ------------------------------------------------------------------

      # `h[k] = v` and `h[k] += v`
      def store_value(n, env)
        target = n.ia
        recv = eval_expr(target.ia, env)
        key = eval_expr(target.ib, env)
        op = n.iint
        return store_item(recv, key, eval_expr(n.ib, env), target) if op == 0

        was = index(recv, key, target)
        if op == INode::K_OR || op == INode::K_AND
          return was if truthy?(was) == (op == INode::K_OR)

          return store_item(recv, key, eval_expr(n.ib, env), target)
        end
        store_item(recv, key, operate(op, was, eval_expr(n.ib, env), n), target)
      end

      def store_item(recv, key, value, node)
        message = ""
        begin
          case recv
          when Hash then recv[exact_key(key)] = value
          when Array
            case key
            when Integer then recv[key] = value
            else message = "no implicit conversion of #{type_name(key)} into Integer"
            end
          else return undefined(node, "[]=", type_name(recv))
          end
        rescue TypeError, FrozenError, IndexError => e
          message = e.message
        end
        fail_at(node, message) unless message.empty?
        value
      end

      # `l op r` for values, node holding the operator.
      def operate(kind, l, r, node)
        return arithmetic(kind, node.istr, l, r, node) if kind >= INode::K_ADD && kind <= INode::K_MOD
        return power(l, r, node) if kind == INode::K_POW
        return bit_operation(kind, l, r, node) if kind != INode::K_LSHIFT

        appended(l, r, node)
      end
    end
  end
end
