# The blocks and lambdas of Cybertrain::Template::Interpreter: how a block's
# parameters take its arguments, and which variables a lambda sees.
#
# The environment of a template is one Hash, in which a block's variables
# hide the outer ones of their names while the block runs. A lambda sees the
# variables of where it is written, whatever hides them when it is called, and
# though their block has ended. So the blocks that run are on a stack
# (BlockStack), and a lambda knows how deep in it it was made. A call takes
# the blocks above that depth off (unwind) and puts them back after (rewind).
# When a block ends, or begins its next turn, the lambdas made in it keep its
# variables (keep_variables), and a call puts those into the environment.
# A `rescue` ends the blocks that were left open below it (leave_scopes).
# All of it only for a template that has one of the two (Interpreter's
# @tracks).
module Cybertrain
  module Template
    # The variables of a block that runs, or the ones that lambdas kept of it.
    class BlockScope
      # scope_names: its parameters. scope_fresh: the locals it makes.
      # scope_kept: whether its variables are those lambdas kept.
      attr_reader :scope_names, :scope_fresh, :scope_kept
      # scope_saved: what its parameters hide, by name. scope_values: its own
      # variables while they are not in the environment; of a kept scope one
      # Hash, which all that see these variables share.
      attr_accessor :scope_saved, :scope_values

      def initialize(names, fresh, saved, kept)
        @scope_names = names
        @scope_fresh = fresh
        @scope_saved = saved
        @scope_kept = kept
        @scope_values = saved
      end
    end

    # The blocks of one render that run, and the lambdas made in them.
    class BlockStack
      attr_reader :stack_scopes
      attr_accessor :stack_closures

      def initialize
        @stack_scopes = BlockStack.no_scopes
        @stack_closures = BlockStack.no_closures
      end

      # Typed, empty Arrays: the blocks never run.
      def self.no_scopes = Array.new(0) { BlockScope.new(INode::NO_NAMES, INode::NO_NAMES, {}, false) }

      def self.no_closures = Array.new(0) { Closure.new(INode::LEAF, {}, BlockStack.new, "", "", Yielded::NONE) }
    end

    # The value of `->(x) { }`, `lambda { }` and `proc { }`.
    class Closure
      # lambda_node: its K_LAMBDA. lambda_env, lambda_stack: of the render it
      # was made in. kept_scopes: of the blocks around it that ended, the
      # innermost first.
      attr_reader :lambda_node, :lambda_env, :lambda_stack, :kept_scopes, :lambda_template, :lambda_digest
      # What `yield` prints in it.
      attr_reader :lambda_given
      # How many of the blocks around it still run.
      attr_accessor :open_scopes

      def initialize(node, env, stack, template, digest, given)
        @lambda_node = node
        @lambda_env = env
        @lambda_stack = stack
        @open_scopes = stack.stack_scopes.size
        @kept_scopes = BlockStack.no_scopes
        @lambda_template = template
        @lambda_digest = digest
        @lambda_given = given
      end

      def to_s = "#<Proc (#{@lambda_template}:#{@lambda_node.iline})>"
    end

    class Interpreter
      # How many blocks and lambdas may run around a call of a lambda. One that
      # calls itself without an end is then an error of the template and does
      # not use up the native stack, which on a thread of a compiled program
      # held some 36 of them (see cybertrain/template/limits.rb).
      MAX_LAMBDA_DEPTH = 24

      # Calls a lambda, as `f.call(1)`, `f.(1)` and `f[1]` do.
      def call_closure(closure, args, node)
        check_lambda_arguments(closure.lambda_node, args, node)
        stack = closure.lambda_stack
        saved_depth = @lambda_depth
        # Of a lambda that calls itself its own scope is one of these.
        depth = saved_depth + stack.stack_scopes.size - closure.open_scopes
        fail_at(node, "lambda calls nested too deep (> #{MAX_LAMBDA_DEPTH})") if depth > MAX_LAMBDA_DEPTH

        env = closure.lambda_env
        saved_name = @name
        saved_digest = @digest
        saved_tracks = @tracks
        saved_stack = @stack
        saved_given = @given
        @given = closure.lambda_given
        @tracks = true
        @stack = stack
        @name = closure.lambda_template
        @digest = closure.lambda_digest
        @lambda_depth = depth
        outer = stack.stack_closures
        above = unwind(env, closure.open_scopes)
        # The lambdas made so far belong to the blocks unwind took off.
        stack.stack_closures = BlockStack.no_closures
        begin
          result = closure_value(closure, env, args)
        ensure
          leave_scopes(env, closure.open_scopes)
          stack.stack_closures.each { |made| outer << made }
          stack.stack_closures = outer
          rewind(env, above)
          @lambda_depth = saved_depth
          @name = saved_name
          @digest = saved_digest
          @tracks = saved_tracks
          @stack = saved_stack
          @given = saved_given
        end
        result
      end

      private

      def closure_value(closure, env, args)
        code = closure.lambda_node
        kept = closure.kept_scopes
        i = kept.size - 1
        while i >= 0
          enter_kept_scope(env, kept[i])
          i -= 1
        end
        names = code.inames
        hidden = hidden_by(names, code.ilater, env)
        saved = save_scope(env, hidden)
        open_scope(hidden, fresh_locals(env, code.ipairs, code.ilater), saved)
        params = code.ib
        if code.iint == 1 && params.ikind == INode::K_PARAMS
          bind_list(params.ikids, env, args)
        elsif code.iint == 1
          bind_names(names, env, args)
        else
          bind_arguments(code, env, args)
        end
        value = eval_expr(code.ic, env)
        # `next x` and `break x` both end a lambda.
        @flow == 0 ? value : end_flow
      end

      # The arguments of a lambda are as many as its parameters; a proc takes
      # any number.
      def check_lambda_arguments(code, args, node)
        return nil unless code.iint == 1

        least = code.inames.size
        most = least
        if code.ib.ikind == INode::K_PARAMS
          least = 0
          most = 0
          code.ib.ikids.each do |param|
            kind = param.iint
            least += 1 if kind == INode::PARAM_ONE || kind == INode::PARAM_GROUP
            most += 1 if kind == INode::PARAM_ONE || kind == INode::PARAM_GROUP || kind == INode::PARAM_DEFAULT
            most += 1_000_000 if kind == INode::PARAM_REST
          end
        end
        return nil if args.size >= least && args.size <= most

        expected = least.to_s
        expected = "#{least}..#{most}" if most > least
        expected = "#{least}+" if most >= 1_000_000
        fail_at(node, "wrong number of arguments (given #{args.size}, expected #{expected})")
      end

      # --- what a block's parameters take -----------------------------------------

      # A block takes a lone Array apart when it has several parameters.
      def bind_arguments(block, env, args)
        params = block.ib
        several = params.ikind == INode::K_PARAMS ? params.iint == 1 : block.inames.size > 1
        values = args
        if several && args.size == 1
          only = args[0]
          case only
          when Array then values = only
          end
        end
        return bind_list(params.ikids, env, values) if params.ikind == INode::K_PARAMS

        bind_names(block.inames, env, values)
      end

      def bind_names(names, env, args)
        i = 0
        while i < names.size
          env[names[i]] = args[i]
          i += 1
        end
        nil
      end

      # The first arguments go to the parameters without a default, then to
      # those with one, and what is left to the `*rest`.
      def bind_list(params, env, args)
        needed = 0
        defaults = 0
        i = 0
        while i < params.size
          kind = params[i].iint
          needed += 1 if kind == INode::PARAM_ONE || kind == INode::PARAM_GROUP || kind == INode::PARAM_INDEX
          defaults += 1 if kind == INode::PARAM_DEFAULT
          i += 1
        end
        spare = args.size > needed ? args.size - needed : 0
        given = spare < defaults ? spare : defaults
        rest = spare - given
        at = 0
        i = 0
        while i < params.size
          param = params[i]
          i += 1
          kind = param.iint
          if kind == INode::PARAM_ONE
            env[param.istr] = args[at]
            at += 1
          elsif kind == INode::PARAM_GROUP
            bind_group(param, env, args[at])
            at += 1
          elsif kind == INode::PARAM_INDEX
            target = param.ia
            store_item(eval_expr(target.ia, env), eval_expr(target.ib, env), args[at], target)
            at += 1
          elsif kind == INode::PARAM_DEFAULT
            if given > 0
              env[param.istr] = args[at]
              given -= 1
              at += 1
            else
              env[param.istr] = eval_expr(param.ia, env)
            end
          elsif kind == INode::PARAM_REST
            taken = []
            rest.times { |k| taken << args[at + k] }
            env[param.istr] = taken unless param.istr.empty?
            at += rest
          else
            env[param.istr] = nil
          end
        end
        nil
      end

      # `(a, b)` takes an Array apart; anything else is its first item.
      def bind_group(param, env, value)
        case value
        when Array then bind_list(param.ib.ikids, env, value)
        else
          items = []
          items << value
          bind_list(param.ib.ikids, env, items)
        end
      end

      # --- the variables of blocks ------------------------------------------------

      # save_locals and restore_locals for a BlockScope. Its names and values come
      # out of an Array of objects, so Spinel does not know their types; through
      # one method the blocks of every template would lose them too.
      def save_scope(env, names)
        saved = {}
        i = 0
        while i < names.size
          saved[names[i]] = env[names[i]] if env.key?(names[i])
          i += 1
        end
        saved
      end

      def restore_scope(env, names, saved)
        i = 0
        while i < names.size
          if saved.key?(names[i])
            env[names[i]] = saved[names[i]]
          else
            env.delete(names[i])
          end
          i += 1
        end
        nil
      end

      # Puts a block that begins on the stack; answers how deep.
      def open_scope(names, fresh, saved)
        scopes = @stack.stack_scopes
        scopes << BlockScope.new(names, fresh, saved, false)
        scopes.size - 1
      end

      # Takes the innermost block off the stack and out of env.
      def close_scope(env)
        scopes = @stack.stack_scopes
        scope = scopes[scopes.size - 1]
        keep_variables(env)
        stash(env, scope.scope_names, scope.scope_values) if scope.scope_kept
        drop_locals(env, scope.scope_fresh)
        restore_scope(env, scope.scope_names, scope.scope_saved)
        scopes.pop
        nil
      end

      # Ends the blocks above depth, those that an error left open included.
      def leave_scopes(env, depth)
        close_scope(env) while @stack.stack_scopes.size > depth
        nil
      end

      # Gives the lambdas made in the innermost block its variables.
      def keep_variables(env)
        return nil if @stack.stack_closures.empty?

        depth = @stack.stack_scopes.size
        scope = @stack.stack_scopes[depth - 1]
        kept = nil
        open = BlockStack.no_closures
        @stack.stack_closures.each do |closure|
          if closure.open_scopes >= depth
            kept = kept_scope(env, scope) if kept.nil?
            closure.kept_scopes << kept
            closure.open_scopes = depth - 1
          end
          open << closure if closure.open_scopes > 0
        end
        @stack.stack_closures = open
        nil
      end

      def kept_scope(env, scope)
        if scope.scope_kept
          stash(env, scope.scope_names, scope.scope_values)
          return scope
        end

        names = Array.new(0) { "" }
        scope.scope_names.each { |name| names << name }
        scope.scope_fresh.each { |name| names << name }
        values = {}
        stash(env, names, values)
        BlockScope.new(names, INode::NO_NAMES, values, true)
      end

      def enter_kept_scope(env, kept)
        scope = BlockScope.new(kept.scope_names, INode::NO_NAMES, save_scope(env, kept.scope_names), true)
        scope.scope_values = kept.scope_values
        @stack.stack_scopes << scope
        fill(env, scope.scope_names, scope.scope_values)
      end

      # Takes the blocks above depth out of env, so that the variables they
      # hide are in it. Answers them, the innermost first.
      def unwind(env, depth)
        above = BlockStack.no_scopes
        scopes = @stack.stack_scopes
        while scopes.size > depth
          scope = scopes[scopes.size - 1]
          scopes.pop
          scope.scope_values = {} unless scope.scope_kept
          stash(env, scope.scope_names, scope.scope_values)
          stash(env, scope.scope_fresh, scope.scope_values)
          drop_locals(env, scope.scope_fresh)
          restore_scope(env, scope.scope_names, scope.scope_saved)
          above << scope
        end
        above
      end

      def rewind(env, above)
        i = above.size - 1
        while i >= 0
          scope = above[i]
          scope.scope_saved = save_scope(env, scope.scope_names)
          fill(env, scope.scope_names, scope.scope_values)
          fill(env, scope.scope_fresh, scope.scope_values)
          @stack.stack_scopes << scope
          i -= 1
        end
        nil
      end

      # Copies what env has of names; fill takes the others out of it.
      def stash(env, names, values)
        i = 0
        while i < names.size
          if env.key?(names[i])
            values[names[i]] = env[names[i]]
          else
            values.delete(names[i])
          end
          i += 1
        end
        nil
      end

      def fill(env, names, values)
        i = 0
        while i < names.size
          if values.key?(names[i])
            env[names[i]] = values[names[i]]
          else
            env.delete(names[i])
          end
          i += 1
        end
        nil
      end
    end
  end
end
