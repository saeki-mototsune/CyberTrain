module Cybertrain
  module Check
    module Rules
      # A question whose answer is the same for every record: an integer
      # column that takes no NULL, `id` among them, is 0 and never nil in a
      # record that is not saved yet, and 0 is not blank (docs/design.md
      # D285). Rails has nil there, so `if @post.id.present?` asks whether the
      # record is saved; here it is always true.
      module NeverBlank
        RULE = "integer-never-blank"
        RULES = [
          Rule.new(RULE, "warning", "`present?`, `blank?`, `presence` or `nil?` of an integer column that is 0, not nil, before the save")
        ].freeze
        ANSWERS = { "present?" => "always true", "blank?" => "always false", "nil?" => "always false",
                    "presence" => "never nil" }.freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @findings = findings
            @types = app.types
            @models = @types.models
          end

          def run
            @types.uses.each { |use| judge(use) if ANSWERS.key?(use.name) }
          end

          private

          def judge(use)
            read = use.node.receiver
            return unless read.is_a?(Prism::CallNode) && read.arguments.nil? && read.block.nil?
            # `post&.id.nil?` asks about the post.
            return if read.safe_navigation?

            model = model_of(read, use.place)
            return if model.nil? || !integer?(model, read.name.to_s)

            # Here, where the reader is gen's.
            return if @models.own?(model, read.name.to_s)

            @findings.add(RULE, use.source.span(use.node.message_loc), message(use, read), fixes: [fix(use, read)])
          end

          def model_of(read, place)
            own = read.receiver.nil? || read.receiver.is_a?(Prism::SelfNode)
            on = own ? place.self_type : @types.type_of(read.receiver, place)
            atom = on&.present&.only
            atom.of if atom&.kind == :record
          end

          def integer?(model, name)
            column = @models.column_of(model, name)
            return false unless @types.column(model, name).present.only&.kind == :integer

            found = @models.table(model).source_table.columns.find { |each| each.name == column }
            found.nil? ? column == "id" : !found.null
          end

          def message(use, read)
            "#{read.slice} is 0 before the save, not nil: #{use.name} is #{ANSWERS[use.name]}"
          end

          def fix(use, read)
            return Fix.hint("compare with 0: #{read.slice}.positive?") unless read.name == :id

            owner = read.receiver.nil? ? "" : "#{read.receiver.slice}."
            Fix.hint("ask the record: #{owner}#{%w[blank? nil?].include?(use.name) ? "new_record?" : "persisted?"}")
          end
        end
      end
    end
  end
end
