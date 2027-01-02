require "cybertrain/schema/dumper"
require "cybertrain/schema/extras"
require "cybertrain/db/schema_dumper"

module Cybertrain
  module Migration
    # {Schema::Extras} for a program with ActiveRecord::Migration.
    # @api private
    class RailsExtras < Cybertrain::Schema::Extras
      def initialize
        super
        @rails = false
        @noted = Array.new(0) { "" }
        @noted_first = Array.new(0) { "" }
        @noted_times = Array.new(0) { 0 }
      end

      def for_rails(rails)
        @rails = rails
        nil
      end

      def take_note(text, migration)
        at = @noted.index(text)
        if at.nil?
          @noted << text
          @noted_first << migration
          @noted_times << 1
        else
          @noted_times[at] += 1
        end
        nil
      end

      def print_notes
        return nil if @noted.empty?

        puts "== options of the migrations that have no effect here"
        i = 0
        while i < @noted.size
          times = @noted_times[i]
          where = times == 1 ? "in #{@noted_first[i]}" : "#{times} times, first in #{@noted_first[i]}"
          puts "   #{@noted[i]} (#{where})"
          i += 1
        end
        @noted.clear
        @noted_first.clear
        @noted_times.clear
        nil
      end

      # Each operation in a transaction of its own (SQLite), so that none is
      # left half done; a data step (:execute) in none, since it may be one
      # that takes none (VACUUM).
      def run_steps_alone(migrator, ops, forward)
        ops.each_with_index { |op, i| migrator.run_step_alone(op, i + 1, forward) }
        nil
      end

      def extra_rebuild?(op) = @rails && Cybertrain::DB::Dialect.migrator_extra_rebuild?(op)

      def rebuild_with_extra(conn, op, definition)
        Cybertrain::DB::Dialect.migrator_rebuild_extra(conn, op, definition)
        nil
      end

      def kept_check_size(tokens, at)
        @rails ? Cybertrain::DB::DDLText.named_check_size(tokens, at) : 0
      end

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
            name = Cybertrain::Schema::Dumper.escape_string_literal(check.check_name)
            lines << "  s.add_check_constraint \"#{check.check_table}\", \"#{condition}\", name: \"#{name}\"\n"
          end
        end
        lines.join
      end
    end
  end
end

Cybertrain::Schema.use_schema_extras(Cybertrain::Migration::RailsExtras.new)
