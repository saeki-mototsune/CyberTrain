require "cybertrain/cli/port/source"
require "cybertrain/generator/inflector"

module Cybertrain
  module CLI
    module Port
      # Whether gen can write the object of a constraint or a redirect of
      # config/routes.rb down for the server (Gen::RouteClosures.object_text):
      # `Name.new(...)` as the argument itself, given literals and constants.
      # It asks only of what is certain to have been given something: an object
      # that holds nothing may come from anywhere.
      class RouteObjects
        PLAIN = [Prism::StringNode, Prism::SymbolNode, Prism::IntegerNode, Prism::FloatNode, Prism::RationalNode,
                 Prism::ImaginaryNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::RegularExpressionNode,
                 Prism::ConstantPathNode].freeze
        ROUTE_FILES = ["config/routes.rb", "config/routes/**/*.rb"].freeze

        # +variables+ are those of the block of routes, name => the node given.
        def initialize(source, variables)
          @source = source
          @variables = variables
        end

        # Whether gen refuses this argument of `constraints` or `redirect`.
        def lost?(node)
          case node
          when Prism::ParenthesesNode, Prism::LocalVariableReadNode then given?(node)
          when Prism::ConstantReadNode, Prism::ConstantPathNode then kept?(node)
          when Prism::CallNode
            return !plain_arguments?(node) if made?(node) && node.receiver

            given?(node)
          else false
          end
        end

        # Whether the node reads a constant of config/routes.rb or a file it
        # draws: gen alone runs those, and the server has no such constant.
        def routes_constant?(node)
          return false unless node.is_a?(Prism::ConstantReadNode) ||
                              (node.is_a?(Prism::ConstantPathNode) && node.parent.nil?)

          @routes_constants ||= @source.files(*ROUTE_FILES).flat_map { |file| constants_in(@source.ruby(file)) }
          @routes_constants.include?(node.slice.delete_prefix("::").to_sym)
        end

        private

        # `Name.new`, with arguments or without.
        def made?(call)
          call.name == :new && (call.receiver.nil? || constant?(call.receiver) || call.receiver.is_a?(Prism::SelfNode))
        end

        def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        # Whether the node is an object made with arguments, or of a class
        # without a name.
        def given?(node)
          case node
          when Prism::ParenthesesNode then node.body.is_a?(Prism::StatementsNode) && given?(node.body.body.last)
          when Prism::LocalVariableReadNode
            value = @variables[node.name]
            !value.nil? && !value.is_a?(Prism::LocalVariableReadNode) && given?(value)
          when Prism::ConstantReadNode, Prism::ConstantPathNode then kept?(node)
          when Prism::CallNode
            return !node.arguments.nil? if made?(node)
            return node.receiver.name == :new && node.receiver.receiver&.slice == "Class" if anonymous?(node)
            return constant?(node.receiver) ? answered?(node) : given?(node.receiver) if handed_on?(node)

            false
          else false
          end
        end

        def anonymous?(call) = call.name == :new && call.receiver.is_a?(Prism::CallNode)

        # `Level.new(3).freeze`, `Level.strict`; not `File.method(:exist?)`.
        def handed_on?(call)
          return false if call.receiver.nil?

          constant?(call.receiver) ? call.arguments.nil? && call.block.nil? : %i[freeze itself tap].include?(call.name)
        end

        # `Level::STRICT`, `STRICT`: the one value a file gives this name.
        def kept?(node)
          name = node.slice.split("::").last.to_sym
          values = places(node).flat_map { |file| nodes(file) }.select { |each| written?(each) && each.name == name }
          values.size == 1 && given?(values.first.value)
        end

        def written?(node) = node.is_a?(Prism::ConstantWriteNode) || node.is_a?(Prism::ConstantOrWriteNode)

        # `Level.strict`: the one method of this name in the class's file
        # answers an object.
        def answered?(call)
          found = places(call.receiver, call.receiver).flat_map { |file| nodes(file) }.grep(Prism::DefNode)
          found = found.select { |each| each.name == call.name && each.body.is_a?(Prism::StatementsNode) }
          found.size == 1 && given?(found.first.body.body.last)
        end

        # The files that may define the constant, by the names Rails gives
        # them, and those of the routes.
        def places(node, owner = node.is_a?(Prism::ConstantPathNode) ? node.parent : nil)
          files = @source.files(*ROUTE_FILES)
          return files if owner.nil?

          path = Inflector.underscore(owner.slice.delete_prefix("::"))
          files + @source.files("app/*/#{path}.rb", "app/*/concerns/#{path}.rb", "lib/**/#{path}.rb")
        end

        def nodes(file)
          tree = @source.ruby(file)
          tree.nil? ? [] : Ast.each(tree).to_a
        end

        def plain_arguments?(call)
          return false if call.block
          return true if call.arguments.nil?

          !call.opening_loc.nil? && call.arguments.arguments.all? { |value| plain?(value) }
        end

        # What gen copies. What it may or may not read counts as plain.
        def plain?(node)
          case node
          when *PLAIN then true
          when Prism::ConstantReadNode then !routes_constant?(node)
          when Prism::ArrayNode, Prism::HashNode, Prism::KeywordHashNode then node.elements.all? { |each| plain?(each) }
          when Prism::AssocNode then plain?(node.key) && plain?(node.value)
          else false
          end
        end

        # The constants a file defines outside its classes and modules, and
        # these, unless the application has a file of that name.
        def constants_in(node)
          return [] if node.nil?
          return own_class(node) if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)

          (written?(node) ? [node.name] : []) + node.compact_child_nodes.flat_map { |child| constants_in(child) }
        end

        def own_class(node)
          return [] unless node.constant_path.is_a?(Prism::ConstantReadNode)

          path = Inflector.underscore(node.name.to_s)
          @source.files("app/*/#{path}.rb", "app/*/concerns/#{path}.rb", "lib/**/#{path}.rb").empty? ? [node.name] : []
        end
      end
    end
  end
end
