module Cybertrain
  module Check
    module Rules
      # `params.expect(:id)["id"]`, as it was written before D266: the call
      # answers the value now, and a String asked for "id" is nil, which a
      # `find_by(pin: ...)` takes for IS NULL. gen refuses it on the call
      # itself (Gen::ExpectScan); this also follows a local variable.
      module ExpectedValues
        RULE = "params-name-on-value"
        RULES = [Rule.new(RULE, "error", "a name asked of the one value, or the list, that `params.expect` answers")]
                .freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @classes = app.classes
          end

          def run
            @classes.calls.each do |call|
              next unless call.name == :[] && call.node.receiver && call.arguments.size == 1
              next if Classes.literal(call.arguments.first).nil? || !controllers?(call.owner)

              expected = expected(call.node.receiver, call)
              kind = expected && answer(expected.arguments&.arguments.to_a)
              report(call, expected, kind) if kind
            end
          end

          private

          def controllers?(owner)
            owner && (@classes.controller?(owner) || (owner.kind == :module && @app.render_sites.concern?(owner)))
          end

          # The `params.expect(...)` a value is: written there, or in the one
          # line that gives the local variable its value.
          def expected(node, call, depth = 0)
            return nil if depth > 8

            case node
            when Prism::ParenthesesNode then expected(node.body, call, depth + 1)
            when Prism::StatementsNode then node.body.size == 1 ? expected(node.body.first, call, depth + 1) : nil
            when Prism::LocalVariableReadNode
              given = @app.params_reads.written(node.name, call.method)
              given && expected(given, call, depth + 1)
            when Prism::CallNode then node if node.name == :expect && params?(node.receiver)
            end
          end

          def params?(node)
            node.is_a?(Prism::CallNode) && node.name == :params && node.receiver.nil? && node.arguments.nil?
          end

          # What the filters answer, when that takes no name: :value of
          # `:id`, :list of `ids: []` and of several; nil of a level.
          def answer(filters)
            first = filters.first
            bare = first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)
            return bare ? :list : nil if filters.size > 1
            return :value if bare
            return nil unless first.is_a?(Prism::KeywordHashNode) && first.elements.size == 1

            pair = first.elements.first
            :list if pair.is_a?(Prism::AssocNode) && pair.value.is_a?(Prism::ArrayNode) && pair.value.elements.empty?
          end

          def report(call, expected, kind)
            opening = call.node.opening_loc
            closing = call.node.closing_loc
            return if opening.nil? || closing.nil?

            index = opening.join(closing)
            shown = expected.slice.gsub(/\s+/, " ")
            silent = kind == :value && call.arguments.first.is_a?(Prism::StringNode)
            says = silent ? "is nil, or part of its text" : "raises TypeError"
            answers = kind == :value ? "the value" : "a list"
            message = "#{shown} answers #{answers} now, not a level: #{index.slice} of it #{says}"
            @findings.add(RULE, call.source.span(index), message, fixes: [fix(call, index, expected)])
          end

          def fix(call, index, expected)
            if expected.arguments.arguments.size > 1
              return Fix.hint("take the values apart: a, b = #{expected.slice.gsub(/\s+/, " ")}")
            end

            Fix.replace("delete #{index.slice}", call.source.span(index), "")
          end
        end
      end
    end
  end
end
