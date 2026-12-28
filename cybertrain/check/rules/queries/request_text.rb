module Cybertrain
  module Check
    module Rules
      module Queries
        # What a controller gives a query straight from its params: a list, or
        # a value that is SQL text when the client sent a String. Followed
        # through a local variable that is written once, and a method that is
        # nothing but the value.
        #
        # Silent for a value the method compares with something: a list of the
        # texts it allows, say.
        class RequestText
          # Array's own that leave the first text in it as it came.
          SAME = %i[compact uniq to_a].freeze
          # String's, and a blank one's.
          SAME_TEXT = %i[to_s strip presence].freeze
          # Those that read one value of a level, by any key.
          READS = %i[[] fetch dig].freeze
          # Those that answer it for the one name they are given.
          NAMED = %i[expect require required].freeze
          # Those that answer another level.
          LEVELS = %i[[] fetch dig require required nested permit].freeze

          # @param app [App]
          # @param use [Types::Inference::Use]
          def initialize(app, use)
            @params = app.params_reads
            @answers = ExpectAnswers.new(app)
            @use = use
          end

          # @param node [Prism::Node] an argument of the call
          # @return [Symbol, nil] :list for a list of the request, :items for
          #   an Array of its items, :text for a value that may be a String;
          #   nil when it is neither, or was compared
          def kind(node)
            given, = @answers.origin(node, @use.call)
            return nil if given.nil?

            expected = expected(node)
            found = expected ? several(expected) : read(given)
            found unless found && @params.compared?([node.slice, given.slice].uniq, @use.call.method)
          end

          # The `params.expect` of bare names, or of a list, that the argument is.
          # @return [ExpectAnswers::Found, nil]
          def expected(node) = @answers.of(node, @use.call)

          # What to write instead, of a value that `expected` answers.
          def named(node, found) = @answers.named(@use.name, node, found)

          private

          # `expect(ids: [])` is the request's list, `expect(:a, :b)` an Array.
          def several(found)
            return :text if found.kind == :value

            found.filters.size == 1 ? :list : :items
          end

          def read(node)
            return nil unless node.is_a?(Prism::CallNode) && node.block.nil? && !node.receiver.nil?

            bare = node.arguments.nil?
            if bare && SAME.include?(node.name) && read(node.receiver) == :list then :items
            elsif bare && SAME_TEXT.include?(node.name) && read(node.receiver) == :text then :text
            elsif !level?(node.receiver) then nil
            elsif node.name == :list then :list
            elsif (READS.include?(node.name) && !bare) || (NAMED.include?(node.name) && one_name?(node)) then :text
            end
          end

          # `params`, or a level in it.
          def level?(node)
            return false unless node.is_a?(Prism::CallNode) && node.block.nil?
            return level?(node.receiver) if LEVELS.include?(node.name) && node.receiver

            node.name == :params && node.receiver.nil? && node.arguments.nil?
          end

          def one_name?(node)
            given = node.arguments&.arguments.to_a
            given.size == 1 && !Classes.literal(given.first).nil?
          end
        end
      end
    end
  end
end
