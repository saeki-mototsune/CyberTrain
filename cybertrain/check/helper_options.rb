require "prism"
require "cybertrain/check/types/framework"

module Cybertrain
  module Check
    # The keyword arguments each of the framework's template helpers reads,
    # from its own source: the arms of Helpers#helper_call, and the methods
    # they hand their `kwargs` to.
    module HelperOptions
      # Read by no code, and no mistake: what a helper takes and need not act
      # on (form_with's documentation).
      ACCEPTED = { "form_with" => %w[local] }.freeze

      # The keywords a helper reads, nil for one that writes any it is given
      # as an attribute or refuses those it does not know, and for a name that
      # is not among them.
      # @return [Array<String>, nil]
      def self.of(name)
        @options ||= read
        @options[name]
      end

      # The keywords a helper takes that raises for any other, nil for a
      # helper of another kind.
      # @return [Array<String>, nil]
      def self.taken_by(name)
        of(name)
        @taken[name]
      end

      def self.read
        defs = Types::Framework::Defs.new
        constants = {}
        %w[helpers render_helpers link_helpers asset_helpers text_helpers form_tags form_helpers form_builder
           form_builder/fields form_builder/choices form_builder/dates].each do |file|
          tree = Prism.parse(File.read("#{Types::Framework::ROOT}/template/#{file}.rb", encoding: "UTF-8")).value
          tree.accept(defs)
          constants.update(constants_of(tree))
        end
        arms = Arms.new.tap { |found| defs.found.fetch("helper_call").accept(found) }.found
        @taken = arms.to_h { |name, body| [name, Listed.new(defs.found, constants).names(name, body)] }.compact
        arms.to_h do |name, body|
          keys = Options.new(defs.found).keys(body, :kwargs)
          [name, keys && (keys + ACCEPTED.fetch(name, []))]
        end
      end

      # The constants that the files' classes write => their values.
      def self.constants_of(tree)
        found = {}
        rest = [tree]
        while (node = rest.pop)
          found[node.name] = node.value if node.is_a?(Prism::ConstantWriteNode)
          rest.concat(node.compact_child_nodes) unless node.is_a?(Prism::DefNode)
        end
        found
      end
      private_class_method :read, :constants_of

      # The `when "name"` lines of helper_call, each with what it runs.
      class Arms < Prism::Visitor
        attr_reader :found

        def initialize = (super; @found = {})

        def visit_when_node(node)
          node.conditions.each { |name| @found[name.unescaped] = node.statements }
        end
      end

      # The names a helper hands to helper_keywords! with the keywords it was
      # given, which refuses the others.
      class Listed
        # What answers the keywords, or those and a Hash in braces.
        MERGES = %i[own_options__text asset_options__assets].freeze

        # @param constants [Hash{Symbol => Prism::Node}] the helpers' own
        def initialize(defs, constants)
          @defs = defs
          @constants = constants
        end

        # @param arm the code helper_call runs for the helper
        # @return [Array<String>, nil]
        def names(helper, arm)
          found = lists(arm, [:kwargs], helper, {}) + calls(arm).flat_map { |call| followed(call, helper) }
          found.compact.first if found.compact.uniq.size == 1
        end

        private

        def calls(node)
          found = []
          rest = [node]
          while (each = rest.pop)
            found << each if each.is_a?(Prism::CallNode)
            rest.concat(each.compact_child_nodes)
          end
          found
        end

        # The method an arm hands its `kwargs` to.
        def followed(call, helper)
          arguments = call.arguments&.arguments.to_a
          method = call.receiver.nil? && @defs[call.name.to_s]
          at = arguments.index { |each| local?(each, [:kwargs]) }
          return [] unless method && at && method.body

          names = method.parameters&.requireds.to_a.map(&:name)
          lists(method.body, [names[at]], helper, names.zip(arguments).to_h)
        end

        # The lists of the calls `helper_keywords!(helper, given, [...], 0)`,
        # where given is the keywords in every branch.
        def lists(body, given, helper, arguments)
          given += renamed(body, given)
          calls(body).select { |call| call.name == :helper_keywords! && call.receiver.nil? }.filter_map do |call|
            name, options, list = call.arguments.arguments
            next unless local?(options, given)

            literal(list, body) if said(name, arguments, helper) == helper
          end
        end

        # The helper's name, where a method takes it as a parameter too: the
        # `name` of helper_call is the one of the arm.
        def said(node, arguments, helper)
          return node.unescaped if node.is_a?(Prism::StringNode)

          handed = arguments[node.name] if node.is_a?(Prism::LocalVariableReadNode)
          return handed.unescaped if handed.is_a?(Prism::StringNode)

          helper if local?(handed, [:name])
        end

        def writes(body)
          found = []
          rest = [body]
          while (node = rest.pop)
            found << node if node.is_a?(Prism::LocalVariableWriteNode)
            rest.concat(node.compact_child_nodes)
          end
          found
        end

        # The locals that are the keywords, or a merge of them, wherever they
        # are written.
        def renamed(body, given)
          writes(body).group_by(&:name).select { |_, each| each.all? { |write| keywords?(write.value, given) } }.keys
        end

        def keywords?(node, given)
          return true if local?(node, given)

          node.is_a?(Prism::CallNode) && MERGES.include?(node.name) &&
            node.arguments.arguments.any? { |each| local?(each, given) }
        end

        def local?(node, names) = node.is_a?(Prism::LocalVariableReadNode) && names.include?(node.name)

        # An Array written there, in a constant of the file or in a local that
        # is written once.
        def literal(node, body)
          node = @constants[node.name] if node.is_a?(Prism::ConstantReadNode)
          if node.is_a?(Prism::LocalVariableReadNode)
            found = writes(body).select { |write| write.name == node.name }
            node = found.first.value if found.size == 1
          end
          node = node.receiver if node.is_a?(Prism::CallNode) && node.name == :freeze
          return nil unless node.is_a?(Prism::ArrayNode) && node.elements.all?(Prism::StringNode)

          node.elements.map(&:unescaped)
        end
      end

      # The keys one Hash is asked for in a piece of code.
      class Options
        def initialize(defs)
          @defs = defs
          @seen = []
        end

        # @param hash [Symbol] the Hash's name there
        # @param given [Hash{Symbol => String}] the parameters known to be a
        #   literal
        # @return [Array<String>, nil]
        def keys(body, hash, given = {})
          found = []
          rest = [body]
          while (node = rest.pop)
            rest.concat(node.compact_child_nodes)
            next found << nil if node.is_a?(Prism::LocalVariableWriteNode) && answers?(node.value, hash)
            next unless node.is_a?(Prism::CallNode)

            arguments = node.arguments&.arguments.to_a
            found << key(node, arguments, given) if read?(node.receiver, hash) && node.name != :empty?
            arguments.each_with_index do |each, at|
              found.concat(handed(node, arguments, at, given) || [nil]) if read?(each, hash)
            end
          end
          found.include?(nil) ? nil : found.uniq
        end

        private

        def read?(node, name) = node.is_a?(Prism::LocalVariableReadNode) && node.name == name

        # Whether the Hash is the value, or that of a branch: `a ? kwargs : b`.
        def answers?(node, name)
          case node
          when Prism::IfNode, Prism::UnlessNode, Prism::ElseNode
            node.compact_child_nodes.any? { |part| !part.equal?(condition(node)) && answers?(part, name) }
          when Prism::StatementsNode then answers?(node.body.last, name)
          else read?(node, name)
          end
        end

        def condition(node) = node.is_a?(Prism::ElseNode) ? nil : node.predicate

        # `kwargs["title"]`, `kwargs.key?("title")`, nil for another use.
        def key(node, arguments, given)
          %i[[] key?].include?(node.name) ? text(arguments.first, given) : nil
        end

        def text(node, given)
          return node.unescaped if node.is_a?(Prism::StringNode)

          node.is_a?(Prism::LocalVariableReadNode) ? given[node.name] : nil
        end

        # What the method it is given to asks it for.
        def handed(node, arguments, at, given)
          method = node.receiver.nil? && @defs[node.name.to_s]
          names = method && method.parameters&.requireds.to_a.map(&:name)
          # `helper_no_keywords!`, which raises, is among those not followed.
          return nil unless names && names[at] && method.body && !node.name.end_with?("!")
          return [] if @seen.include?(node.name)

          @seen << node.name
          literals = names.zip(arguments).to_h.transform_values { |each| text(each, given) }.compact
          found = keys(method.body, names[at], literals)
          @seen.pop
          found
        end
      end
    end
  end
end
