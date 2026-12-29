require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/scan/schema_reader"
require "cybertrain/ident"

module Cybertrain
  module CLI
    module Port
      # The database: its adapter, its schema, the migrations, and the parts
      # of it that no schema file of CyberTrain's holds.
      class DatabaseScan < Scan
        CODE = ["app/**/*.rb", "lib/**/*.rb", "config/initializers/**/*.rb", "db/migrate/**/*.rb"].freeze
        # Active Record's schema statements that Cybertrain::Migration::Base
        # does not have.
        STEPS = %i[change_table create_join_table drop_join_table rename_index add_timestamps remove_timestamps
                   remove_columns change_column_comment change_table_comment add_check_constraint
                   remove_check_constraint add_belongs_to remove_belongs_to add_exclusion_constraint
                   add_unique_constraint enable_extension disable_extension create_enum up_only
                   disable_ddl_transaction! change_foreign_key].freeze
        KEY_TYPES = %w[bigint integer primary_key serial bigserial].freeze
        VIRTUAL = /CREATE\s+VIRTUAL\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:\w+\.)?["'`]?(\w+)/i
        TRIGGER = /CREATE\s+(?:TEMP(?:ORARY)?\s+)?TRIGGER\s+(?:IF\s+NOT\s+EXISTS\s+)?["'`]?([\w#]+)/i

        # +transactions+: [path, node] of every `transaction` call; +tables+:
        # gives the name of the table of an entry of +index+.
        def initialize(source, index, schema, transactions, tables)
          super(source)
          @index = index
          @schema = schema
          @transactions = transactions
          @tables = tables
        end

        private

        def scan
          @source.guard("config/database.yml") { adapter }
          second_databases
          @source.each_file("db/migrate/**/*.rb") { |path| migration(path) }
          hit("database.structure_sql", "db/structure.sql", 1) if @source.exist?("db/structure.sql")
          own_tables.each { |table| @source.guard(table.path) { table(table) } }
          sql_objects
          immediate
        end

        def adapter
          path, line = @schema.adapter_place
          case @schema.adapter
          when "sqlite3", "mysql2" then nil
          when "postgresql" then hit("database.postgresql", path, line, "adapter: postgresql")
          when "" then hit("database.adapter_unknown", path, line)
          else hit("database.adapter", path, line, "adapter: #{@schema.adapter}")
          end
          return unless @source.exist?("config/database.yml")

          @source.text("config/database.yml").each_line.with_index(1) do |text, number|
            hit("database.pragmas", "config/database.yml", number, text.strip) if text.match?(/^\s*pragmas:/)
          end
        end

        # Solid Queue, Cache and Cable keep theirs in the application's one
        # database when they are ported, so their schema files are no news.
        def second_databases
          @source.each_file("db/*_schema.rb") do |path|
            table = Ast.calls(@source.ruby(path)).find do |call|
              name = Ast.positional(call).first
              call.name == :create_table && !solid?(Ast.literal(name).to_s)
            end
            hit("database.second_database", path, table) if table
          end
        end

        def solid?(table) = table.start_with?("solid_")

        def migration(path)
          tree = @source.ruby(path)
          return unless tree

          classes = Ast.each(tree).grep(Prism::ClassNode)
          migration = classes.find { |node| node.superclass&.slice.to_s.include?("Migration") }
          hit("database.migration", path, migration) if migration
          Ast.calls(tree).each do |call|
            hit("database.migration_step", path, call) if call.receiver.nil? && STEPS.include?(call.name)
          end
        end

        def own_tables
          @schema.tables.values.reject { |table| SchemaReader.framework_table?(table.name) || solid?(table.name) }
        end

        def table(table)
          key(table)
          table.columns.each { |column| column(table, column) }
        end

        def key(table)
          return if KEY_TYPES.include?(table.key_type) && !table.options.key?("primary_key")

          rule = table.key_type.empty? || KEY_TYPES.include?(table.key_type) ? "database.no_id" : "database.key_type"
          return if rule == "database.no_id" && join_tables.include?(table.name)

          hit(rule, table.path, table.line, "create_table #{table.name.inspect}")
        end

        # The tables that a has_and_belongs_to_many reads, which need no `id`:
        # the one it names, or those Rails names after its two sides.
        def join_tables
          @join_tables ||= @index.entries.flat_map do |entry|
            entry.calls("has_and_belongs_to_many").flat_map do |call|
              named = @index.options(call)["join_table"]
              next [Ast.literal(named)] if named

              @index.owners(entry).map { |owner| join_name(*[@tables.call(owner), other_table(owner, call)].sort) }
            end
          end
        end

        def other_table(owner, call)
          other = @index.other_end(owner, call)
          other && @index.model?("::#{other.name}") ? @tables.call(other) : @index.first_name(call).to_s
        end

        # A common beginning (`music_artists`, `music_records`) stands once.
        def join_name(one, two) = "#{one}\0#{two}".sub(/\A(.*_)(.+)\0\1/, "\\1\\2_").tr("\0", "_")

        def column(table, column)
          rules = []
          rules << "database.decimal" if column.type == "decimal"
          rules << "database.time_column" if column.type == "time"
          rules << "database.json_root" if %w[json jsonb].include?(column.type) && array?(column.default)
          rules << "database.column_name" if Ident.reserved_column?(column.name) || Ident.keyword?(column.name)
          rules.each { |rule| hit(rule, column.path, column.line, "#{table.name}.#{column.name}") }
        end

        def array?(node) = node.is_a?(Prism::ArrayNode) || (node && Ast.literal(node) == "[]")

        # Virtual tables, triggers and SQL functions, each at the first place
        # that makes it: the schema before the migrations, and those before
        # the application's code.
        def sql_objects
          seen = {}
          ["db/schema.rb", "db/structure.sql", *@source.files("db/migrate/**/*.rb"),
           *@source.files(*(CODE - ["db/migrate/**/*.rb"]))].each do |path|
            next unless @source.exist?(path)

            @source.guard(path) do
              created_by_sql(path, seen)
              created_by_ruby(path, seen) if path.end_with?(".rb")
            end
          end
        end

        def created_by_sql(path, seen)
          { VIRTUAL => "database.virtual_table", TRIGGER => "database.trigger" }.each do |pattern, rule|
            text = @source.text(path)
            text.scan(pattern) do |(name)|
              line = @source.line_at(path, Regexp.last_match.byteoffset(0).first)
              # A name put together in Ruby is another one each time.
              once(seen, rule, name.include?("#") ? "line #{line}" : name, path, line)
            end
          end
        end

        def created_by_ruby(path, seen)
          Ast.calls(@source.ruby(path)).each do |call|
            case call.name
            when :create_virtual_table
              name = Ast.positional(call).first
              once(seen, "database.virtual_table", name && Ast.literal(name), path, call.location.start_line)
            when :create_function
              hit("database.sql_function", path, call) if call.receiver && Ast.positional(call).any?
            end
          end
        end

        def once(seen, rule, name, path, line)
          return if name.nil? || seen.key?([rule, name])

          seen[[rule, name]] = true
          hit(rule, path, line, name)
        end

        def immediate
          return unless @schema.immediate?

          @transactions.each { |path, node| hit("database.immediate", path, node) }
        end
      end
    end
  end
end
