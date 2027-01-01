# Cybertrain::Template::LocalNames -- the local variables a template has seen
# assigned where the parser stands: what `x = 1` and the parameters of the
# blocks around it name. Ruby reads `x -1`, `x [0]` and `x /2` by whether x is
# a local, and so does ExprLexer.
#
# One object serves all tags of a template; ExprParser opens and closes the
# scopes of its blocks. The locals a partial is given are not in it, as nothing in the partial says them: a
# name it does not know may still be one, unless a `locals:` comment lists
# them all (certain?).
require "cybertrain/template/ast"

module Cybertrain
  module Template
    # The names of one block, or of the template outside any.
    class NameScope
      # own_names: the variables that are first assigned in it, so gone after
      # it. later_names: those of them that a block around it assigns too, but
      # only further down: another variable of the same name, which Ruby does
      # not see here, though a loop or a lambda can come here when it is set.
      attr_reader :scope_names, :bare_block, :own_names, :later_names, :ended_scopes
      # How its implicit parameters are used: `it`, and the highest of `_1` ..
      # `_9`.
      attr_accessor :uses_it, :numbered

      # bare_block: a block written without parameters, which `it` and `_1`
      # are then.
      def initialize(bare_block)
        @scope_names = Array.new(0) { "" }
        @own_names = Array.new(0) { "" }
        @later_names = Array.new(0) { "" }
        # The blocks in it that are over, those within them too.
        @ended_scopes = Array.new(0) { NameScope.new(false) }
        @bare_block = bare_block
        @uses_it = false
        @numbered = 0
      end

      # A variable first assigned here.
      def own(name)
        @scope_names << name
        @own_names << name
        @ended_scopes.each do |scope|
          scope.later_names << name if scope.own_names.include?(name) && !scope.later_names.include?(name)
        end
        nil
      end

      def ended(scope)
        scope.ended_scopes.each { |inner| @ended_scopes << inner }
        @ended_scopes << scope unless scope.own_names.empty?
        nil
      end
    end

    class LocalNames
      # certain: every local the template is given was declared.
      def initialize(certain = false)
        @certain = certain
        @scopes = Array.new(0) { NameScope.new(false) }
        @scopes << NameScope.new(false)
        # What was read as no local, and its names, until one is assigned.
        @read_names = Array.new(0) { "" }
        @read_nodes = Node.list
      end

      def local?(name)
        @scopes.each { |scope| return true if scope.scope_names.include?(name) }
        implicit_parameter?(name)
      end

      # Whether a name that is no local? is surely none: a call.
      def certain? = @certain

      def declare(name)
        return nil if local?(name)

        @scopes.last.own(name)
        mark_early(name)
      end

      # Notes that node, a LVar, a Call or an ArrayLit, reads name, which is no
      # local yet.
      def note_read(name, node)
        @read_names << name
        @read_nodes << node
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

      # Ends the innermost block, whose variables list is to know: the names of
      # the parameters it used without writing them.
      def close_block(list)
        scope = @scopes.pop
        out = Array.new(0) { "" }
        return out if scope.nil?

        list.own_names = scope.own_names
        list.later_names = scope.later_names
        @scopes.last.ended(scope)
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

      def mark_early(name)
        at = @read_names.index(name)
        until at.nil?
          node = @read_nodes[at]
          case node
          when LVar then node.early = true
          when Call then node.early = true
          when ArrayLit then node.early = true
          end
          @read_names.delete_at(at)
          @read_nodes.delete_at(at)
          at = @read_names.index(name)
        end
        nil
      end

      # 1 for "_1" .. 9 for "_9", else 0.
      def numbered_parameter(name)
        return 0 unless name.length == 2 && name[0] == "_" && name[1] >= "1" && name[1] <= "9"

        name[1].to_i
      end
    end
  end
end
