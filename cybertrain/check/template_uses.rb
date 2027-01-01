require "set"
require "cybertrain/template/ast"

module Cybertrain
  module Check
    # What one template does, read once: the names it uses without a receiver,
    # the names it gives values itself, and its calls.
    class TemplateUses
      T = Cybertrain::Template

      # A name without a receiver. node: its LVar (bare: a local, or else a
      # helper) or Call. block: it was given a block.
      Use = Struct.new(:name, :node, :block) do
        def bare? = node.is_a?(T::LVar)
        # Whether a local of the name would be what it reads: `name [0]` is one
        # of its items.
        def maybe_local? = bare? || node.index_call || !node.index_more.empty?

        # How many arguments it gives, nil when a `*list` is among them, or when
        # that depends on whether another name is a local.
        def argument_count
          return 0 if bare?
          return if node.local_reading || !node.index_more.empty?

          node.args.size unless node.args.any?(T::Splat)
        end

        def keywords = bare? ? [] : node.kwarg_names.uniq - ["**"]

        # Whether keywords are all it gives: no `**hash` is among them.
        def keywords_read? = bare? || !node.kwarg_names.include?("**")
      end

      # @return [Array<Use>]
      attr_reader :names
      # Every name assigned, or a block parameter, anywhere in it; an instance
      # variable with its `@`.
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

      # The names a multiple assignment or a `for` assigns.
      def self.targets(nodes)
        nodes.flat_map { |node| [node.param_name, *targets(node.param_items)] }.reject(&:empty?)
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
        when T::AssignNode, T::LocalDefault then @given << node.var_name
        when T::MultiAssign, T::ForNode then @given.merge(TemplateUses.targets(node.target_nodes))
        when T::EachNode then @given.merge(node.vars)
        when T::BlockNode, T::LambdaNode then @given.merge(node.params)
        when T::BlockCallNode
          @given.merge(node.params)
          @blocks << node.call_expr
        when T::LVar then @names << Use.new(node.name, node, false)
        when T::Call
          @calls << node
          @names << Use.new(node.name, node, @blocks.include?(node) || !node.call_block.nil?) if node.recv.nil?
        end
      end
    end
  end
end
