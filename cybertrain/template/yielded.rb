# Cybertrain::Template::Yielded -- what `yield` prints in a partial:
#
#   render layout: "box" do ... end              the block, each time anew
#   render partial: "row", layout: "box"         the partial's HTML
#
# and the interpreter's side of it. In every other template `yield` prints the
# page (`env["__content"]`).
require "cybertrain/template/inode"
require "cybertrain/template/closures"

module Cybertrain
  module Template
    # @api private
    class Yielded
      # yielded_kind: 0 for the page, 1 for a block, 2 for HTML. The rest is a
      # block's: where it was written, so that it sees its own variables and its
      # errors name its own line. yielded_inner: whether that is a component's
      # template.
      attr_reader :yielded_kind, :yielded_html, :yielded_block, :yielded_env, :yielded_name, :yielded_digest,
                  :yielded_escape, :yielded_tracks, :yielded_stack, :yielded_inner

      def initialize(kind, html, block, env)
        @yielded_kind = kind
        @yielded_html = html
        @yielded_block = block
        @yielded_env = env
        @yielded_name = ""
        @yielded_digest = ""
        @yielded_escape = true
        @yielded_tracks = false
        @yielded_stack = BlockStack.new
        @yielded_inner = false
        @yielded_outer = self
      end

      # What `yield` prints in the block itself.
      def yielded_outer = @yielded_outer

      def written_in(name, digest, escape, tracks, stack, outer, inner)
        @yielded_name = name
        @yielded_digest = digest
        @yielded_escape = escape
        @yielded_tracks = tracks
        @yielded_stack = stack
        @yielded_outer = outer
        @yielded_inner = inner
        nil
      end

      def self.content(html) = Yielded.new(2, html, INode::LEAF, Interpreter.empty_hash)

      # That of every template but a partial with a block or a layout.
      NONE = Yielded.new(0, "", INode::LEAF, Interpreter.empty_hash)
    end

    class Interpreter
      # The block of `render ... do`, for the partial's `yield`.
      # @api private
      def yielded_block(block, env, inner)
        given = Yielded.new(1, "", block, env)
        given.written_in(@name, @digest, @escape, @tracks, @stack, @given, inner)
        given
      end

      private

      # `yield`, `yield :title` and, for a block with parameters, `yield item, 1`.
      def eval_yield(n, env)
        given = @given
        # In a partial's layout every `yield` prints the partial, as in Rails.
        return SafeString.of(given.yielded_html) if given.yielded_kind == 2

        args = eval_args(n, env)
        named = !args.empty?
        if given.yielded_kind == 1
          first = args[0]
          case first
          when Symbol then named = true
          else return yield_block(given, block_arguments(args, n, env), env)
          end
        end
        content = env[named ? "__content_#{to_s_value(args[0])}" : "__content"]
        # As Rails: a slot that nothing filled is an empty text, not nil.
        content.nil? ? SafeString.of("") : content
      end

      # `yield item, size: 1` gives the block a Hash behind the item.
      def block_arguments(args, n, env)
        return args if n.ipairs.empty?

        options = Interpreter.empty_hash
        kwargs = eval_kwargs(n, env)
        kwargs.each_key { |key| options[key.to_sym] = kwargs[key] }
        list = []
        args.each { |arg| list << arg }
        list << options
        list
      end

      # Renders the block where it was written. The instance variables and the
      # content_for blocks are the same on both sides.
      def yield_block(given, args, env)
        outer = given.yielded_env
        share_view_state(env, outer)
        saved_name = @name
        saved_digest = @digest
        saved_escape = @escape
        saved_tracks = @tracks
        saved_stack = @stack
        @given = given.yielded_outer
        @name = given.yielded_name
        @digest = given.yielded_digest
        @escape = given.yielded_escape
        @tracks = given.yielded_tracks
        @stack = given.yielded_stack
        inner = given.yielded_inner
        @helpers.enter_block__partials if inner
        html = ""
        begin
          html = capture(given.yielded_block, outer, nil, args)
        ensure
          @helpers.leave_block__partials if inner
          @given = given
          @name = saved_name
          @digest = saved_digest
          @escape = saved_escape
          @tracks = saved_tracks
          @stack = saved_stack
          share_view_state(outer, env)
        end
        return SafeString.of(html) if @flow == 0

        end_flow
        # With its place, as fail_at says it: the helpers around leave it alone.
        @last_error = "#{given.yielded_name}:#{given.yielded_block.iline}: 'break' out of a partial's block " \
                      "is not supported in templates"
        raise RuntimeError, @last_error
      end
    end
  end
end
