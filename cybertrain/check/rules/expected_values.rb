require "cybertrain/check/expect_answers"
require "cybertrain/check/rules/assignments"
require "cybertrain/generator/expect_argument"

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
      #
      # The Hash was also given whole to what takes a record's attributes,
      # `Post.create(params.expect(:title))`, which raises for the value.
      module ExpectedValues
        RULE = "params-name-on-value"
        RULES = [
          Rule.new(RULE, "error", "the value, or the list, that `params.expect` answers taken for a Hash: asked for a name, " \
                                  "or given as a record's attributes")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @classes = app.classes
            @answers = ExpectAnswers.new(app)
          end

          def run
            @classes.calls.each do |call|
              next unless call.name == :[] && call.node.receiver && call.arguments.size == 1
              next unless Classes.literal(call.arguments.first)

              found = @answers.of(call.node.receiver, call) or next
              next if substring?(call, found.filters, found.kind)
              # Only one that may still be a Hash is asked what it is.
              next if @answers.kind_asked?(call.node.receiver, call.method)

              report(call, found.node, found.kind)
            end
            @app.types.uses.each { |use| attributes(use) }
          end

          private

          def substring?(call, filters, kind)
            index = call.arguments.first
            kind == :value && index.is_a?(Prism::StringNode) && index.unescaped != Classes.literal(filters.first)
          end

          # `post.update(params.expect(:title))`, which took the Hash whole.
          def attributes(use)
            atom = use.model
            return if atom.nil? || use.call.guarded || !taking?(use, atom)

            given = use.node.arguments&.arguments.to_a
            models = @app.types.models
            return if given.size != 1 || models.unread || models.own?(atom.of, use.name) || models.opened?(atom)

            found = @answers.of(given.first, use.call) or return
            return if @answers.kind_asked?(given.first, use.call.method)

            answers = found.kind == :value ? "the value" : "a list"
            message = "#{shown(found.node)} answers #{answers} now, " \
                      "not a Hash of attributes: #{use.name} raises ArgumentError"
            fix = Fix.hint(@answers.named(use.name, given.first, found))
            @findings.add(RULE, use.source.span(given.first), message, severity: use.severity, fixes: [fix])
          end

          def taking?(use, atom)
            return Assignments::TAKING[:record].include?(use.name) if atom.kind == :record

            Gen::ExpectArgument::FINDING.include?(use.name) || Assignments::TAKING[atom.kind]&.include?(use.name)
          end

          def shown(node) = node.slice.gsub(/\s+/, " ")

          def report(call, expected, kind)
            opening = call.node.opening_loc
            closing = call.node.closing_loc
            return if opening.nil? || closing.nil?

            # `.[]("pin")`, which an edit of the brackets would leave half of.
            operator = call.node.call_operator_loc
            index = (operator || opening).join(closing)
            silent = kind == :value && call.arguments.first.is_a?(Prism::StringNode)
            says = silent ? "is nil, or part of its text" : "raises TypeError"
            answers = kind == :value ? "the value" : "a list"
            message = "#{shown(expected)} answers #{answers} now, not a level: #{index.slice} of it #{says}"
            @findings.add(RULE, call.source.span(index), message, fixes: [fix(call, index, expected)])
          end

          def fix(call, index, expected)
            if expected.arguments.arguments.size > 1
              return Fix.hint("take the values apart: a, b = #{shown(expected)}")
            end

            return Fix.hint("delete #{index.slice}") if call.node.call_operator_loc

            Fix.replace("delete #{index.slice}", call.source.span(index), "")
          end
        end
      end
    end
  end
end
