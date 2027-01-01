# Cybertrain::Schema::Dumper -- renders a Definition back into the
# `db/schema.rb` Ruby source, in the same spirit as Rails' schema dumper.
# Tables and their columns are emitted in definition order (Definition
# already keeps `tables` sorted by name, and `create_table` keeps columns in
# the order they were declared); indexes and foreign keys are gathered
# across every table and sorted for a deterministic dump.
require "cybertrain/schema/table"
require "cybertrain/schema/definition"
require "cybertrain/schema/extras"

module Cybertrain
  module Schema
    module Dumper
      def self.to_ruby(definition)
        buf = +""
        buf << "Cybertrain::Schema.define(version: \"#{definition.version}\") do |s|\n"
        definition.tables.each do |table|
          buf << table_block(table)
        end

        indexes = collect_indexes(definition)
        indexes.each do |index|
          buf << "  s.add_index \"#{index.table}\", #{index_key(index)}#{index_options(index)}\n"
        end
        buf << "\n" unless indexes.empty?

        foreign_keys = collect_foreign_keys(definition)
        foreign_keys.each do |fk|
          buf << "  s.add_foreign_key \"#{fk.from_table}\", \"#{fk.to_table}\", column: \"#{fk.column}\"#{foreign_key_options(fk)}\n"
        end

        checks = Cybertrain::Schema.schema_extras.checks_as_ruby(definition)
        buf << "\n" unless checks == "" || foreign_keys.empty?
        buf << checks

        buf << "end\n"
        buf
      end

      def self.table_block(table)
        buf = +""
        buf << "  s.create_table \"#{table.name}\"#{key_options(table)} do |t|\n"
        table.columns.each do |c|
          buf << "    t.#{column_method(c)} \"#{c.name}\"#{column_options(c)}\n"
        end
        buf << "  end\n\n"
        buf
      end

      def self.key_options(table)
        return ", id: false" if table.without_id?

        opts = +""
        opts << (table.uuid_key? ? ", id: :uuid" : ", id: :string") if table.text_key?
        opts << ", limit: #{table.key_limit}" if table.key_limit != 0 && !table.uuid_key?
        opts << ", primary_key: \"#{table.key_name}\"" if table.key_name != "id"
        opts
      end

      # The TableDef method a column is declared with: its type, except
      # `bigint` for an integer with limit 8 and `uuid` for a string of 36.
      def self.column_method(c)
        return "bigint" if bigint?(c)
        return "uuid" if uuid?(c)
        c.type.to_s
      end

      def self.bigint?(c)
        c.type == :integer && c.limit == 8
      end

      def self.uuid?(c)
        c.type == :string && c.limit == Table::UUID_LIMIT
      end

      def self.column_options(c)
        opts = +""
        opts << ", precision: #{c.precision}" if c.precision > 0
        opts << ", scale: #{c.scale}" if c.precision > 0 && c.scale >= 0
        opts << ", null: false" unless c.null
        opts << ", default: \"#{escape_string_literal(c.default)}\"" unless c.default.nil?
        opts << ", limit: #{c.limit}" if c.limit != 0 && !bigint?(c) && !uuid?(c)
        opts
      end

      # Escapes a value for embedding inside a double-quoted Ruby string
      # literal in the dumped source: a default containing `\`, `"` or `#`
      # (which could otherwise start a `#{...}` interpolation) would
      # produce invalid or injected Ruby in db/schema.rb.
      def self.escape_string_literal(s)
        out = +""
        s.to_s.each_char do |ch|
          case ch
          when "\\"
            out << "\\\\"
          when "\""
            out << "\\\""
          when "#"
            out << "\\#"
          else
            out << ch
          end
        end
        out
      end

      def self.index_options(i)
        opts = +""
        opts << ", unique: true" if i.unique
        opts << ", name: \"#{escape_string_literal(i.name)}\""
        opts << ", where: \"#{escape_string_literal(i.where)}\"" if i.where != ""
        opts
      end

      # An index's columns as an Array literal, or an expression index's
      # key as a String literal.
      def self.index_key(i)
        return "\"#{escape_string_literal(i.expression)}\"" if i.expression != ""
        array_literal(i.columns)
      end

      def self.foreign_key_options(fk)
        opts = +""
        opts << ", on_delete: :#{fk.on_delete}" if fk.on_delete != :no_action
        opts << ", primary_key: \"#{fk.to_key}\"" if fk.to_key != "id"
        opts << ", name: \"#{escape_string_literal(fk.key_name)}\"" if fk.given_name?
        opts
      end

      def self.array_literal(strings)
        parts = []
        strings.each { |s| parts << "\"#{escape_string_literal(s)}\"" }
        "[#{parts.join(", ")}]"
      end

      def self.collect_indexes(definition)
        all = []
        definition.tables.each do |t|
          t.indexes.each { |i| all << i }
        end
        all.sort_by { |i| i.name }
      end

      def self.collect_foreign_keys(definition)
        all = []
        definition.tables.each do |t|
          t.foreign_keys.each { |fk| all << fk }
        end
        all.sort_by { |fk| "#{fk.from_table}_#{fk.column}" }
      end
    end
  end
end
