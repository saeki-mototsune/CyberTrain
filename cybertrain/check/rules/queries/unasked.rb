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
          UNORDERED = %w[count size empty? exists? any? none? one? many? length include? member? exclude? blank? present? page find_each find_in_batches in_batches delete_all delete_by update_all update_all_sql
                         increment update_counters touch_all].to_set.freeze
          SUMMARY = /\A(?:count_by|sum_|minimum|maximum|average|async_(?:count|sum|minimum|maximum|average)\z)/
          # Those of them that pick the rows of a window by it.
          WRITING = %w[delete_all delete_by update_all update_all_sql increment update_counters touch_all].freeze
          # What is compared only with an order's or a condition's column.
          CONDITIONS = %w[where not where_like where_between rewhere merge].freeze
          ORDERS = %w[order reorder].freeze
          # What takes back a part of the chain before it.
          TAKE_BACK = %w[unscope unscoped merge except only].freeze

          # @param types [Types::Inference]
          # @param use [Types::Inference::Use]
          def initialize(types, use)
            @types = types
            @use = use
          end

          # @param value [Prism::Node, nil] what the column is compared with
          # @return [String, nil] nil when the database is asked for the column
          def reason(value)
            nothing(value) || emptied || (ends if ORDERS.include?(@use.name) || CONDITIONS.include?(@use.name))
          end

          # Whether a `group` may follow, whose calculation an order can go
          # by: one does, a scope that may have one, or nothing that ends the
          # chain here.
          def grouped?
            after.any? { |call| call.name == :group || scope?(call.name.to_s) } ||
              after.all? { |call| Types::Framework.chained.include?(call.name.to_s) }
          end

          # The first scope called on what `group` answers where that is counted
          # (Cybertrain::GroupedRelation), nil for none: a `group` of records is
          # a relation. Outside app/ every one is counted.
          def scope_on_group
            return nil if @use.source.file.start_with?("app/") && !counted?

            after.each do |call|
              name = call.name.to_s
              return call if scope?(name)
              return nil unless call.name == :group || Types::Framework.chained.include?(name)
            end
            nil
          end

          # Whether the chain reads from something else than the model's table,
          # which may have other columns.
          def other_source? = (before + after).any? { |call| call.name == :from }

          private

          # Whether the first call that answers no relation is a calculation.
          def counted?
            last = after.find do |call|
              name = call.name.to_s
              call.name != :group && !scope?(name) && !Types::Framework.chained.include?(name)
            end
            !last.nil? && Gen::QueryRewrite::COUNTED.include?(last.name.to_s)
          end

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
            order = ORDERS.include?(@use.name)
            after.each do |call|
              name = call.name.to_s
              return "#{name} runs no query" if name == "to_sql" || (of_any?(name) && !HANDED.include?(name))
              return "#{name} may take it back" if TAKE_BACK.include?(name) || (name == "rewhere" && !order)
              return "a later reorder takes its place" if name == "reorder" && order
              return "#{name} may take it back" if takes_back?(name)
              next if Types::Framework.chained.include?(name) || scope?(name)
              return nil unless order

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

          # A scope the lines of which, or of a scope they call, name a method
          # that does.
          def takes_back?(name, seen = [])
            return false if seen.include?(name) || !scope?(name)

            words = @types.models.scope(@use.model.of, name)&.arguments&.[](1)&.slice.to_s.scan(/[a-z_]\w*[?!]?/)
            words.any? { |word| (TAKE_BACK + %w[reorder rewhere]).include?(word) || takes_back?(word, seen + [name]) }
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
