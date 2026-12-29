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
      #   the name is ambiguous. Judged only where the text stands in the
      #   source and the tables are known.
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
            @app.types.uses.each { |use| plan(use) }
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

          def keeps(use)
            plan = @plans[use.node.receiver]
            return if plan.nil? || plan.through? || !plan.declared || plan.dependent != :none || plan.fk_null

            key = "#{plan.target_table}.#{plan.foreign_key}"
            @findings.add(KEEPS, use.source.span(use.node),
                          "#{plan.name}.#{use.name} sets #{key} to NULL, which the column does not take",
                          severity: use.severity,
                          fixes: [Fix.hint("write dependent: :delete_all or :destroy on has_many :#{plan.name}")])
          end

          def condition(use)
            text = sql(use.node)
            ambiguous(use, text, "write") if text
          end

          # The conditions that the scope's own lambda has.
          def scope(use)
            return if way(use.node).nil?

            texts(@models.scope(use.model.of, use.name)).each do |text|
              ambiguous(use, text, "in scope :#{use.name} write")
            end
          end

          def texts(declared)
            body = declared&.arguments.to_a[1]
            body = body.body if body.is_a?(Prism::LambdaNode)
            found = []
            waiting = [body].compact
            while (node = waiting.shift)
              waiting.concat(node.compact_child_nodes)
              found << sql(node) if node.is_a?(Prism::CallNode) && CONDITIONS.include?(node.name.to_s) && on_self?(node)
            end
            found.compact
          end

          # `where(...)`, `where(...).where(...)`: on the scope's own relation.
          def on_self?(node)
            node = node.receiver while node.receiver.is_a?(Prism::CallNode)
            node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
          end

          # The text of `where("...")` and `where(["...", value])`.
          def sql(node)
            given = node.arguments&.arguments&.first
            given = given.elements.first if given.is_a?(Prism::ArrayNode)
            given.unescaped if given.is_a?(Prism::StringNode)
          end

          def ambiguous(use, text, write)
            tables = way(use.node)&.map(&:step_table)
            return if tables.nil?

            column = names(text).find { |name| tables.count { |table| column?(table, name) } > 1 }
            return if column.nil?

            others = tables.uniq - [tables.last]
            message = "#{column} is a column of #{tables.last} and of #{others.join(" or ")}, which this through joins"
            @findings.add(AMBIGUOUS, use.source.span(use.node), message,
                          severity: use.severity, fixes: [Fix.hint("#{write} #{tables.last}.#{column}")])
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

          # The names that stand alone: not `tags.name`, `:name`, `lower(...)`
          # nor in quotes. A subquery has tables of its own.
          def names(text)
            return [] if text.match?(/\bselect\b/i)

            bare = text.gsub(/'[^']*'|"[^"]*"/, " ")
            bare.scan(/(?<![\w.:`])([a-z_]\w*)(?!\w|\s*[.(])/i).flatten.map(&:downcase).uniq
          end

          def column?(table, name) = columns(table).include?(name)

          def columns(table)
            @columns ||= {}
            @columns[table] ||= begin
              found = @app.schema.tables.find { |each| each.name == table }
              names = found&.columns.to_a.map(&:name)
              found.nil? || found.without_id? ? names : ["id", *names]
            end
          end
        end
      end
    end
  end
end
