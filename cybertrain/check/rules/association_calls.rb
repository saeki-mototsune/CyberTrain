require "cybertrain/check/rules/queries/condition_names"

module Cybertrain
  module Check
    module Rules
      # Two calls on an association that the database refuses:
      #
      # - `article.comments.delete_all` where the has_many has no `dependent:`,
      #   which sets the key to NULL, as Rails does, and the key takes none. A
      #   warning, as it fails only once there are rows.
      # - `post.tags.where("created_at > ?", day)`, also in a scope of Tag: a
      #   through joins the table between, and where that has the column too,
      #   the name is ambiguous. An error, so judged only where the text
      #   stands in the source, is read to its end (ConditionNames) and is
      #   sent for certain: of a scope, only one that is a single `where`.
      module AssociationCalls
        KEEPS = "association-keeps-rows"
        AMBIGUOUS = "query-ambiguous-column"
        RULES = [
          Rule.new(KEEPS, "warning", "rows taken off a has_many without `dependent:` whose key cannot be NULL"),
          Rule.new(AMBIGUOUS, "error", "SQL text on a through that names a column two of its tables have")
        ].freeze

        # What takes rows off a has_many by its `dependent:`.
        REMOVING = %w[delete_all clear delete].freeze
        # What takes SQL text as a condition.
        CONDITIONS = %w[where not find_by find_by! find_sole_by exists?].freeze
        # What takes a condition back, or sends no query.
        UNDOING = %w[unscope unscoped to_sql].freeze
        # A chain of these is on the same tables.
        CHAINED = %w[where not rewhere order reorder limit offset distinct includes preload lock].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @models = app.types.models
          end

          def run
            return if @models.unread

            @plans = {}.compare_by_identity
            @undone = {}.compare_by_identity
            @app.types.uses.each do |use|
              plan(use)
              undone(use.node) if UNDOING.include?(use.name)
            end
            @app.types.uses.each do |use|
              next unless use.model&.kind == :relation && !use.call.guarded

              keeps(use) if REMOVING.include?(use.name)
              condition(use) if CONDITIONS.include?(use.name)
              scope(use) if @models.scope?(use.model.of, use.name)
            end
          end

          private

          # Notes the call when it is the reader of a has_many.
          def plan(use)
            return unless use.model&.kind == :record

            plan = @models.association(use.model.of, use.name)
            return if plan.nil? || plan.kind != :has_many || plan.singular? || @models.own?(use.model.of, use.name)

            @plans[use.node] = plan
          end

          def undone(node)
            @undone[node] = true while (node = node.receiver).is_a?(Prism::CallNode)
          end

          def keeps(use)
            plan = @plans[use.node.receiver]
            return if use.name == "delete_all" && !nullifies?(use.node)
            return if plan.nil? || plan.through? || !plan.declared || plan.dependent != :none || plan.fk_null

            key = "#{plan.target_table}.#{plan.foreign_key}"
            @findings.add(KEEPS, use.source.span(use.node),
                          "#{plan.name}.#{use.name} sets #{key} to NULL, which the column does not take",
                          severity: use.severity,
                          fixes: [Fix.hint("write dependent: :delete_all or :destroy on has_many :#{plan.name}")])
          end

          # `delete_all`, `delete_all(:nullify)`: any other argument has the
          # rows deleted.
          def nullifies?(node)
            given = node.arguments&.arguments
            given.nil? || (given.first.is_a?(Prism::SymbolNode) && given.first.unescaped == "nullify")
          end

          def condition(use)
            text = sql(use.node)
            ambiguous(use, text, "write") if text
          end

          # A scope that is one `where` and no more: whether another sends its
          # text, and on which tables, is not certain.
          def scope(use)
            return if way(use.node).nil?

            body = @models.scope(use.model.of, use.name)&.arguments.to_a[1]
            body = body.body if body.is_a?(Prism::LambdaNode)
            only = body.body.first if body.is_a?(Prism::StatementsNode) && body.body.size == 1
            return unless only.is_a?(Prism::CallNode) && only.name == :where && only.receiver.nil?

            text = sql(only)
            ambiguous(use, text, "in scope :#{use.name} write") if text
          end

          # The text of `where("...")` and `where(["...", value])`.
          def sql(node)
            given = node.arguments&.arguments&.first
            given = given.elements.first if given.is_a?(Prism::ArrayNode)
            given.unescaped if given.is_a?(Prism::StringNode)
          end

          def ambiguous(use, text, write)
            tables = way(use.node)&.map(&:step_table)
            return if tables.nil? || @undone.key?(use.node)

            names = ConditionNames.of(text, tables.flat_map { |table| columns(table) }.uniq)
            return @findings.leave_unjudged if names.nil?

            column = names.find { |name| tables.count { |table| columns(table).include?(name) } > 1 }
            report(use, column, tables, write) unless column.nil?
          end

          def report(use, column, tables, write)
            having = tables.uniq.select { |table| columns(table).include?(column) }
            # A table that is joined twice has another name the second time.
            return @findings.leave_unjudged if having.size < 2

            target = tables.last
            having = [target, *(having - [target])] if having.include?(target)
            named = having.include?(target) ? [target] : having
            @findings.add(AMBIGUOUS, use.source.span(use.node),
                          "#{column} is a column of #{having.join(" and of ")}, which this through joins",
                          severity: use.severity,
                          fixes: [Fix.hint("#{write} #{named.map { |table| "#{table}.#{column}" }.join(" or ")}")])
          end

          # The steps of the through that the call's chain begins with.
          def way(node)
            while (node = node.receiver).is_a?(Prism::CallNode)
              plan = @plans[node]
              return (plan.through_path.steps if plan.through?) if plan
              return nil unless CHAINED.include?(node.name.to_s)
            end
            nil
          end

          def columns(table)
            @columns ||= {}
            @columns[table] ||= begin
              found = @app.schema.tables.find { |each| each.name == table }
              names = found&.columns.to_a.map(&:name)
              found.nil? || found.without_id? ? names : [found.key_name, *names]
            end
          end
        end
      end
    end
  end
end
