require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/scan/migrations"
require "cybertrain/cli/port/scan/schema_reader"
require "cybertrain/ident"

module Cybertrain
  module CLI
    module Port
      # The database: its adapter, its schema, the migrations, and the parts
      # of it that no schema file of CyberTrain's holds.
      class DatabaseScan < Scan
        CODE = ["app/**/*.rb", "lib/**/*.rb", "config/initializers/**/*.rb", "db/migrate/**/*.rb"].freeze
        NUMBERED = %w[bigint integer primary_key serial bigserial].freeze
        KEY_TYPES = (NUMBERED + %w[uuid string]).freeze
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
          @findings.concat(MigrationScan.new(@source).run)
          hit("database.structure_sql", "db/structure.sql", 1) if @source.exist?("db/structure.sql")
          own_tables.each { |table| @source.guard(table.path) { table(table) } }
          framework_keys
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

        def own_tables
          @schema.tables.values.reject { |table| SchemaReader.framework_table?(table.name) || solid?(table.name) }
        end

        def table(table)
          key(table)
          table.columns.each { |column| column(table, column) }
        end

        def key(table)
          return if KEY_TYPES.include?(table.key_type)

          none = table.key_type.empty?
          return if none && (join_tables.include?(table.name) || named_key?(table))

          hit(none ? "database.no_id" : "database.key_type", table.path, table.line, "create_table #{table.name.inspect}")
        end

        # Whether the model of a table without a key names one.
        def named_key?(table)
          @index.models.any? do |entry|
            next false unless entry.kind != :sti && @tables.call(entry) == table.name

            name = ModelScan.written_key(entry)
            !name.nil? && table.key?(name)
          end
        end

        # Active Storage's tables and Action Text's, whose rows CyberTrain
        # numbers.
        def framework_keys
          @schema.tables.each_value do |table|
            next if !SchemaReader.framework_table?(table.name) || NUMBERED.include?(table.key_type)

            hit("database.key_type", table.path, table.line, "create_table #{table.name.inspect}")
          end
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
