# What the methods emit.rb writes run on (docs/design.md D225): the
# interpreter with `render` and `capture` answered by compiled methods, so
# every helper that renders a partial, a component or a block works unchanged.
module Cybertrain
  module CompiledViews
    # A fresh empty Array of untyped values (spikes/NOTES.md rule 9).
    def self.args = Array.new(0) { [nil, 0, 0.0, "", true][0] }

    # A block's stand-in: helpers only hand it back to `capture`.
    def self.block(id)
      node = Template::INode.new(Template::INode::K_BLOCK_CALL, 0)
      node.iint = id
      node
    end
  end

  module Template
    class HelperBase
      # A stub for each method called through the interpreter's @helpers
      # (spikes/NOTES.md rule 3).
      def compiled_view(name, env, interp) = ""
      def compiled_block(id, env, arg, interp) = ""
    end

    class Helpers
      NO_ARGS = Cybertrain::CompiledViews.args
      NO_KEYWORDS = Cast.empty_hash
    end

    class CompiledInterpreter < Interpreter
      def render(template, env)
        raise RuntimeError, "partial nesting too deep: #{template.name}" if @depth >= @max_depth

        saved_name = @name
        @name = template.name
        @depth += 1
        begin
          result = @helpers.compiled_view(template.name, env, self)
        ensure
          @depth -= 1
          @name = saved_name
        end
        result
      end

      def capture(block, env, arg = nil) = @helpers.compiled_block(block.iint, env, arg, self)

      # `recv.name` without arguments: a record first, which most are.
      def read_value(recv, name_sym, name_str)
        case recv
        when Cybertrain::Model then return model_method(recv, name_sym, name_str, INode::LEAF)
        end
        call_method(recv, name_sym, name_str, @no_args, @no_kwargs, nil, @no_kwargs, INode::LEAF)
      end

      def index_value(recv, key) = index(recv, key, INode::LEAF)
    end
  end
end
