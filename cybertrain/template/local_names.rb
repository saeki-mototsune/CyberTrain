# Cybertrain::Template::LocalNames -- the local variables a template has seen
# assigned where the parser stands: what `x = 1` and the parameters of the
# blocks around it name. Ruby reads `x -1`, `x [0]` and `x /2` by whether x is
# a local, and so does ExprLexer.
#
# One object serves all tags of a template; TreeBuilder opens and closes the
# scopes of the blocks that span tags, ExprParser those within one. The locals
# a partial is given are not in it, as nothing in the partial says them: a
# name it does not know may still be one, unless a `locals:` comment lists
# them all (certain?).
module Cybertrain
  module Template
    # The names of one block, or of the template outside any.
    class NameScope
      attr_reader :scope_names, :bare_block
      # How its implicit parameters are used: `it`, and the highest of `_1` ..
      # `_9`.
      attr_accessor :uses_it, :numbered

      # bare_block: a block written without parameters, which `it` and `_1`
      # are then.
      def initialize(bare_block)
        @scope_names = Array.new(0) { "" }
        @bare_block = bare_block
        @uses_it = false
        @numbered = 0
      end
    end

    class LocalNames
      # certain: every local the template is given was declared.
      def initialize(certain = false)
        @certain = certain
        @scopes = Array.new(0) { NameScope.new(false) }
        @scopes << NameScope.new(false)
      end

      def local?(name)
        @scopes.each { |scope| return true if scope.scope_names.include?(name) }
        implicit_parameter?(name)
      end

      # Whether a name that is no local? is surely none: a call.
      def certain? = @certain

      def declare(name)
        @scopes.last.scope_names << name unless local?(name)
        nil
      end

      def open_block(bare)
        @scopes << NameScope.new(bare)
        nil
      end

      # A block's own parameter hides a local of its name.
      def declare_parameter(name)
        @scopes.last.scope_names << name
        nil
      end

      # Ends the innermost block: the names of the parameters it used without
      # writing them.
      def close_block
        scope = @scopes.pop
        out = Array.new(0) { "" }
        return out if scope.nil?

        out << "it" if scope.uses_it
        i = 1
        while i <= scope.numbered
          out << "_#{i}"
          i += 1
        end
        out
      end

      def implicit_parameter?(name)
        scope = @scopes.last
        scope.bare_block && !scope.scope_names.include?(name) && (name == "it" || numbered_parameter(name) > 0)
      end

      # Notes that the innermost block reads its implicit parameter `name`.
      def use_implicit(name)
        number = numbered_parameter(name)
        scope = @scopes.last
        if number == 0
          scope.uses_it = true
        elsif number > scope.numbered
          scope.numbered = number
        end
        nil
      end

      private

      # 1 for "_1" .. 9 for "_9", else 0.
      def numbered_parameter(name)
        return 0 unless name.length == 2 && name[0] == "_" && name[1] >= "1" && name[1] <= "9"

        name[1].to_i
      end
    end
  end
end
