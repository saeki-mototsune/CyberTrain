require "cybertrain/migration"
require "cybertrain/migration/rails_steps"
require "cybertrain/migration/rails_table"
require "cybertrain/migration/schema_state"

module Cybertrain
  module Migration
    # What an ActiveRecord::Migration has beside its steps: the list they are
    # recorded in, whether they are being undone, and what the live schema
    # says of them. In an object of its own, so that a method an application's
    # migration defines for itself (`def step(text)`) replaces nothing of it.
    class RailsRecorder
      def initialize(migration)
        @migration = migration
        @steps = RailsSteps.new(self)
        attach_to("", nil, true)
      end

      # `connection` nil: the steps are only looked at, not settled against a
      # schema. `title` is what a note calls the migration.
      def attach_to(title, connection, quiet)
        @title = title
        @looking = connection.nil?
        @connection = connection
        @state = SchemaState.new(connection)
        @quiet = quiet || @looking
        @hushed = false
        start(false)
        nil
      end

      def start(rolling_back)
        @recorded = Operation.empty_list
        @rolling_back = rolling_back
        @reverting = false
        @deferring = false
        @pending = Operation.empty_list
        nil
      end

      def recorded = @recorded
      def steps = @steps
      def reverting? = @reverting
      def rails_of_migration = @migration.rails_version__migration

      def hush(quiet)
        @hushed = quiet
        nil
      end

      def tell(line)
        puts line unless @quiet || @hushed || @reverting
        nil
      end

      # An option of a step that has no effect here. `db migrate` says each
      # once, after the last migration.
      def note(text)
        Cybertrain::Schema.schema_extras.take_note(text, @title) unless @quiet || @rolling_back
        nil
      end

      # The block's steps as one group: with `reverting` true each step undone,
      # last first. The group takes the place of the step that is being undone.
      def collected(reverting)
        outer = @pending
        was_deferring = @deferring
        was_reverting = @reverting
        @pending = Operation.empty_list
        @deferring = true
        @reverting = reverting
        yield
        group = @pending
        @pending = outer
        @deferring = was_deferring
        @reverting = was_reverting
        if @reverting
          @pending = group + @pending
        elsif @deferring
          group.each { |op| @pending << op }
        else
          group.each { |op| settle(op) }
        end
        nil
      end

      # The steps that undo one.
      def undo
        collected(false) { yield }
      end

      # The block's steps as they are written, in a `change` that is undone.
      def as_written
        if @reverting
          collected(false) { yield }
        else
          yield
        end
        nil
      end

      # Records `op`, with `given` only where `guard` holds
      # (Operation#assign_guard).
      def step(op, given = false, guard = :none)
        op.assign_guard(guard) if given
        if @deferring
          @pending << op
        else
          settle(op)
        end
        nil
      end

      # What RailsSteps#reference hands its parts to.
      def put_column(table, name, type, options)
        column = @steps.column("add_column #{table}", name, type, StepOptions.without(options, :if_not_exists))
        op = Operation.for_add_column(table, name, column.type, column.null, column.default, column.limit,
                                      column.precision, column.scale)
        step(op, StepOptions.on?(options, :if_not_exists), :if_missing)
      end

      def put_index(table, columns, options)
        index = @steps.index("add_index", table, columns, StepOptions.without(options, :if_not_exists))
        op = Operation.for_add_index(table, index.columns, index.unique, index.name, index.where)
        op.assign_expression(index.expression)
        step(op, StepOptions.on?(options, :if_not_exists), :if_missing)
      end

      def put_foreign_key(table, to_table, options)
        key = @steps.foreign_key("add_foreign_key", table, to_table, StepOptions.without(options, :if_not_exists))
        op = Operation.for_add_foreign_key(table, to_table, key.column, key.on_delete)
        step(op, StepOptions.on?(options, :if_not_exists), :if_missing)
      end

      # The options that say how to put a column or a reference back, which is
      # when they are read.
      PUTS_BACK = [:type, :null, :default, :limit, :precision, :scale, :index, :foreign_key, :polymorphic, :comment,
                   :collation, :array].freeze

      # Rails takes any option here, so an unknown one is only noted.
      def drop_columns(step, table, names, options)
        o = StepOptions.new("#{step} #{table}", options)
        gone = o.flag(:if_exists, false)
        PUTS_BACK.each { |key| o.pass(key) }
        o.unread.each { |key| note("#{step}: #{key}: has no effect") }
        o.refuse("the name of a column is missing") if names.empty?
        step(Operation.for_drop_columns(table, names), gone, :if_exists)
      end


      # Rails 5.1 made the ids of older tables bigints. On SQLite an id has 64
      # bits anyway.
      def change_id(table, type)
        wide = [:bigint, :integer, :int, :primary_key, :bigserial].include?(type.to_s.to_sym)
        if wide && Cybertrain::DB::Dialect.transactional_ddl?
          note("change_column of an id has no effect: it has 64 bits as it is")
          return nil
        end
        message = "change_column #{table} id: the id is not changed here; write the ALTER TABLE with execute"
        raise ArgumentError, message
      end

      def irreversible(message)
        raise IrreversibleMigration, message
      end

      def new_table(name, options)
        o = StepOptions.new("create_table #{name}", options)
        table = Cybertrain::Schema::Table.new(name)
        id = options[:id]
        o.pass(:id)
        if id == false
          table.mark_without_id
        elsif o.nested?(:id)
          type = o.nested(:id).symbol(:type, :primary_key)
          refuse_id(o, type)
        elsif !id.nil? && id != true
          refuse_id(o, id.to_s.to_sym)
        end
        key = options[:primary_key]
        o.pass(:primary_key)
        unless key.nil? || key == false || key.to_s == "id"
          o.refuse("the primary key is always id, not #{key}")
        end
        o.refuse("temporary: is not offered; create it with execute") if o.flag(:temporary, false)
        o.refuse("as: is not offered; write the columns, and the rows with execute") unless o.value(:as).nil?
        [:force, :if_not_exists].each { |k| o.pass(k) }
        @steps.not_kept(o, "a table", [:options, :comment, :charset, :collation])
        o.finish
        RailsTable.new(@migration, @steps, table, false)
      end

      def refuse_id(options, type)
        return nil if RailsSteps::PLAIN_IDS.include?(type)

        options.refuse("the id is always an integer, not a #{type}")
      end

      # The operations that create `t`'s table.
      def put_table(t, options)
        table = t.built_table
        force = options[:force]
        step(Operation.for_drop_table(table.name), true, :if_exists) unless force.nil? || force == false
        missing = StepOptions.on?(options, :if_not_exists)
        step(Operation.for_create_table(table), missing, :if_missing)
      end

      def new_join_table(first, second, options)
        rest = StepOptions.none
        options.each { |k, v| rest[k] = v unless [:table_name, :column_options, :id].include?(k) }
        rest[:id] = false
        name = @steps.join_table_name(first, second, options)
        t = new_table(name, rest)
        given = @steps.options_of(options[:column_options])
        given[:null] = false unless given.key?(:null)
        given[:index] = false unless given.key?(:index)
        [first, second].each do |side|
          t.references(Cybertrain::Inflector.singularize(side.to_s), **given)
        end
        t
      end

      # The table as it is at this step, for a question of the migration.
      def known_table(name, question)
        if @looking
          raise SchemaUnknown, question
        end
        if @state.blind?
          message = "#{question} #{name}: an execute above it may have changed the schema, and none has run yet; " \
                    "ask before the execute, or put the steps after it in a migration of their own"
          raise ArgumentError, message
        end
        @state.table(name)
      end

      # Records the operation, with what depends on the schema settled: a step
      # with a condition is left out, an index has its name.
      def settle(op)
        if @looking
          @recorded << op
          return nil
        end
        case op.kind
        when :create_table then settle_create(op)
        when :rename_table
          settled(op)
          follow_table_name(op)
        when :rename_column
          settled(op)
          follow_column_name(op)
        when :execute, :encrypt_column, :decrypt_column then settled(op)
        when :remove_index then settle_remove_index(op)
        when :rename_index then settle_rename_index(op)
        when :remove_foreign_key then settle_remove_foreign_key(op)
        when :change_column, :change_column_default then settle_change(op)
        when :drop_columns then settle_drop_columns(op)
        else
          settled(op) if op.guard == :none || wanted?(op)
        end
        nil
      end

      def settled(op)
        @recorded << op
        @state.apply(op)
        nil
      end

      # Whether the condition of the step holds.
      def wanted?(op)
        table = known_table(op.table_text, "#{op.kind} with a condition on")
        return op.guard == :if_missing if table.nil? && op.kind != :drop_table && op.kind != :remove_check_constraint
        return false if table.nil?

        there = case op.kind
                when :add_column then !table.column(op.name).nil?
                when :add_index then table.indexes.any? { |index| index.name == op.name }
                when :add_foreign_key then !foreign_keys_at(table, op.to_table, op.name).empty?
                when :add_check_constraint, :remove_check_constraint then check_at?(table, op.name)
                else true
                end
        op.guard == :if_missing ? !there : there
      end

      def settle_create(op)
        there = op.guard == :none ? nil : known_table(op.table_text, "create_table with if_not_exists:")
        if there.nil?
          settled(op)
          return nil
        end
        table = op.table
        case table
        when Cybertrain::Schema::Table
          table.indexes.each do |index|
            next if there.indexes.any? { |i| i.name == index.name }

            add = Operation.for_add_index(there.name, index.columns, index.unique, index.name, index.where)
            add.assign_expression(index.expression)
            settled(add)
          end
        end
        nil
      end

      # Rails renames an index with the derived name along with its table.
      def follow_table_name(op)
        each_index(op.new_name) do |index|
          columns = index.key_columns
          next if columns.empty?

          [70, 82].each do |version|
            next unless index.name == @steps.index_name(op.table_text, columns, version)

            rename_derived(op.new_name, index, @steps.index_name(op.new_name, columns, version))
            break
          end
        end
        nil
      end

      # And with a column of it.
      def follow_column_name(op)
        each_index(op.table_text) do |index|
          columns = index.key_columns
          next unless columns.include?(op.new_name)

          before = columns.map { |c| c == op.new_name ? op.name : c }
          [70, 82].each do |version|
            next unless index.name == @steps.index_name(op.table_text, before, version)

            rename_derived(op.table_text, index, @steps.index_name(op.table_text, columns, version))
            break
          end
        end
        nil
      end

      def rename_derived(table, index, name)
        settled(Operation.for_rename_index(table, index, name)) unless name == index.name
        nil
      end

      def each_index(name)
        if @state.blind?
          note("a rename below an execute that changes the schema leaves the names of the indexes as they are")
          return nil
        end
        table = @state.table(name)
        return nil if table.nil?

        table.indexes.dup.each { |index| yield index }
        nil
      end

      def settle_remove_index(op)
        table = known_table(op.table_text, "remove_index")
        found = Array.new(0) { "" }
        unless table.nil?
          by_columns = op.name == ""
          table.indexes.each { |index| found << index.name if !by_columns && index.name == op.name }
          by_columns = true if found.empty? && op.guard == :or_on_columns && !op.columns.empty?
          table.indexes.each do |index|
            found << index.name if by_columns && index.key_columns == op.columns
          end
        end
        return nil if found.empty? && op.guard == :if_exists

        if found.size != 1
          what = op.name == "" ? "on #{op.columns.join(", ")}" : "named #{op.name}"
          message = if found.empty?
                      "remove_index: #{op.table_text} has no index #{what}"
                    else
                      "remove_index: #{op.table_text} has #{found.size} indexes #{what}; give name: " \
                      "(#{found.join(", ")})"
                    end
          raise ArgumentError, message
        end
        settled(Operation.for_remove_index(op.table_text, op.columns, found[0]))
      end

      def settle_rename_index(op)
        table = known_table(op.table_text, "rename_index")
        unless table.nil?
          table.indexes.each do |index|
            next unless index.name == op.name

            settled(Operation.for_rename_index(op.table_text, index, op.new_name))
            return nil
          end
        end
        message = "rename_index: #{op.table_text} has no index named #{op.name}"
        raise ArgumentError, message
      end

      # The foreign keys to the table and on the column, "" for any.
      def foreign_keys_at(table, to_table, column)
        found = Cybertrain::Schema::Table.new("").foreign_keys
        table.foreign_keys.each do |key|
          next unless (to_table == "" || key.to_table == to_table) && (column == "" || key.column == column)

          found << key unless found.any? { |other| other.to_table == key.to_table && other.column == key.column }
        end
        found
      end

      # A key is found by its name where the database keeps one (MySQL), else
      # by its table and column, when these leave only one.
      def settle_remove_foreign_key(op)
        table = known_table(op.table_text, "remove_foreign_key")
        wanted = op.new_name
        keys = Cybertrain::Schema::Table.new("").foreign_keys
        keys = foreign_keys_at(table, op.to_table, op.name) unless table.nil?
        live = Cybertrain::DB::Dialect.schema_foreign_key_rows(@connection, op.table_text)
        named = wanted == "" ? [] : live.select { |row| Cybertrain::Cast.str_or_nil(row["name"]).to_s == wanted }
        if !named.empty?
          keys = keys.select { |key| key.to_table == named[0]["table"].to_s && key.column == named[0]["from"].to_s }
        elsif wanted != "" && keys.size == 1
          refuse_other_name(op, keys[0], live)
        end
        return nil if keys.empty? && op.guard == :if_exists

        if keys.size == 1
          key = keys[0]
          name = named.empty? ? "" : wanted
          settled(Operation.for_remove_foreign_key(op.table_text, key.to_table, key.column, name))
          return nil
        end
        what = op.to_table == "" ? "" : " to #{op.to_table}"
        what = "#{what} on #{op.name}" if op.name != ""
        what = "#{what}#{", none" unless keys.empty?} named #{wanted}" if wanted != ""
        message = if keys.empty?
                    "remove_foreign_key: #{op.table_text} has no foreign key#{what}"
                  else
                    "remove_foreign_key: #{op.table_text} has #{keys.size} foreign keys#{what}; give column: " \
                      "(#{keys.map { |key| key.column }.join(", ")})"
                  end
        raise ArgumentError, message
      end

      # The only key left is not taken for the one that was named when it has
      # another name. MySQL's own names (`posts_ibfk_1`) are those of keys whose
      # name was not kept.
      def refuse_other_name(op, key, live)
        live.each do |row|
          name = Cybertrain::Cast.str_or_nil(row["name"]).to_s
          next if name == "" || name.match?(/_ibfk_\d+\z/)
          next unless row["table"].to_s == key.to_table && row["from"].to_s == key.column

          message = "remove_foreign_key: #{op.table_text} has no foreign key named #{op.new_name} " \
                    "(that on #{key.column} is #{name})"
          raise ArgumentError, message
        end
        nil
      end

      def check_at?(table, name)
        table.check_constraints.any? { |check| check.check_name == name }
      end

      def settle_change(op)
        table = @state.table(op.table_text)
        column = table.nil? ? nil : table.column(op.name)
        if column.nil?
          settled(op)
          return nil
        end
        if op.kind == :change_column_default
          settled(Operation.for_change_column_default(op.table_text, op.name, op.from_given, op.from_default,
                                               ColumnDefault.retyped(op.default, column.type)))
          return nil
        end
        null = op.null
        default = op.default
        unless Cybertrain::DB::Dialect.transactional_ddl?
          null = column.null if op.guard == :keep_null || op.guard == :keep_both
          if op.guard == :keep_default || op.guard == :keep_both
            default = ColumnDefault.retyped(column.default, op.type)
          end
        end
        settled(Operation.for_change_column(op.table_text, op.name, op.type, null, default, op.limit, op.precision,
                                            op.scale))
      end

      def settle_drop_columns(op)
        if op.guard == :none
          settled(op)
          return nil
        end
        table = known_table(op.table_text, "remove_column with if_exists: on")
        return nil if table.nil?

        names = op.columns.reject { |name| table.column(name).nil? }
        settled(Operation.for_drop_columns(op.table_text, names)) unless names.empty?
        nil
      end
    end
  end
end
