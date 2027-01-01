require "cybertrain/migration"
require "cybertrain/db/ddl_text"
require "cybertrain/db/schema_dumper"

module Cybertrain
  module Migration
    # The schema in the middle of a migration that is being recorded: the
    # tables as the database has them, each read when it is first needed, with
    # the steps recorded so far applied. It answers `index_exists?` and
    # `if_not_exists:`, and finds the index a step means.
    class SchemaState
      def initialize(connection)
        @connection = connection
        @tables = Array.new(0) { Cybertrain::Schema::Table.new("") }
        @read = Array.new(0) { "" }
        @blind = false
      end

      # Whether a statement of an `execute` may have changed the schema since.
      def blind?
        @blind
      end

      # nil for a table that is not there, and for every one once blind.
      def table(name)
        return no_table if @blind

        read_live(name)
        @tables.each { |t| return t if t.name == name }
        no_table
      end

      def apply(op)
        if op.kind == :execute
          @blind = true if op.exec_sql.match?(/\b(create|alter|drop|rename|attach)\b/i)
          return nil
        end
        return nil if @blind

        name = op.table_text
        case op.kind
        when :create_table then keep_result(name, op)
        when :drop_table then forget(name)
        when :rename_table
          now = table(name)
          forget(name)
          read_live(op.new_name)
          @tables << copy(now, op.new_name, "", "") unless now.nil?
        else
          now = table(name)
          swap_in(changed(now, op)) unless now.nil?
        end
        nil
      end

      private

      def no_table
        found = [Cybertrain::Schema::Table.new(""), nil]
        found[1]
      end

      def read_live(name)
        return nil if @read.include?(name)

        @read << name
        found = Cybertrain::DB::SchemaDumper.dump(@connection, name).table(name)
        return nil if found.nil?

        # In the order the dump has read them in.
        rows = Cybertrain::DB::Dialect.schema_foreign_key_rows(@connection, name)
        found.foreign_keys.each_with_index do |key, i|
          key.assign_key_name(Cybertrain::Cast.str_or_nil(rows[i]["name"]).to_s)
        end
        @tables << found
        nil
      end

      def keep_result(name, op)
        forget(name)
        table = op.table
        case table
        when Cybertrain::Schema::Table then @tables << table
        end
        nil
      end

      def forget(name)
        @read << name unless @read.include?(name)
        @tables = @tables.reject { |t| t.name == name }
        nil
      end

      def swap_in(table)
        @tables = @tables.map { |t| t.name == table.name ? table : t }
        nil
      end

      def changed(table, op)
        case op.kind
        when :add_index
          result = copy(table, table.name, "", "")
          result.add_index(Cybertrain::Schema::Index.new(table.name, op.columns, op.unique, op.name, op.where,
                                                         op.expression))
          result
        when :remove_index then without_index(table, op.name)
        when :rename_index
          result = without_index(table, op.name)
          result.add_index(Cybertrain::Schema::Index.new(table.name, op.columns, op.unique, op.new_name, op.where,
                                                         op.expression))
          result
        when :rename_column then copy(table, table.name, op.name, op.new_name)
        when :remove_foreign_key then without_key(table, op)
        when :encrypt_column, :decrypt_column then table
        when :drop_columns, :add_column, :add_foreign_key, :add_check_constraint, :remove_check_constraint
          Cybertrain::DB::DDLText.table_with(table, op)
        else Cybertrain::DB::DDLText.table_after(table, op)
        end
      end

      def without_index(table, name)
        result = Cybertrain::Schema::Table.new(table.name)
        result.copy_key(table)
        table.columns.each { |c| result.add_column(c) }
        table.indexes.each { |idx| result.add_index(idx) unless idx.name == name }
        table.foreign_keys.each { |fk| result.add_foreign_key(fk) }
        table.check_constraints.each { |check| result.add_check(check) }
        result
      end

      # Without the one key that is settled on.
      def without_key(table, op)
        result = copy(table, table.name, "", "")
        at = result.foreign_keys.index do |key|
          key.column == op.name && key.to_table == op.to_table && key.on_delete == op.on_delete &&
            key.key_name == op.new_name
        end
        result.foreign_keys.delete_at(at) unless at.nil?
        result
      end

      # The table under `name`, its column `from` called `to`.
      def copy(table, name, from, to)
        result = Cybertrain::Schema::Table.new(name)
        result.copy_key(table)
        result.assign_key(to, table.key_type, table.key_limit) if !table.without_id? && from == table.key_name
        table.columns.each do |c|
          called = c.name == from ? to : c.name
          result.add_column(Cybertrain::Schema::Column.new(called, c.type, c.null, c.default, c.limit, c.precision,
                                                           c.scale))
        end
        table.indexes.each do |idx|
          columns = idx.columns.map { |c| c == from ? to : c }
          where = renamed(idx.where, from, to)
          key = renamed(idx.expression, from, to)
          result.add_index(Cybertrain::Schema::Index.new(name, columns, idx.unique, idx.name, where, key))
        end
        table.foreign_keys.each do |fk|
          column = fk.column == from ? to : fk.column
          key = Cybertrain::Schema::ForeignKey.new(name, column, fk.to_table, fk.on_delete)
          key.assign_to_key(fk.to_key)
          # MySQL renames the keys it named itself along with the table.
          own = "#{table.name}_ibfk_"
          kept = fk.key_name
          kept = "#{name}_ibfk_#{kept.delete_prefix(own)}" if kept.start_with?(own)
          key.assign_key_name(kept)
          result.add_foreign_key(key)
        end
        table.check_constraints.each do |check|
          result.add_check(Cybertrain::Schema::CheckConstraint.new(name, check.check_name,
                                                                   renamed(check.check_sql, from, to)))
        end
        result
      end

      # SQL text with a column under its new name, but for its strings.
      def renamed(sql, from, to)
        return sql if from == "" || !sql.include?(from)

        sql.gsub(/'(?:[^']|'')*'|\w+/) { |word| word == from ? to : word }
      end
    end
  end
end
