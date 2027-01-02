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

      def self.read
        defs = Types::Framework::Defs.new
        %w[helpers link_helpers asset_helpers text_helpers form_builder].each do |file|
          Prism.parse(File.read("#{Types::Framework::ROOT}/template/#{file}.rb", encoding: "UTF-8")).value.accept(defs)
        end
        arms = Arms.new.tap { |found| defs.found.fetch("helper_call").accept(found) }.found
        arms.to_h do |name, body|
          keys = Options.new(defs.found).keys(body, :kwargs)
          [name, keys && (keys + ACCEPTED.fetch(name, []))]
        end
      end
      private_class_method :read

      # The `when "name"` lines of helper_call, each with what it runs.
      class Arms < Prism::Visitor
        attr_reader :found

        def initialize = (super; @found = {})

        def visit_when_node(node)
          node.conditions.each { |name| @found[name.unescaped] = node.statements }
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
            next found << nil if node.is_a?(Prism::LocalVariableWriteNode) && read?(node.value, hash)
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
