module Cybertrain
  module Check
    module Rules
      module Queries
        # The arguments of a call of the application's Ruby, and how they fit
        # the method it runs.
        class Arguments
          # Why a call raises ArgumentError: node is the argument at fault, nil
          # for the call itself; keyword: the name of one there is not.
          Misfit = Struct.new(:words, :node, :keyword)

          # The arguments but for the block, `name: value` pairs together as one
          # at the end.
          # @return [Array<Prism::Node>]
          attr_reader :positional

          # @param node [Prism::CallNode]
          def initialize(node)
            @positional = node.arguments&.arguments.to_a
            @passes_block = node.block.is_a?(Prism::BlockArgumentNode)
          end

          # Whether some arguments are not written out.
          def splat?
            @positional.any? do |node|
              node.is_a?(Prism::SplatNode) || node.is_a?(Prism::ForwardingArgumentsNode) ||
                (node.is_a?(Prism::KeywordHashNode) && node.elements.any?(Prism::AssocSplatNode))
            end
          end

          # The pairs of a Hash given at a place, nil for another argument.
          def pairs(at)
            node = @positional[at]
            node.elements if node.is_a?(Prism::KeywordHashNode) || node.is_a?(Prism::HashNode)
          end

          # What Ruby says of the call, nil when it takes the arguments.
          # @param method [Prism::DefNode] the method it runs
          # @return [Misfit, nil]
          def misfit(method)
            return nil if splat? || !method.is_a?(Prism::DefNode)

            given = method.parameters
            keywords = given ? given.keywords : []
            takes = keywords.any? || any_keyword?(given)
            named = @positional.last if takes && @positional.last.is_a?(Prism::KeywordHashNode)
            count = @positional.size - (named ? 1 : 0)
            wrong_count(given, count) || (named && !any_keyword?(given) && wrong_keyword(keywords, named))
          end

          private

          def wrong_count(given, count)
            least = given ? given.requireds.size : 0
            most = given&.rest || forwards?(given) ? nil : least + (given ? given.optionals.size : 0)
            return nil if count >= least && (most.nil? || count <= most)

            takes = if most.nil? then "#{least} or more arguments"
                    elsif most.zero? then "no argument"
                    elsif least == most then "#{most} argument#{"s" if most > 1}"
                    else "#{least} to #{most} arguments"
                    end
            Misfit.new("takes #{takes}, not #{count}", count > least ? @positional[most] : nil, nil)
          end

          def forwards?(given) = given&.keyword_rest.is_a?(Prism::ForwardingParameterNode)

          # `**queries`.
          def any_keyword?(given) = given&.keyword_rest.is_a?(Prism::KeywordRestParameterNode)

          def wrong_keyword(keywords, named)
            names = keywords.map { |keyword| keyword.name.to_s }
            pair = named.elements.find do |each|
              name = each.is_a?(Prism::AssocNode) && Classes.literal(each.key)
              name && !names.include?(name)
            end
            return nil if pair.nil?

            name = Classes.literal(pair.key)
            Misfit.new("has no keyword #{name}:, only #{names.map { |each| "#{each}:" }.join(", ")}", pair, name)
          end
        end
      end
    end
  end
end
