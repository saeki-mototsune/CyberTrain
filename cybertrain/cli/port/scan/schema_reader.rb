require "prism"
require "cybertrain/cli/port/source"

module Cybertrain
  module CLI
    module Port
      # The tables of a Rails application, from the first of db/schema.rb,
      # db/structure.sql and the migrations (replayed by name) that it has,
      # and its adapter.
      class SchemaReader
        # `options` are the options of create_table: name => Prism node.
        Table = Struct.new(:name, :path, :line, :options, :columns, keyword_init: true) do
          # The type of the key: "bigint" unless `id: :uuid` or
          # `id: { type: :uuid, ... }` says another, "composite" for a key of
          # several columns, and "" when there is none.
          def key_type
            return "composite" if options["primary_key"].is_a?(Prism::ArrayNode)

            node = options["id"]
            return "" if node.is_a?(Prism::FalseNode)

            if node.is_a?(Prism::HashNode)
              pair = node.elements.grep(Prism::AssocNode).find { |element| Ast.key(element.key) == "type" }
              node = pair&.value
            end
            (node && Ast.literal(node)) || "bigint"
          end

          def key_name = (options["primary_key"] && Ast.literal(options["primary_key"])) || "id"

          # Whether gen takes `self.primary_key = name`: it is the table's key,
          # or a text column of a table without one.
          def key?(name)
            return key_name == name unless key_type == ""

            columns.any? { |column| column.name == name && %w[string uuid].include?(column.type) }
          end
        end
        # `default` is the column's `default:` as a Prism node, or nil.
        Column = Struct.new(:name, :type, :default, :path, :line, keyword_init: true)

        BOOKKEEPING = %w[schema_migrations ar_internal_metadata sqlite_sequence].freeze
        # Calls on a table definition that declare no column of that name.
        NOT_COLUMNS = %w[index foreign_key check_constraint unique_constraint exclusion_constraint timestamps
                         references belongs_to remove rename change column remove_index].freeze
        ADAPTERS = { "trilogy" => "mysql2", "mysql" => "mysql2", "postgis" => "postgresql",
                     "sqlite" => "sqlite3" }.freeze
        ADAPTER_GEMS = { "sqlite3" => "sqlite3", "mysql2" => "mysql2", "trilogy" => "mysql2",
                         "pg" => "postgresql" }.freeze
        SQL_TABLE = /^\s*CREATE TABLE (?:IF NOT EXISTS )?["'`]?(?:\w+\.)?(\w+)/i

        # Active Storage's tables and Action Text's, which get no model: what
        # Gen::ModelNaming answers, whose file the gem does not have.
        def self.framework_table?(name) = name.start_with?("active_storage_", "action_text_")

        def initialize(source)
          @source = source
          @tables = {}
        end

        # name => Table, in the order the application creates them.
        def tables
          return @tables if @read

          @read = true
          case origin
          when :schema then replay("db/schema.rb")
          when :structure then read_structure
          else @source.files("db/migrate/**/*.rb").each { |path| replay(path) }
          end
          BOOKKEEPING.each { |name| @tables.delete(name) }
          @tables
        end

        # Where the tables are read from: :schema, :structure, :migrations, or
        # :none when no file says what the database holds.
        def origin
          return :schema if @source.exist?("db/schema.rb")
          return :structure if @source.exist?("db/structure.sql")

          @source.files("db/migrate/**/*.rb").any? ? :migrations : :none
        end

        # The types the columns called +name+ have, over all tables.
        def types(name)
          return tables.values.map(&:key_type).uniq - [""] if name == "id"

          @types ||= tables.values.flat_map(&:columns).group_by(&:name)
          @types.fetch(name, []).map(&:type).uniq
        end

        # "sqlite3", "mysql2", "postgresql", another name as it is written,
        # or "" when no file says.
        def adapter
          @adapter ||= adapter_of_yaml || adapter_of_gemfile || ""
        end

        # Where the adapter is written: [path, line].
        def adapter_place
          adapter
          @place || [@source.exist?("config/database.yml") ? "config/database.yml" : "Gemfile", 1]
        end

        # The value of `default_transaction_mode:`, or the adapter's own:
        # Rails begins SQLite's transactions IMMEDIATE from 8.0 on.
        def immediate?
          return false unless adapter == "sqlite3"

          yaml = @source.exist?("config/database.yml") ? @source.text("config/database.yml") : ""
          mode = yaml[/^\s*default_transaction_mode:\s*["']?(\w+)/, 1]
          mode ? mode.casecmp?("immediate") : rails_major >= 8
        end

        private

        def rails_major
          lock = @source.exist?("Gemfile.lock") ? @source.text("Gemfile.lock") : ""
          lock[/^    (?:rails|activerecord) \((\d+)/, 1].to_i
        end

        # A sample file counts when it is all there is.
        def adapter_of_yaml
          files = @source.files("config/database.yml")
          files = @source.files("config/database.yml.*", "config/database.*.yml") if files.empty?
          found = files.flat_map { |path| adapters_in(path) }
          names = found.map(&:first).uniq
          return if names.size != 1

          @place = found.first[1, 2]
          names.first
        end

        # config/database.yml holds ERB, so it is read by line: the adapters
        # of the production section and of what it merges, or all of them.
        def adapters_in(path)
          sections = Hash.new { |hash, name| hash[name] = { adapters: [], merges: [], anchor: nil } }
          section = ""
          @source.text(path).each_line.with_index(1) do |line, number|
            next if line.match?(/\A\s*#/)

            section = line[/\A(\w+):/, 1] || section
            entry = sections[section]
            entry[:anchor] ||= line[/&(\w+)/, 1]
            entry[:merges].concat(line.scan(/\*(\w+)/).flatten)
            name = line[/\A\s+adapter:\s*["']?(\w+)["']?\s*(?:#.*)?$/, 1]
            entry[:adapters] << [ADAPTERS.fetch(name, name), path, number] if name
          end
          production = sections.fetch("production", nil)
          chosen = production ? adapters_of(production, sections.values) : []
          chosen.empty? ? sections.values.flat_map { |entry| entry[:adapters] } : chosen
        end

        def adapters_of(entry, all, seen = [])
          return [] if seen.include?(entry)
          return entry[:adapters] if entry[:adapters].any?

          all.select { |other| other[:anchor] && entry[:merges].include?(other[:anchor]) }
             .flat_map { |other| adapters_of(other, all, seen + [entry]) }
        end

        def adapter_of_gemfile
          return unless @source.exist?("Gemfile")

          found = @source.text("Gemfile").each_line.with_index(1).filter_map do |line, number|
            name = ADAPTER_GEMS[line[/\A\s*gem\s+["']([\w-]+)["']/, 1]]
            [name, "Gemfile", number] if name
          end
          return unless found.map(&:first).uniq.size == 1

          @place = found.first[1, 2]
          found.first.first
        end

        def read_structure
          @source.text("db/structure.sql").each_line.with_index(1) do |line, number|
            name = line[SQL_TABLE, 1]
            next unless name

            @tables[name] = Table.new(name: name, path: "db/structure.sql", line: number, options: {}, columns: [])
          end
        end

        def replay(path)
          tree = @source.ruby(path)
          # What `down` does is not what the database holds.
          down = Ast.each(tree).grep(Prism::DefNode).select { |node| node.name == :down }
          skipped = down.flat_map { |node| Ast.calls(node) }
          (Ast.calls(tree) - skipped).each { |call| @source.guard(path) { apply(call, path) } if call.receiver.nil? }
        end

        def apply(call, path)
          arguments = Ast.positional(call)
          name = arguments.first && Ast.literal(arguments.first)
          return unless name

          case call.name
          when :create_table then create(name, call, path)
          when :create_join_table then create_join(name, arguments, call, path)
          when :drop_table then @tables.delete(name)
          when :rename_table then rename(name, Ast.literal(arguments[1])) if arguments[1]
          when :add_column then add_column(@tables[name], call, arguments[1], arguments[2], path)
          when :remove_column then remove_column(name, arguments[1])
          end
        end

        def create(name, call, path)
          table = Table.new(name: name, path: path, line: call.location.start_line, options: Ast.keywords(call),
                            columns: [])
          @tables[name] = table
          Ast.calls(call.block).each { |line| read_column(table, line, path) } if Ast.block?(call)
        end

        def create_join(name, arguments, call, path)
          other = arguments[1] && Ast.literal(arguments[1])
          name = Ast.literal(Ast.keywords(call)["table_name"]) || (other && [name, other].sort.join("_"))
          return if name.nil?

          create(name, call, path)
          @tables[name].options["id"] = Prism.parse("false").value.statements.body.first
        end

        def rename(from, to)
          table = @tables.delete(from)
          return unless table

          table.name = to
          @tables[to] = table
        end

        def read_column(table, call, path)
          return unless call.receiver.is_a?(Prism::LocalVariableReadNode)

          arguments = Ast.positional(call)
          return add_column(table, call, arguments[0], arguments[1], path) if call.name == :column
          return if NOT_COLUMNS.include?(call.name.to_s)

          arguments.each { |argument| push_column(table, call, argument, call.name.to_s, path) }
        end

        def add_column(table, call, name, type, path)
          push_column(table, call, name, Ast.literal(type).to_s, path) if table && name && type
        end

        def push_column(table, call, name, type, path)
          return unless Ast.literal(name)

          table.columns << Column.new(name: Ast.literal(name), type: type, default: Ast.keywords(call)["default"],
                                      path: path, line: call.location.start_line)
        end

        def remove_column(table, name)
          @tables[table]&.columns&.reject! { |column| column.name == Ast.literal(name) } if name
        end
      end
    end
  end
end
