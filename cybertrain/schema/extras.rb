module Cybertrain
  # Table definitions, and what reads and writes them.
  module Schema
    # What only the migrations of a Rails application need of the migrator,
    # the DDL and the schema dump: CHECK constraints with a name, several
    # columns dropped at once and, on SQLite, a foreign key or a NOT NULL
    # column for a table that is there. This class has none of it, so that a
    # program without such migrations does not carry the code;
    # cybertrain/migration/rails puts {Migration::RailsExtras} in its place.
    # @api private
    class Extras
      # Whether the migration that runs next is one of Rails'. What follows is
      # for those alone, so that a migration of {Migration::Base} does the same
      # in a program with and without them.
      def for_rails(rails) = nil

      # Keeps an option of `migration` that has no effect, for print_notes.
      def take_note(text, migration) = nil

      # Prints what was noted since the last time, each option once.
      def print_notes = nil

      # Runs the steps of a version without a transaction, one by one.
      def run_steps_alone(migrator, ops, forward) = nil

      # Whether rebuild_with_extra runs `op`.
      def extra_rebuild?(op) = false

      # Runs `op`; `definition` holds its table as it is in the database.
      def rebuild_with_extra(conn, op, definition) = nil

      # How many tokens the CHECK at `at` of a CREATE TABLE has when a rebuild
      # keeps it, else 0.
      def kept_check_size(tokens, at) = 0

      # Adds the CHECK constraints of the live table `name` to `definition`.
      def add_live_checks(definition, conn, name) = nil

      # The lines of schema.rb for them.
      def checks_as_ruby(definition) = ""
    end

    @schema_extras = Extras.new

    # @api private
    def self.schema_extras = @schema_extras

    # @api private
    def self.use_schema_extras(chosen)
      @schema_extras = chosen
      nil
    end
  end
end
