require "set"
require "cybertrain/template/ast"

module Cybertrain
  module Check
    # What one template does, read once: the names it uses without a receiver,
    # the names it gives values itself, and its calls.
    class TemplateUses
      T = Cybertrain::Template

      # A name without a receiver. node: its LVar (bare: a local, or else a
      # helper) or Call. block: it was given a `do ... end` block.
      Use = Struct.new(:name, :node, :block) do
        def bare? = node.is_a?(T::LVar)
        def argument_count = bare? ? 0 : node.args.size
        def keywords = bare? ? [] : node.kwarg_names.uniq
      end

      # @return [Array<Use>]
      attr_reader :names
      # Every name assigned, or a block parameter, anywhere in it.
      # @return [Set<String>]
      attr_reader :given
      # Every Call, those with a receiver too.
      attr_reader :calls

      # @param nodes [Array<T::Node>] a TemplateSource's, valid
      def initialize(nodes)
        @names = []
        @given = Set.new
        @calls = []
        @blocks = Set.new.compare_by_identity
        walk(nodes)
      end

      # The text of a String or Symbol literal, nil for anything else.
      def self.literal(node)
        case node
        when T::StrLit then node.str_value
        when T::SymLit then node.sym_name
        end
      end

      # The value of a call's keyword (the last, as at run time), nil without
      # it.
      def self.keyword(call, name)
        at = call.kwarg_names.rindex(name)
        at && call.kwarg_values[at]
      end

      private

      def walk(value)
        return value.each { |item| walk(item) } if value.is_a?(Array)
        return unless value.is_a?(T::Node)

        read(value)
        value.instance_variables.each { |name| walk(value.instance_variable_get(name)) }
      end

      def read(node)
        case node
        when T::AssignNode then @given << node.var_name
        when T::EachNode then @given.merge(node.vars)
        when T::BlockNode then @given.merge(node.params)
        when T::BlockCallNode
          @given.merge(node.params)
          @blocks << node.call_expr
        when T::LVar then @names << Use.new(node.name, node, false)
        when T::Call
          @calls << node
          @names << Use.new(node.name, node, @blocks.include?(node)) if node.recv.nil?
        end
      end
    end
  end
end
