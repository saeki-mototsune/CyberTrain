require "cybertrain/check/params_reads"

module Cybertrain
  module Check
    # Where a value of a controller comes from, and whether that is a
    # `params.expect` of bare names: `expect(:id)` answered a Hash before
    # D266, and answers the value now. Followed through the one line that
    # gives a local variable its value, and through a method that is nothing
    # but the call.
    class ExpectAnswers
      # node: the `params.expect(...)`. filters: its arguments. kind: :value
      # of `:id`, :list of `ids: []` and of several.
      Found = Struct.new(:node, :filters, :kind) do
        # The names that it asks for by themselves, nil when there are others.
        def names
          given = filters.map { |each| Classes.literal(each) }
          given.include?(nil) ? nil : given
        end
      end

      # @param app [App]
      def initialize(app)
        @app = app
        @classes = app.classes
      end

      # @param node [Prism::Node] a value in the call
      # @param call [Classes::Call]
      # @return [Found, nil] nil when it is no such call, or one of a level
      def of(node, call)
        node, method = origin(node, call)
        return nil unless node.is_a?(Prism::CallNode) && node.name == :expect
        return nil unless @app.params_reads.value(node.receiver, owners(call.owner), method) == [:top]

        filters = node.arguments&.arguments.to_a
        kind = kind(filters)
        kind && Found.new(node, filters, kind)
      end

      # The expression that gives a value: what is written into the local
      # variable, what the method answers, or the node itself.
      # @return [Array(Prism::Node, Classes::Method)] it, and where it stands
      def origin(node, call)
        owners = owners(call.owner)
        method = call.method
        8.times do
          case node
          when Prism::ParenthesesNode then node = node.body
          when Prism::StatementsNode
            return [node, method] unless node.body.size == 1

            node = node.body.first
          when Prism::LocalVariableReadNode
            node = @app.params_reads.written(node.name, method) or return [nil, method]
          when Prism::CallNode
            found = owners && reader(node, call, owners) or return [node, method]
            method = found
            node = found.body
          else return [node, method]
          end
        end
        [nil, method]
      end

      # Whether the method asks what kind of value an expression is: one that
      # may still be a Hash, say.
      def kind_asked?(node, method)
        body = method&.node
        return false if body.nil?

        KindAsked.new(node.slice).tap { |found| body.accept(found) }.found
      end

      # What to write in place of `find_by(name)`.
      # @param given [Prism::Node] the argument
      def named(method, given, found)
        names = found.names
        return "name the column: #{method}(#{names.first}: #{given.slice})" if found.kind == :value
        return "name the column of each value" if names.nil?

        pairs = names.map { |name| "#{name}: #{name}" }.join(", ")
        "take the values apart: #{names.join(", ")} = #{found.node.slice.gsub(/\s+/, " ")}, then #{method}(#{pairs})"
      end

      private

      # What a call on self reaches: of a concern, only itself.
      def owners(owner)
        return nil if owner.nil?
        return [owner] if owner.kind == :module && @app.render_sites.concern?(owner)

        @classes.controller?(owner) ? @classes.chain(owner).owners : nil
      end

      # The method a bare name surely calls: self is the controller, and no
      # class defines another of the name, its own neither (in the other
      # branch of an `if`, say).
      def reader(node, call, owners)
        return nil unless call.in_instance? && @classes.settled?(call.owner)

        found = @app.params_reads.called(node, owners)
        name = node.name.to_s
        found if found && @classes.definitions(name) == 1 && !@classes.unsure.include?(name)
      end

      def kind(filters)
        first = filters.first
        bare = first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)
        return bare ? :list : nil if filters.size > 1
        return :value if bare
        return nil unless first.is_a?(Prism::KeywordHashNode) && first.elements.size == 1

        pair = first.elements.first
        :list if pair.is_a?(Prism::AssocNode) && pair.value.is_a?(Prism::ArrayNode) && pair.value.elements.empty?
      end

      # Notes whether a method asks what kind of value an expression is.
      class KindAsked < Prism::Visitor
        ASKS = %i[is_a? kind_of? instance_of? respond_to? class].freeze

        attr_reader :found

        def initialize(asked)
          super()
          @asked = asked
          @found = false
        end

        def visit_call_node(node)
          @found ||= if node.name == :=== then asked?(node.arguments&.arguments.to_a.first)
                     else ASKS.include?(node.name) && asked?(node.receiver)
                     end
          super
        end

        ParamsReads::Compared::SUBJECTS.each do |kind, part|
          define_method(:"visit_#{kind}_node") do |node|
            @found ||= asked?(node.public_send(part))
            super(node)
          end
        end

        private

        def asked?(node) = !node.nil? && node.slice == @asked
      end
    end
  end
end
