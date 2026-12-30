require "cybertrain/schema/dumper"
require "cybertrain/schema/extras"
require "cybertrain/db/schema_dumper"

module Cybertrain
  module Migration
    # {Schema::Extras} for a program with ActiveRecord::Migration.
    # @api private
    class RailsExtras < Cybertrain::Schema::Extras
      def extra_rebuild?(op) = Cybertrain::DB::Dialect.migrator_extra_rebuild?(op)

      def rebuild_with_extra(conn, op, definition)
        Cybertrain::DB::Dialect.migrator_rebuild_extra(conn, op, definition)
        nil
      end

      def kept_check_size(tokens, at) = Cybertrain::DB::DDLText.named_check_size(tokens, at)

      def add_live_checks(definition, conn, name)
        Cybertrain::DB::Dialect.schema_check_rows(conn, name).each do |row|
          definition.add_check_constraint(name, row[1], name: row[0])
        end
        nil
      end

      def checks_as_ruby(definition)
        lines = Array.new(0) { "" }
        definition.tables.each do |table|
          table.check_constraints.sort_by { |check| check.check_name }.each do |check|
            condition = Cybertrain::Schema::Dumper.escape_string_literal(check.check_sql)
            lines << "  s.add_check_constraint \"#{check.check_table}\", \"#{condition}\", name: \"#{check.check_name}\"\n"
          end
        end
        lines.join
      end
    end
  end
end
