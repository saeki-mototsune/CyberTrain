module Cybertrain
  module Check
    module Rules
      module Queries
        # Why a column's name in a query never reaches the database, or only
        # where it is not looked at: `order(:titel).count` counts, and
        # `where(titel: [])` asks for no row. The name is wrong all the same,
        # but nothing raises.
        class Unasked
          # The relation's methods that ask without its order.
          UNORDERED = %w[count size empty? exists? any? none? many? page find_each delete_all delete_by update_all update_all_sql
                         increment update_counters touch_all].to_set.freeze
          SUMMARY = /\A(?:count_by|sum_|minimum_|maximum_|average)/
          # Those of them that pick the rows of a window by it.
          WRITING = %w[delete_all delete_by update_all update_all_sql increment update_counters touch_all].freeze
          # What is compared only with an order's or a condition's column.
          CONDITIONS = %w[where not where_like where_between].freeze

          # @param types [Types::Inference]
          # @param use [Types::Inference::Use]
          def initialize(types, use)
            @types = types
            @use = use
          end

          # @param value [Prism::Node, nil] what the column is compared with
          # @return [String, nil] nil when the database is asked for the column
          def reason(value)
            nothing(value) || emptied || (ends if @use.name == "order" || CONDITIONS.include?(@use.name))
          end

          private

          def nothing(value)
            case value
            when Prism::ArrayNode
              "an empty Array matches no row" if value.elements.empty? && @use.name != "update_all"
            when Prism::RangeNode
              "a range without ends matches every row" if open?(value.left) && open?(value.right)
            end
          end

          def open?(node) = node.nil? || node.is_a?(Prism::NilNode)

          def emptied
            around = before + after
            return "none leaves no row to ask for" if around.any? { |call| call.name == :none }
            return "preloaded gives the records" if around.any? { |call| call.name == :preloaded }

            "limit(0) leaves no row to ask for" if around.any? { |call| call.name == :limit && zero?(call) }
          end

          def zero?(call)
            node = call.arguments&.arguments&.first
            node.is_a?(Prism::IntegerNode) && node.value.zero?
          end

          # What the calls that follow do with it.
          def ends
            order = @use.name == "order"
            after.each do |call|
              name = call.name.to_s
              return "#{name} runs no query" if name == "to_sql" || (of_any?(name) && !HANDED.include?(name))
              next if Types::Framework.chained.include?(name) && !name.start_with?("order")
              return nil unless order
              return "a later order takes its place" if name.start_with?("order")
              return "#{name} may set another order" if scope?(name)

              return UNORDERED.include?(name) || name.match?(SUMMARY) ? unordered(name) : nil
            end
            nil
          end

          def of_any?(name) = Object.method_defined?(name)

          HANDED = %w[tap then yield_self itself freeze instance_eval instance_exec].freeze

          def unordered(name)
            windowed = WRITING.include?(name) && (before + after).any? { |call| %i[limit offset].include?(call.name) }
            windowed ? nil : "#{name} does not look at the order"
          end

          def scope?(name)
            model = @use.model
            !model.nil? && @types.models.scope?(model.of, name)
          end

          def after = @after ||= @types.calls_after(@use.node)

          def before
            @before ||= begin
              found = []
              node = @use.node.receiver
              while node.is_a?(Prism::CallNode)
                found << node
                node = node.receiver
              end
              found
            end
          end
        end
      end
    end
  end
end
