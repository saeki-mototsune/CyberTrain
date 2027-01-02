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

      def hushed? = @hushed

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
        op = Operation.for_add_foreign_key(table, to_table, key.column, key.on_delete, key.to_key, key.key_name)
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
        key = o.text_of(:primary_key)
        key = "id" if key == "" || key == "false"
        o.refuse("a primary key is one column here; give id: false, and the columns a unique index") if many?(o)
        if id == false
          table.mark_without_id
        else
          assign_key(table, o, id, key)
        end
        o.refuse("temporary: is not offered; create it with execute") if o.flag(:temporary, false)
        o.refuse("as: is not offered; write the columns, and the rows with execute") unless o.value(:as).nil?
        [:force, :if_not_exists].each { |k| o.pass(k) }
        @steps.not_kept(o, "a table", [:options, :comment, :charset, :collation])
        o.finish
        RailsTable.new(@migration, @steps, table, false)
      end

      def many?(options)
        case options.value(:primary_key)
        when Array then true
        else false
        end
      end

      # `id:` as a type, or as `{ type: :string, limit: 20 }`.
      def assign_key(table, options, id, name)
        type = id.nil? || id == true ? :primary_key : id.to_s.to_sym
        limit = options.whole(:limit, 0)
        if options.nested?(:id)
          given = options.nested(:id)
          type = given.symbol(:type, :primary_key)
          limit = given.whole(:limit, 0)
          @steps.not_kept(given, "a primary key", [:default, :collation, :comment, :null, :unsigned, :charset])
          given.finish
        end
        @steps.not_kept(options, "a primary key", [:default])
        refuse_key(options, type)
        table.assign_key(name, type, limit)
        nil
      end

      def refuse_key(options, type)
        return nil if RailsSteps::KEYS.include?(type)

        options.refuse("a primary key is an integer, a :uuid or a :string, not a #{type}")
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

          found << key
        end
        found
      end

      # The key goes that the step leaves no doubt of. Two on one column to one
      # table are two: `on_delete:` tells them apart, and the name where the
      # database keeps one (MySQL).
      def settle_remove_foreign_key(op)
        table = known_table(op.table_text, "remove_foreign_key")
        keys = Cybertrain::Schema::Table.new("").foreign_keys
        unless table.nil?
          keys = foreign_keys_at(table, op.to_table, op.name)
          keys = op.guard == :added ? added_key(op, keys) : keys_meant(op, keys, table)
        end
        return nil if keys.empty? && op.guard == :if_exists

        if keys.size == 1
          key = keys[0]
          settled(Operation.for_remove_foreign_key(op.table_text, key.to_table, key.column, key.key_name,
                                                     key.on_delete))
          return nil
        end
        what = op.to_table == "" ? "" : " to #{op.to_table}"
        what = "#{what} on #{op.name}" if op.name != ""
        what = "#{what} with on_delete: :#{op.on_delete}" if op.on_delete != :any
        what = "#{what}#{", none" unless keys.empty?} named #{op.new_name}" if op.new_name != ""
        message = if keys.empty?
                    "remove_foreign_key: #{op.table_text} has no foreign key#{what}"
                  else
                    "remove_foreign_key: #{op.table_text} has #{keys.size} foreign keys#{what}; #{telling_apart(keys)}"
                  end
        raise ArgumentError, message
      end

      # What to write to say which of the keys.
      def telling_apart(keys)
        columns = keys.map { |key| key.column }
        return "give column: (#{columns.join(", ")})" if columns.uniq.size == columns.size

        names = keys.map { |key| key.key_name }
        return "give name: (#{names.join(", ")})" unless names.include?("")

        both = keys.map { |key| "#{key.column} :#{key.on_delete}" }
        return "give column: and on_delete: (#{both.join(", ")})" if both.uniq.size == both.size

        "some are the same (#{both.join(", ")}), and no option tells those apart"
      end

      # The keys that the options of a remove_foreign_key leave.
      def keys_meant(op, keys, table)
        keys = keys.select { |key| key.on_delete == op.on_delete } if op.on_delete != :any
        wanted = op.new_name
        return keys if wanted == ""

        named = keys.select { |key| key.key_name == wanted }
        return named if !named.empty? || table.foreign_keys.any? { |key| key.key_name == wanted }

        refuse_other_name(op, keys[0]) if keys.size == 1
        keys
      end

      # The key that an add_foreign_key being undone made, of those on its
      # column. Two that are alike in all SQLite keeps are the same to it; on
      # MySQL it is the one with the name of the step, the newest of those MySQL
      # named, or the one Rails named.
      def added_key(op, keys)
        action = op.on_delete == :any ? :no_action : op.on_delete
        alike = keys.select { |key| key.on_delete == action }
        return op.on_delete == :any ? keys : alike if alike.empty?
        return alike.first(1) if Cybertrain::DB::Dialect.transactional_ddl?

        named = alike.select { |key| key.key_name == op.new_name || key.key_name == "" }
        return named.last(1) unless named.empty?

        if alike.size == 1
          refuse_other_name(op, alike[0]) if op.new_name != ""
          return alike
        end
        newest = alike.map { |key| generated_number(key.key_name) }.max.to_i
        return alike.select { |key| generated_number(key.key_name) == newest } if newest > 0

        rails = alike.select { |key| key.key_name.start_with?("fk_rails_") }
        rails.empty? ? alike : rails
      end

      # 2 of `posts_ibfk_2`, MySQL's own name for a key; 0 for another.
      def generated_number(name)
        found = name.match(/_ibfk_(\d+)\z/)
        found.nil? ? 0 : found[1].to_i
      end

      # The only key left is not taken for the one that was named when it has
      # another name. MySQL's own names (`posts_ibfk_1`) are those of keys whose
      # name was not kept.
      def refuse_other_name(op, key)
        return nil if key.key_name == "" || generated_number(key.key_name) > 0

        message = "remove_foreign_key: #{op.table_text} has no foreign key named #{op.new_name} " \
                  "(that on #{key.column} is #{key.key_name})"
        raise ArgumentError, message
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
