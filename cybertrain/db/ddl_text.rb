require "cybertrain/schema"
require "cybertrain/migration"

module Cybertrain
  module DB
    # Cybertrain::DB::DDLText -- the DDL pieces that are the same on every
    # adapter: SqliteDDL (cybertrain/db/sqlite_ddl.rb) and MySQL::DDL
    # (cybertrain/db/mysql/ddl.rb) both call them, so neither adapter's
    # program carries the other's DDL. Pure text and in-memory schema:
    # nothing here touches a Connection.
    module DDLText
      # A copy of `table` with the rebuild operation `op` applied: a
      # changed column (change_column, change_column_default,
      # change_column_null), a dropped reference column with its indexes
      # and foreign keys (remove_reference), a dropped foreign key
      # (remove_foreign_key), dropped columns with theirs (drop_columns; an
      # index keeps its other columns), and what SQLite's ALTER TABLE cannot
      # add: a column, a foreign key, a CHECK. `table` itself is left as it was. Raises
      # ArgumentError when the column or the foreign key does not exist.
      def self.table_after(table, op)
        result = Cybertrain::Schema::Table.new(table.name)
        result.mark_without_id if table.without_id?
        found = op.kind == :add_column || op.kind == :drop_columns || op.kind == :add_foreign_key ||
                op.kind == :add_check_constraint || op.kind == :remove_check_constraint
        table.columns.each do |c|
          if op.kind == :drop_columns
            result.add_column(c) unless op.columns.include?(c.name)
          elsif c.name != op.name
            result.add_column(c)
          else
            found = true
            case op.kind
            when :change_column
              check_exact_change(table.name, c, op)
              result.add_column(Cybertrain::Schema::Column.new(c.name, op.type, op.null, op.default, op.limit,
                                                               op.precision, op.scale))
            when :change_column_default
              result.add_column(Cybertrain::Schema::Column.new(c.name, c.type, c.null, op.default, c.limit,
                                                               c.precision, c.scale))
            when :change_column_null
              result.add_column(Cybertrain::Schema::Column.new(c.name, c.type, op.null, c.default, c.limit,
                                                               c.precision, c.scale))
            when :remove_reference
              nil
            when :add_column
              message = "add_column: #{table.name}.#{op.name} is there"
              raise ArgumentError, message
            else
              result.add_column(c)
            end
          end
        end
        unless found || op.kind == :remove_foreign_key
          message = "#{op.kind}: no column #{table.name}.#{op.name}"
          raise ArgumentError, message
        end
        result.add_column(op.as_column) if op.kind == :add_column
        table.indexes.each do |idx|
          if op.kind == :drop_columns
            add_kept_index(result, idx, op.columns)
          else
            result.add_index(idx) unless op.kind == :remove_reference && idx.columns.include?(op.name)
          end
        end
        table.check_constraints.each do |check|
          result.add_check(check) unless op.kind == :remove_check_constraint && check.check_name == op.name
        end
        if op.kind == :add_check_constraint
          result.add_check(Cybertrain::Schema::CheckConstraint.new(table.name, op.name, op.where))
        end
        if op.kind == :remove_check_constraint && result.check_constraints.size == table.check_constraints.size
          message = "remove_check_constraint: #{table.name} has no check constraint named #{op.name}"
          raise ArgumentError, message
        end
        removed = false
        table.foreign_keys.each do |fk|
          drop = false
          drop = true if op.kind == :remove_reference && fk.column == op.name
          drop = true if op.kind == :remove_foreign_key && fk.column == op.name && fk.to_table == op.to_table
          drop = true if op.kind == :drop_columns && op.columns.include?(fk.column)
          if drop
            removed = true
          else
            result.add_foreign_key(fk)
          end
        end
        if op.kind == :add_foreign_key
          result.add_foreign_key(Cybertrain::Schema::ForeignKey.new(table.name, op.name, op.to_table, op.on_delete))
        end
        if op.kind == :remove_foreign_key && !removed
          message = "remove_foreign_key: no foreign key from #{table.name}.#{op.name} to #{op.to_table}"
          raise ArgumentError, message
        end
        result
      end

      # Adds `idx` to `table` without the columns `dropped`; none of it is
      # left when it had no other.
      def self.add_kept_index(table, idx, dropped)
        columns = idx.columns.reject { |c| dropped.include?(c) }
        expression = idx.key_without(dropped)
        return nil if columns.empty? && expression == ""

        table.add_index(Cybertrain::Schema::Index.new(idx.table, columns, idx.unique, idx.name, idx.where, expression))
        nil
      end

      # Raises for a change_column that would copy an exact_decimal's
      # counts into a column that reads them as something else, or the
      # other way round (19.99 is stored as 1999; docs/design.md D187).
      def self.check_exact_change(table_name, column, op)
        return nil unless column.type == :exact_decimal || op.type == :exact_decimal
        return nil if column.type == op.type && column.scale == op.scale

        message = "change_column: #{table_name}.#{column.name} cannot be changed in place from #{column.type} to " \
                  "#{op.type}: an exact_decimal is stored as a count of its last decimal place. Add a new " \
                  "column, fill it with an UPDATE and remove the old one (guide: models, \"Exact decimals\")"
        raise ArgumentError, message
      end

      # CONSTRAINT <name> CHECK (<condition>); `name` quoted by the caller
      # where its adapter quotes names.
      def self.check_clause(name, condition)
        "CONSTRAINT #{name} CHECK (#{condition})"
      end

      # The ON DELETE clause for a foreign key's action, with its leading
      # space; "" for :no_action (the default of SQLite and MySQL alike).
      def self.on_delete_clause(action)
        case action
        when :cascade then " ON DELETE CASCADE"
        when :nullify then " ON DELETE SET NULL"
        when :restrict then " ON DELETE RESTRICT"
        else ""
        end
      end
    end
  end
end
