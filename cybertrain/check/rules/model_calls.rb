require "cybertrain/check/pending_migrations"

module Cybertrain
  module Check
    module Rules
      # A method called in the application's Ruby on a model, a record, a
      # relation or an Array of records that has none of the name: a
      # NoMethodError once the line runs. What a value is comes from
      # App#types, what answers from the classes gen writes, app/models and
      # the framework's own sources.
      module ModelCalls
        RULES = [
          Rule.new("model-undefined-method", "error", "a method that a model, a record or a relation does not have")
        ].freeze
        RULE = "model-undefined-method"

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @types = app.types
            @models = @types.models
          end

          def run
            @types.uses.each { |use| judge(use) }
          end

          private

          def judge(use)
            return if use.call.guarded || asked?(use.name)

            atoms = use.on.atoms
            return unless atoms.any? { |atom| atom.model? || atom.kind == :array }

            answers = atoms.map { |atom| answers?(atom, use) }
            return if answers.include?(true) && answers.uniq.size == 1
            return @findings.leave_unjudged unless answers.all?(false)

            undefined(use, atoms.first)
          end

          # Whether the application asks some object for the method first.
          def asked?(name)
            @asked ||= @app.classes.calls.select { |call| %i[respond_to? try method_defined?].include?(call.name) }
                           .to_set { |call| Classes.literal(call.arguments.first) }
            @asked.include?(name)
          end

          # true, false, nil for not known.
          def answers?(atom, use)
            return @models.answers?(atom, use.name, loosely: use.implicit) if atom.model?
            return nil unless atom.kind == :array

            query?(atom, use.name) ? @models.array_answers?(use.name) : true
          end

          # Whether the name is one of the records' relation: an Array has
          # other methods than those read here only from code that adds them.
          def query?(array, name)
            item = array.of.only
            item&.kind == :record && @models.answers?(Types::Atom.new(:relation, item.of), name) == true
          end

          def undefined(use, atom)
            near = near(use, atom)
            @findings.add(RULE, use.source.span(use.node.message_loc || use.node), message(use, atom),
                          severity: use.severity, did_you_mean: near, fixes: fixes(use, atom, near))
          end

          def near(use, atom)
            return [] if atom.kind == :array

            Check.similar(use.name, @models.dictionary(atom).select { |name| name.end_with?("=") == use.name.end_with?("=") })
          end

          def message(use, atom)
            case atom.kind
            when :class then "#{atom.of} has no class method \"#{use.name}\""
            when :record then "#{atom.of} has no method \"#{use.name}\""
            when :relation then "a relation of #{atom.of} has no method \"#{use.name}\""
            else "an Array of #{atom.of.only.of} records has no method \"#{use.name}\", which is a relation's"
            end
          end

          def fixes(use, atom, near)
            known = turned(use, atom)
            return known if known

            close = Check.nearest(use.name, near)
            fixes = PendingMigrations.fixes(@app, use.name.delete_suffix("="))
            if close
              bare = close.delete_suffix("=")
              fixes << Fix.replace("use #{bare}", use.source.span(use.node.message_loc), bare)
            end
            fixes << Fix.hint(define(use, atom))
          end

          def define(use, atom)
            file = "app/models/#{Inflector.underscore(atom.of)}.rb"
            case atom.kind
            when :record then "define #{use.name} in #{file}, or add the column"
            when :class then "define self.#{use.name} in #{file}, or a scope of the name"
            else "define a scope #{use.name} in #{file}"
            end
          end

          # What does the same on what the value is, nil when nothing is known
          # to.
          def turned(use, atom)
            name = use.name
            case atom.kind
            when :array then [Fix.hint("call #{name} before the relation is turned into an Array")]
            when :record then bang(use)
            when :class, :relation
              of_attribute(use, atom) || (atom.kind == :relation ? on_relation(use, atom) : on_class(use, atom))
            end
          end

          def on_relation(use, atom)
            return [renamed(use, "build")] if use.name == "new"
            return [to_array(use, ".to_a")] if array?(use.name)
            return nil unless @models.answers?(Types::Atom.new(:class, atom.of), use.name) == true

            [Fix.hint("make #{use.name} a scope of #{atom.of}: its class methods are not its relations'")]
          end

          def on_class(use, atom)
            if array?(use.name) && !@models.answers?(Types::Atom.new(:relation, atom.of), use.name)
              return [to_array(use, ".all.to_a")]
            end
            if @models.answers?(Types::Atom.new(:relation, atom.of), use.name) == true
              return [use.implicit ? Fix.hint("call it on all") : inserted(use, "call it on #{atom.of}.all", ".all")]
            end
            return nil unless @models.answers?(Types::Atom.new(:record, atom.of), use.name) == true

            [Fix.hint("#{use.name} is a record's method: call it on one")]
          end

          def array?(name) = [].methods.include?(name.to_sym)

          def to_array(use, how)
            return Fix.hint("call it on an Array: #{how.delete_prefix(".")}") if use.implicit

            inserted(use, "call it on the Array of records: #{how}", how)
          end

          def inserted(use, description, text)
            at = use.source.span(use.node.call_operator_loc).from
            Fix.replace(description, Span.new(use.source.file, at, at), text)
          end

          def renamed(use, name) = Fix.replace("use #{name}", use.source.span(use.node.message_loc), name)

          # `Post.find_by_title(x)`: Rails' finders by name.
          def of_attribute(use, atom)
            bang, column = use.name.match(/\Afind_by_(\w+)(!?)\z/)&.then { |found| [found[2], found[1]] }
            return nil unless column && @models.columns(atom.of).key?(column)

            given = use.call.arguments
            words = "use find_by#{bang}(#{column}: ...)"
            alone = given.size == 1 && use.node.arguments.arguments.size == 1
            return [Fix.hint(words)] unless alone && use.node.opening_loc

            at = use.source.span(given.first).from
            [Fix.new(words, nil, [Edit.new(use.source.span(use.node.message_loc), "find_by#{bang}"),
                                  Edit.new(Span.new(use.source.file, at, at), "#{column}: ")])]
          end

          def bang(use)
            case use.name
            when "update!" then [Fix.hint("use update and look at its answer, or assign_attributes and then save!")]
            when "destroy!", "delete" then [Fix.hint("use destroy")]
            when "update_attributes" then [renamed(use, "update")]
            end
          end
        end
      end
    end
  end
end
