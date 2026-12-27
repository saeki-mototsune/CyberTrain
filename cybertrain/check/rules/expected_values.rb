module Cybertrain
  module Check
    module Rules
      # `params.expect(:id)["id"]`, as it was written before D266: the call
      # answers the value now, and a String asked for "id" is nil, which a
      # `find_by(pin: ...)` takes for IS NULL. gen refuses it on the call
      # itself (Gen::ExpectScan); this also follows a local variable and a
      # method that is nothing but the call. `params.expect(:token)["-"]` is
      # Ruby's substring test: a String asked of the value is reported only
      # when it is the value's own name.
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

              owners = Classes.literal(call.arguments.first) && owners(call.owner) or next
              expected = expected(call.node.receiver, call, owners, call.method)
              filters = expected ? expected.arguments&.arguments.to_a : []
              kind = answer(filters)
              report(call, expected, kind) if kind && !substring?(call, filters, kind)
            end
          end

          private

          # What a call on self reaches: of a concern, only itself.
          def owners(owner)
            return nil if owner.nil?
            return [owner] if owner.kind == :module && @app.render_sites.concern?(owner)

            @classes.controller?(owner) ? @classes.chain(owner).owners : nil
          end

          def substring?(call, filters, kind)
            index = call.arguments.first
            kind == :value && index.is_a?(Prism::StringNode) && index.unescaped != Classes.literal(filters.first)
          end

          # The `params.expect(...)` a value is: written there, in the one line
          # that gives the local variable its value, or as all that a method
          # does.
          def expected(node, call, owners, method, depth = 0)
            return nil if depth > 8

            case node
            when Prism::ParenthesesNode then expected(node.body, call, owners, method, depth + 1)
            when Prism::StatementsNode
              node.body.size == 1 ? expected(node.body.first, call, owners, method, depth + 1) : nil
            when Prism::LocalVariableReadNode
              given = @app.params_reads.written(node.name, method)
              given && expected(given, call, owners, method, depth + 1)
            when Prism::CallNode
              return node if node.name == :expect && @app.params_reads.value(node.receiver, owners, method) == [:top]

              found = reader(node, call, owners)
              found && expected(found.body, call, owners, found, depth + 1)
            end
          end

          # The method a bare name surely calls: self is the controller, and
          # no class defines another of the name, its own neither (in the
          # other branch of an `if`, say).
          def reader(node, call, owners)
            return nil unless call.in_instance? && @classes.settled?(call.owner)

            found = @app.params_reads.called(node, owners)
            name = node.name.to_s
            found if found && @classes.definitions(name) == 1 && !@classes.unsure.include?(name)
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

            # `.[]("pin")`, which an edit of the brackets would leave half of.
            operator = call.node.call_operator_loc
            index = (operator || opening).join(closing)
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

            return Fix.hint("delete #{index.slice}") if call.node.call_operator_loc

            Fix.replace("delete #{index.slice}", call.source.span(index), "")
          end
        end
      end
    end
  end
end
