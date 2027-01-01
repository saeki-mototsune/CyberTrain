require "cybertrain/check/pending_migrations"

module Cybertrain
  module Check
    module Rules
      # What db/schema.rb has no index for: a foreign key, a uniqueness that
      # only the validation keeps, and the columns the application's queries
      # (Loads) find or sort rows by.
      #
      # An index serves a query whose columns hold its first one; one on an
      # expression that names the column counts, and so does a partial one, as
      # it may be meant for just that query. db/schema.rb has the indexes that
      # `execute` makes too. MySQL indexes the columns of a foreign key itself.
      module Indexes
        RULES = [
          Rule.new("index-foreign-key", "warning", "a belongs_to whose column has no index"),
          Rule.new("index-uniqueness", "warning", "a uniqueness validation without a unique index"),
          Rule.new("index-order-limit", "warning", "the newest rows by a time without an index"),
          Rule.new("index-where", "warning", "a condition on columns without an index", on: false)
        ].freeze

        def self.run(app, findings)
          return if app.schema.nil?

          Reader.new(app, findings).run
        end

        class Reader
          # Options of a `validates` line that ask for less than an index
          # keeps: some of the rows, or not the text as it is.
          LOOSER = %w[if unless on allow_blank].freeze
          # Those of `uniqueness: { ... }` that leave it what an index keeps.
          ALIKE = %w[scope message allow_nil strict].freeze
          # What a feed is sorted by.
          TIMES = %i[datetime date time].freeze

          def initialize(app, findings)
            @app = app
            @findings = findings
            @models = app.types.models
            @classes = app.classes
            @mysql = Gen::Dialect.of(".").mysql?
          end

          def run
            @app.models.each do |found|
              owners(found.model).each { |owner| uniqueness(found, owner) } if found.sti_subclasses.empty?
              found.plans.each { |plan| foreign_key(found, plan) if plan.kind == :belongs_to }
            end
            queries if %w[index-order-limit index-where].any? { |rule| @findings.enabled?(rule) }
          end

          private

          # --- the schema -----------------------------------------------------------------

          # Whether an index's first column is one of these.
          def led?(table, columns)
            columns.include?("id") || columns.include?(table.key_name) || table.indexes.any? do |index|
              index.expression.empty? ? columns.include?(index.columns.first) : names?(index.expression, columns)
            end
          end

          def names?(expression, columns)
            columns.any? { |column| expression.match?(/(?<!\w)#{Regexp.escape(column)}(?!\w)/i) }
          end

          # Whether a unique index lets these columns together be there once.
          def unique?(table, columns)
            table.indexes.any? do |index|
              next false unless index.unique

              index.expression.empty? ? (index.columns - columns).empty? : names?(index.expression, columns)
            end
          end

          def migration(table, columns, unique: false)
            text = "add_index #{table.name.inspect}, #{columns.inspect}#{", unique: true" if unique}"
            waiting = PendingMigrations.index_fixes(@app, table.name)
            waiting.empty? ? [Fix.hint("in a new migration: #{text}")] : waiting
          end

          # --- the models -------------------------------------------------------------------

          def owners(model)
            owner = @classes.owners[model]
            owner ? @classes.chain(owner).owners.reject { |each| each.name.start_with?("Cybertrain::") } : []
          end

          def foreign_key(found, plan)
            table = found.source_table
            columns = [plan.foreign_key, plan.type_column].reject { |column| column.to_s.empty? }
            return if columns.empty? || led?(table, columns)
            return if @mysql && table.foreign_keys.any? { |key| key.column == plan.foreign_key }

            @findings.add("index-foreign-key", place(found, plan),
                          "#{table.name}.#{plan.foreign_key} has no index: the rows of one #{plan.name} are found " \
                          "by reading the whole table",
                          fixes: migration(table, columns.reverse))
          end

          # The `belongs_to` line, else the class's own, which a comment may
          # stand beside: db/schema.rb is written anew by each migration.
          def place(found, plan)
            owner = owners(found.model).find { |each| declaration(each, plan) }
            if owner
              node = declaration(owner, plan)
              return node.source.span(node.node.arguments.arguments.first)
            end
            file = "app/models/#{Inflector.underscore(found.model)}.rb"
            line = File.file?(file) && @app.ruby(file).text.lines.index { |text| text.match?(/^\s*class\s/) }
            return Span.line(file, line + 1) if line

            line = Gen::SchemaPlaces.in_app(".").line_of(found.source_table.name, plan.foreign_key)
            Span.line("db/schema.rb", [line, 1].max)
          end

          def declaration(owner, plan)
            owner.declarations.find do |declared|
              declared.name == :belongs_to && Classes.literal(declared.arguments.first) == plan.name
            end
          end

          def uniqueness(found, owner)
            owner.declarations.each do |declared|
              next unless %i[validates validates! validates_uniqueness_of].include?(declared.name)

              given = Classes.pairs(declared.node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first)
              next @findings.leave_unjudged if given == :unread
              given = { "uniqueness" => given } if declared.name == :validates_uniqueness_of
              next unless given.key?("uniqueness")

              scope = scope_of(given)
              next if scope == :off
              next @findings.leave_unjudged if scope.nil?

              declared.arguments.each { |node| unique(found, declared, node, scope) }
            end
          end

          # The column a uniqueness counts within, as a list; :off for
          # `uniqueness: false`, nil where an index would ask for more.
          def scope_of(given)
            value = given["uniqueness"]
            return :off if value.is_a?(Prism::FalseNode) || value.is_a?(Prism::NilNode)
            return nil if LOOSER.any? { |name| given.key?(name) && !given[name].is_a?(Prism::FalseNode) }
            return [] if value.is_a?(Prism::TrueNode)

            options = value if value.is_a?(Hash)
            options ||= value.is_a?(Prism::HashNode) ? Classes.pairs(value) : :unread
            return nil if options == :unread

            others = options.keys - ALIKE
            others.delete("case_sensitive") if options["case_sensitive"].is_a?(Prism::TrueNode)
            return nil unless others.empty?

            options.key?("scope") ? Classes.literals(options["scope"]) : []
          end

          def unique(found, declared, node, scope)
            name = Classes.literal(node)
            table = found.source_table
            columns = [*scope, name].map { |column| @models.unaliased(found.model, column) }
            return @findings.leave_unjudged unless columns.all? { |column| @models.columns(found.model).key?(column) }
            return if unique?(table, columns)

            @findings.add("index-uniqueness", declared.source.span(node),
                          "no unique index on #{table.name} keeps #{columns.join(" and ")} unique: of two requests " \
                          "at once, both pass the validation",
                          fixes: migration(table, columns, unique: true))
          end

          # --- the queries ------------------------------------------------------------------

          def queries
            loads = @app.loads
            @findings.incomplete(%w[index-order-limit index-where], "the application has more code than it follows") if
              loads.cut
            seen = Set.new
            loads.asked.each do |asked|
              table = @models.table(asked.model).source_table
              columns = asked.query.columns
              # `where(published: true)` leaves many rows to sort.
              if columns.all? { |column| few?(asked.model, table, column) } then order(table, asked, seen)
              else condition(table, asked, seen)
              end
            end
          end

          # A list of the newest: of a table that is sorted by a name or a
          # position the rows are few, and `first` takes one now and then.
          def order(table, asked, seen)
            column, at = asked.query.orders.first
            return if column.nil? || !asked.query.limited || asked.action.nil? ||
                      led?(table, [column, *asked.query.columns])
            return if !TIMES.include?(@models.columns(asked.model)[column]) || !seen.add?([:order, table.name, column])

            @findings.add("index-order-limit", at,
                          "#{asked.action} reads the first rows of #{table.name} by #{column}, which has no index: " \
                          "each time the whole table is read and sorted",
                          fixes: migration(table, [column]))
          end

          def condition(table, asked, seen)
            columns = asked.query.columns
            return if led?(table, columns) || columns.any? { |column| few?(asked.model, table, column) }
            return unless seen.add?([:where, table.name, columns.sort])

            at = (asked.query.equal.values + asked.query.ranges.values).first
            @findings.add("index-where", at,
                          "#{table.name} is asked for by #{columns.join(" and ")}, and no index starts with " \
                          "#{columns.one? ? "it" : "either"}",
                          fixes: migration(table, asked.query.equal.keys + asked.query.ranges.keys.first(1)))
          end

          # Whether a column has few values, where an index helps little.
          def few?(model, table, column)
            type = @models.columns(model)[column]
            type == :boolean || @models.table(model).enums.any? { |enum| enum.enum_attr == column } ||
              table.foreign_keys.any? { |key| key.column == column } && @mysql || listed?(model, column)
          end

          # `validates :kind, inclusion: { in: KINDS }`.
          def listed?(model, column)
            owners(model).flat_map(&:declarations).any? do |declared|
              declared.name == :validates && declared.arguments.any? { |node| Classes.literal(node) == column } &&
                declared.node.slice.include?("inclusion:")
            end
          end
        end
      end
    end
  end
end
