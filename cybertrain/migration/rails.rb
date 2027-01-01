# cybertrain/migration/rails: ActiveRecord::Migration, the superclass of a
# Rails application's migrations. gen/migrations.rb requires it for an
# application that has one.
require "cybertrain/migration"
require "cybertrain/migration/rails_extras"
require "cybertrain/migration/rails_recorder"
require "cybertrain/core_ext/string"

module ActiveRecord
  # Here rather than in the class, where they would hide an application's
  # constants of these names from its migrations.
  RecordedStep = Cybertrain::Migration::Operation
  StepOptions = Cybertrain::Migration::StepOptions

  # What `class AddSlugToPosts < ActiveRecord::Migration[7.1]` inherits from:
  # Rails' steps with Rails' options and defaults, recorded as the operations
  # of {Cybertrain::Migration::Base}. The version in brackets is that of the
  # Rails that generated the file: it decides whether `timestamps` may be NULL
  # (4.2) and what an index is called (7.0 and before, 7.1 and after).
  #
  # `change` is rolled back as Rails rolls it back: each step by the step that
  # undoes it, last first, with {IrreversibleMigration} before anything has
  # run for one that has none (`execute`, `change_column`, a `remove_column`
  # without its type).
  #
  # Questions (`index_exists?`) and `if_exists:` are answered from the database
  # and the steps written above them, before the first step runs.
  # @example
  #   class AddSlugToPosts < ActiveRecord::Migration[7.1]
  #     def change
  #       change_table :posts do |t|
  #         t.string :slug, null: false, default: ""
  #         t.index :slug
  #         t.rename :body, :text
  #       end
  #     end
  #   end
  # @api public
  class Migration < Cybertrain::Migration::Base
    def initialize
      super
      @rec__rails = Cybertrain::Migration::RailsRecorder.new(self)
    end

    # The Rails of the brackets, 71 for `[7.1]`: overridden by the class that
    # gen/migrate has of the file.
    def rails_version__migration = 82

    # Whether `change` runs though the class has an `up` or a `down` too, as in
    # Rails: overridden by the class that gen/migrate has of such a file.
    def change_wins__migration? = false

    # `connection` nil: the steps are only looked at, not settled against a
    # schema.
    def attach__migration(version, connection, quiet)
      Cybertrain::Schema.schema_extras.for_rails(true)
      @rec__rails.attach_to("#{version} #{self.class.name}", connection, quiet)
      nil
    end

    def operations__migration = @rec__rails.recorded

    def forward__migration
      @rec__rails.start(false)
      if change_wins__migration?
        change
      else
        up
      end
      nil
    end

    def backward__migration
      @rec__rails.start(true)
      if change_wins__migration?
        revert { change }
      else
        down
      end
      nil
    end

    # @return [void]
    # @api public
    def up
      change
      nil
    end

    # What undoes `change`, step by step, last first.
    # @return [void]
    # @raise [IrreversibleMigration]
    # @api public
    def down
      revert { change }
      nil
    end

    # Undoes what the block writes: a `create_table` in it drops the table.
    # @return [nil]
    # @api public
    def revert(*migrations)
      unless migrations.empty?
        message = "revert takes a block here: write the steps of the other migration in it"
        raise ArgumentError, message
      end
      @rec__rails.collected(!@rec__rails.reverting?) { yield }
    end

    # @return [Boolean] whether the steps are being undone
    # @api public
    def reverting?
      @rec__rails.reverting?
    end

    # Steps that differ by direction. Those of `dir.up` run when migrating,
    # those of `dir.down` when rolling back, both as they are written.
    # @example
    #   reversible do |dir|
    #     dir.up { change_column :posts, :views, :bigint }
    #     dir.down { change_column :posts, :views, :integer }
    #   end
    # @yieldparam dir [MigrationDirection]
    # @return [nil]
    # @api public
    def reversible
      yield MigrationDirection.new(@rec__rails, @rec__rails.reverting?)
      nil
    end

    # Steps for migrating alone.
    # @return [nil]
    # @api public
    def up_only
      yield unless @rec__rails.reverting?
      nil
    end

    # strong_migrations' `safety_assured { ... }`: its steps.
    # @return [nil]
    # @api public
    def safety_assured
      yield
      nil
    end

    # The version runs in one transaction anyway, or in none
    # (`disable_ddl_transaction!`, MySQL), whatever this encloses.
    # @return [nil]
    # @api public
    def transaction(**options)
      @rec__rails.note("transaction: its options have no effect") unless options.empty?
      unless ddl_transaction__migration?
        @rec__rails.note("transaction: its steps run one by one in a migration without a transaction")
      end
      yield
      nil
    end

    # @return [nil]
    # @api public
    def say(message, subitem = false)
      @rec__rails.tell("#{subitem ? "   ->" : "--"} #{message}")
      nil
    end

    # Prints the message; the block's steps run after the migration has been
    # read, so there is no time to print.
    # @return [nil]
    # @api public
    def say_with_time(message)
      say(message)
      yield
      nil
    end

    # The block's steps without what {#say} prints.
    # @return [nil]
    # @api public
    def suppress_messages
      before = @rec__rails.hushed?
      @rec__rails.hush(true)
      yield
      @rec__rails.hush(before)
      nil
    end

    # @example
    #   create_table :posts do |t|
    #     t.string :title, null: false, index: true
    #     t.references :author, foreign_key: { to_table: :users }
    #     t.timestamps
    #   end
    # @param name [String, Symbol]
    # @param options `id: false`, `force:`, `if_not_exists:`
    # @yieldparam t [Cybertrain::Migration::RailsTable]
    # @return [nil]
    # @api public
    def create_table(name, **options)
      if @rec__rails.reverting?
        @rec__rails.undo { @rec__rails.step(RecordedStep.for_drop_table(name.to_s)) }
        return nil
      end
      t = @rec__rails.new_table(name.to_s, options)
      yield t if block_given?
      @rec__rails.put_table(t, options)
    end

    # Undone when the columns are given as to create_table, or any option.
    # @param names the table, or several
    # @return [nil]
    # @api public
    def drop_table(*names, **options)
      if @rec__rails.reverting?
        @rec__rails.irreversible("drop_table is only reversible if given a single table") if names.size > 1
        unless block_given? || !options.empty?
          @rec__rails.irreversible("drop_table is only reversible if given options or a block (which can be empty)")
        end
        rest = StepOptions.without(options, :if_exists)
        t = @rec__rails.new_table(names[0].to_s, rest)
        yield t if block_given?
        @rec__rails.undo { @rec__rails.put_table(t, rest) }
        return nil
      end
      o = StepOptions.new("drop_table", options)
      gone = o.flag(:if_exists, false)
      # The others say how to put the table back.
      [:id, :primary_key, :options, :comment, :charset, :collation, :temporary].each { |key| o.pass(key) }
      @rec__rails.steps.no_effect(o, :force)
      o.finish
      names.each { |name| @rec__rails.step(RecordedStep.for_drop_table(name.to_s), gone, :if_exists) }
      nil
    end

    # The table that joins two others: `create_join_table :posts, :tags` is
    # `posts_tags` with `post_id` and `tag_id`, both NOT NULL, and no id.
    # @param first [String, Symbol]
    # @param second [String, Symbol]
    # @param options `table_name:`, `column_options:`, and create_table's
    # @yieldparam t [Cybertrain::Migration::RailsTable] for indexes and more columns
    # @return [nil]
    # @api public
    def create_join_table(first, second, **options)
      if @rec__rails.reverting?
        name = @rec__rails.steps.join_table_name(first, second, options)
        @rec__rails.undo { @rec__rails.step(RecordedStep.for_drop_table(name)) }
        return nil
      end
      t = @rec__rails.new_join_table(first, second, options)
      yield t if block_given?
      @rec__rails.put_table(t, options)
    end

    # The inverse of {#create_join_table}, with its arguments.
    # @return [nil]
    # @api public
    def drop_join_table(first, second, **options)
      if @rec__rails.reverting?
        rest = StepOptions.without(options, :if_exists)
        t = @rec__rails.new_join_table(first, second, rest)
        yield t if block_given?
        @rec__rails.undo { @rec__rails.put_table(t, rest) }
        return nil
      end
      o = StepOptions.new("drop_join_table", options)
      gone = o.flag(:if_exists, false)
      [:table_name, :column_options, :options].each { |key| o.pass(key) }
      @rec__rails.steps.no_effect(o, :force)
      o.finish
      name = @rec__rails.steps.join_table_name(first, second, options)
      @rec__rails.step(RecordedStep.for_drop_table(name), gone, :if_exists)
    end

    # Steps on one table, written on `t`: a column of any type, `t.index`,
    # `t.references`, `t.timestamps`, `t.remove`, `t.rename`, `t.change`,
    # `t.change_default`, `t.change_null`, ... Each is undone as the step of
    # the migration that it stands for.
    # @param table [String, Symbol]
    # @param options `bulk:` is noted: the steps run one after another
    # @yieldparam t [Cybertrain::Migration::RailsTable]
    # @return [nil]
    # @api public
    def change_table(table, **options)
      o = StepOptions.new("change_table #{table}", options)
      @rec__rails.steps.no_effect(o, :bulk)
      o.finish
      changed = Cybertrain::Schema::Table.new(table.to_s)
      yield Cybertrain::Migration::RailsTable.new(self, @rec__rails.steps, changed, true)
      nil
    end

    # @param old_name [String, Symbol]
    # @param new_name [String, Symbol]
    # @return [nil]
    # @api public
    def rename_table(old_name, new_name, **options)
      StepOptions.new("rename_table #{old_name}", options).finish
      return @rec__rails.undo { rename_table(new_name, old_name) } if @rec__rails.reverting?

      @rec__rails.step(RecordedStep.for_rename_table(old_name.to_s, new_name.to_s))
    end

    # @example
    #   add_column :posts, :rating, :decimal, precision: 3, scale: 1, default: 0, null: false
    # @param type [Symbol] `:string`, `:text`, `:integer`, `:bigint`, `:float`,
    #   `:decimal`, `:boolean`, `:datetime`, `:date`, `:binary`, `:json`
    # @param options `null:`, `default:` (a Ruby value), `limit:`,
    #   `precision:`, `scale:`, `if_not_exists:`
    # @return [nil]
    # @api public
    def add_column(table, name, type, **options)
      return @rec__rails.undo { remove_column(table, name) } if @rec__rails.reverting?

      @rec__rails.put_column(table.to_s, name.to_s, type, options)
    end

    # Undone when it is given the column's type.
    # @param type [Symbol] and the options of {#add_column}: how to put it back
    # @return [nil]
    # @api public
    def remove_column(table, name, type = nil, **options)
      if @rec__rails.reverting?
        @rec__rails.irreversible("remove_column is only reversible if given a type") if type.nil?
        return @rec__rails.undo { add_column(table, name, type, **StepOptions.without(options, :if_exists)) }
      end
      @rec__rails.drop_columns("remove_column", table.to_s, [name.to_s], options)
    end

    # @example
    #   add_columns :posts, :width, :height, type: :integer
    # @return [nil]
    # @api public
    def add_columns(table, *names, **options)
      if @rec__rails.reverting?
        gone = StepOptions.texts(names)
        return @rec__rails.undo { @rec__rails.drop_columns("add_columns", table.to_s, gone, StepOptions.none) }
      end
      type = StepOptions.type_given("add_columns", options)
      names.each { |name| add_column(table, name, type, **StepOptions.without(options, :type)) }
      nil
    end

    # Undone when it is given `type:`.
    # @return [nil]
    # @api public
    def remove_columns(table, *names, **options)
      if @rec__rails.reverting?
        @rec__rails.irreversible("remove_columns is only reversible if given a type") unless options.key?(:type)
        return @rec__rails.undo { add_columns(table, *names, **StepOptions.without(options, :if_exists)) }
      end
      @rec__rails.drop_columns("remove_columns", table.to_s, StepOptions.texts(names), options)
    end

    # @return [nil]
    # @api public
    def rename_column(table, from, to)
      return @rec__rails.undo { rename_column(table, to, from) } if @rec__rails.reverting?

      @rec__rails.step(RecordedStep.for_rename_column(table.to_s, from.to_s, to.to_s))
    end

    # Declares the column anew. On SQLite what is not given is reset, on MySQL
    # `null:` and `default:` are then kept, as with Rails. Not undone.
    # @return [nil]
    # @api public
    def change_column(table, name, type, **options)
      if @rec__rails.reverting?
        @rec__rails.irreversible("change_column has no inverse; write up and down, or reversible")
      end
      return @rec__rails.change_id(table, type) if name.to_s == "id"

      column = @rec__rails.steps.column("change_column #{table}", name.to_s, type, options)
      op = RecordedStep.for_change_column(table.to_s, name.to_s, column.type, column.null, column.default, column.limit,
                                column.precision, column.scale)
      op.assign_guard(@rec__rails.steps.kept_by(options))
      @rec__rails.step(op)
    end

    # @example
    #   change_column_default :posts, :state, from: nil, to: "draft"
    # @param change the new default; undone when it is `from:` and `to:`
    # @return [nil]
    # @api public
    def change_column_default(table, name, change = nil, **ends)
      given = ends.empty? ? @rec__rails.steps.options_of(change) : ends
      both = given.key?(:from) && given.key?(:to)
      if @rec__rails.reverting?
        @rec__rails.irreversible("change_column_default is only reversible if given from: and to:") unless both
        return @rec__rails.undo { change_column_default(table, name, from: given[:to], to: given[:from]) }
      end
      to = Cybertrain::Migration::ColumnDefault.sql(both ? given[:to] : change, :text)
      from = Cybertrain::Migration::ColumnDefault.sql(both ? given[:from] : nil, :text)
      @rec__rails.step(RecordedStep.for_change_column_default(table.to_s, name.to_s, both, from, to))
    end

    # @param null [Boolean]
    # @param default the value for the rows that are NULL, when they may no
    #   longer be
    # @return [nil]
    # @api public
    def change_column_null(table, name, null, default = nil)
      return @rec__rails.undo { change_column_null(table, name, !null, default) } if @rec__rails.reverting?

      binds = Cybertrain::Cast.empty_binds
      binds << Cybertrain::Cast.to_sql(default) unless default.nil? || null
      @rec__rails.step(RecordedStep.for_change_column_null(table.to_s, name.to_s, null ? true : false, binds))
    end

    # `created_at` and `updated_at`.
    # @return [nil]
    # @api public
    def add_timestamps(table, **options)
      return @rec__rails.undo { remove_timestamps(table) } if @rec__rails.reverting?

      @rec__rails.steps.timestamps(@rec__rails, table.to_s, options)
    end

    # @return [nil]
    # @api public
    def remove_timestamps(table, **options)
      if @rec__rails.reverting?
        rest = StepOptions.without(options, :if_exists)
        return @rec__rails.undo { add_timestamps(table, **rest) }
      end
      @rec__rails.drop_columns("remove_timestamps", table.to_s, ["updated_at", "created_at"], options)
    end

    # @example
    #   add_reference :posts, :author, null: false, foreign_key: { to_table: :users }
    # @param options `index:`, `foreign_key:`, `polymorphic:` (true, or the
    #   options of that part), `null:`, `default:`, `if_not_exists:`
    # @return [nil]
    # @api public
    def add_reference(table, name, **options)
      if @rec__rails.reverting?
        rest = StepOptions.without(options, :if_not_exists)
        return @rec__rails.undo { remove_reference(table, name, **rest) }
      end
      @rec__rails.steps.reference("add_reference #{table}", @rec__rails, table.to_s, name.to_s, options)
    end

    # Undone with the options {#add_reference} takes.
    # @return [nil]
    # @api public
    def remove_reference(table, name, **options)
      if @rec__rails.reverting?
        rest = StepOptions.without(options, :if_exists)
        return @rec__rails.undo { add_reference(table, name, **rest) }
      end
      columns = ["#{name}_id"]
      given = options[:polymorphic]
      columns << "#{name}_type" unless given.nil? || given == false
      @rec__rails.drop_columns("remove_reference", table.to_s, columns, StepOptions.without(options, :type))
    end

    # @return [nil]
    # @api public
    def add_belongs_to(table, name, **options) = add_reference(table, name, **options)

    # @return [nil]
    # @api public
    def remove_belongs_to(table, name, **options) = remove_reference(table, name, **options)

    # @example
    #   add_index :posts, [:author_id, :created_at], order: { created_at: :desc }, name: "recent"
    # @param columns a column, several, or a String that is an expression
    # @param options `unique:`, `name:`, `where:`, `order:`, `if_not_exists:`
    # @return [nil]
    # @api public
    def add_index(table, columns, **options)
      if @rec__rails.reverting?
        index = @rec__rails.steps.index("add_index", table.to_s, columns, StepOptions.without(options, :if_not_exists))
        op = RecordedStep.for_remove_index(table.to_s, index.columns, index.name)
        op.assign_guard(:or_on_columns) unless options.key?(:name)
        op.assign_expression(index.expression)
        return @rec__rails.undo { @rec__rails.step(op) }
      end
      @rec__rails.put_index(table.to_s, columns, options)
    end

    # The index on these columns, or `name:`. Undone when it is given the
    # columns.
    # @return [nil]
    # @api public
    def remove_index(table, columns = nil, **options)
      on = columns.nil? ? options[:column] : columns
      rest = StepOptions.without(options, :column)
      if @rec__rails.reverting?
        @rec__rails.irreversible("remove_index is only reversible if given the column") if on.nil?
        return @rec__rails.undo { add_index(table, on, **StepOptions.without(rest, :if_exists)) }
      end
      name = rest[:name].to_s
      names = @rec__rails.steps.names_of(on)
      if names.size == 1 && names[0].match?(/\W/)
        name = @rec__rails.steps.index_name(table.to_s, [names[0].scan(/\w+/).join("_")]) if name == ""
        names = StepOptions.texts([])
      end
      if name == "" && names.empty?
        message = "remove_index #{table}: which one? Give the column or name:"
        raise ArgumentError, message
      end
      o = StepOptions.new("remove_index #{table}", rest)
      gone = o.flag(:if_exists, false)
      # The others say how to put the index back.
      [:name, :unique, :where, :order, :using, :length, :opclass, :include].each { |key| o.pass(key) }
      @rec__rails.steps.no_effect(o, :algorithm)
      o.finish
      @rec__rails.step(RecordedStep.for_remove_index(table.to_s, names, name), gone, :if_exists)
    end

    # @param from [String, Symbol]
    # @param to [String, Symbol]
    # @return [nil]
    # @api public
    def rename_index(table, from, to)
      return @rec__rails.undo { rename_index(table, to, from) } if @rec__rails.reverting?

      index = Cybertrain::Schema::Index.new(table.to_s, StepOptions.texts([]), false, from.to_s)
      @rec__rails.step(RecordedStep.for_rename_index(table.to_s, index, to.to_s))
    end

    # @param options `column:`, `on_delete:`, `if_not_exists:`
    # @return [nil]
    # @api public
    def add_foreign_key(from_table, to_table, **options)
      if @rec__rails.reverting?
        column = options[:column].to_s
        column = Cybertrain::Schema::ForeignKey.default_column(to_table) if column == ""
        o = StepOptions.new("add_foreign_key #{from_table}", options)
        op = RecordedStep.for_remove_foreign_key(from_table.to_s, to_table.to_s, column, o.text_of(:name),
                                                 o.symbol(:on_delete, :any))
        return @rec__rails.undo { @rec__rails.step(op, true, :added) }
      end
      @rec__rails.put_foreign_key(from_table.to_s, to_table.to_s, options)
    end

    # Undone when it is given the other table.
    # @return [nil]
    # @api public
    def remove_foreign_key(from_table, to_table = nil, **options)
      to = to_table.nil? ? options[:to_table] : to_table
      if @rec__rails.reverting?
        @rec__rails.irreversible("remove_foreign_key is only reversible if given a second table") if to.nil?
        rest = StepOptions.without(options, :if_exists)
        return @rec__rails.undo { add_foreign_key(from_table, to, **StepOptions.without(rest, :to_table)) }
      end
      o = StepOptions.new("remove_foreign_key #{from_table}", options)
      gone = o.flag(:if_exists, false)
      column = o.text_of(:column)
      name = o.text_of(:name)
      if column == "" && to.nil? && (name == "" || Cybertrain::DB::Dialect.transactional_ddl?)
        o.refuse("give the other table or column: (a foreign key has no name here)")
      end
      action = o.symbol(:on_delete, :any)
      Cybertrain::Schema::ForeignKey.check_on_delete(action) if action != :any
      # The others say how to put the key back.
      [:to_table, :primary_key, :on_update, :validate].each { |key| o.pass(key) }
      @rec__rails.steps.close(o)
      op = RecordedStep.for_remove_foreign_key(from_table.to_s, to.to_s, column, name, action)
      @rec__rails.step(op, gone, :if_exists)
    end

    # @example
    #   add_check_constraint :products, "price > 0", name: "price_check"
    # @return [nil]
    # @api public
    def add_check_constraint(table, condition, **options)
      if @rec__rails.reverting?
        rest = StepOptions.without(options, :if_not_exists)
        rest[:if_exists] = options[:if_not_exists] if options.key?(:if_not_exists)
        return @rec__rails.undo { remove_check_constraint(table, condition, **rest) }
      end
      rest = StepOptions.without(options, :if_not_exists)
      check = @rec__rails.steps.check("add_check_constraint", table.to_s, condition, rest)
      missing = StepOptions.on?(options, :if_not_exists)
      op = RecordedStep.for_check(:add_check_constraint, table.to_s, check.check_name, check.check_sql)
      @rec__rails.step(op, missing, :if_missing)
    end

    # Undone when it is given the condition.
    # @return [nil]
    # @api public
    def remove_check_constraint(table, condition = nil, **options)
      if @rec__rails.reverting?
        @rec__rails.irreversible("remove_check_constraint is only reversible if given an expression") if condition.nil?
        rest = StepOptions.without(options, :if_exists)
        rest[:if_not_exists] = options[:if_exists] if options.key?(:if_exists)
        return @rec__rails.undo { add_check_constraint(table, condition, **rest) }
      end
      rest = StepOptions.without(options, :if_exists)
      check = @rec__rails.steps.check("remove_check_constraint", table.to_s, condition, rest)
      gone = StepOptions.on?(options, :if_exists)
      op = RecordedStep.for_check(:remove_check_constraint, table.to_s, check.check_name, check.check_sql)
      @rec__rails.step(op, gone, :if_exists)
    end

    # PostgreSQL's second half of `validate: false`; the constraint has been
    # checked when it was added.
    # @return [nil]
    # @api public
    def validate_foreign_key(from_table, to_table = nil, **options) = nil

    # As {#validate_foreign_key}.
    # @return [nil]
    # @api public
    def validate_check_constraint(table, **options) = nil

    # As {#validate_foreign_key}.
    # @return [nil]
    # @api public
    def validate_constraint(table, name) = nil

    # @return [nil]
    # @raise [ArgumentError] always: extensions are PostgreSQL's
    # @api public
    def enable_extension(name)
      message = "enable_extension #{name}: extensions are PostgreSQL's; remove the line"
      raise ArgumentError, message
    end

    # As {#enable_extension}.
    # @api public
    def disable_extension(name)
      message = "disable_extension #{name}: extensions are PostgreSQL's; remove the line"
      raise ArgumentError, message
    end

    # What reads rows, always refused: the steps run after the migration's
    # method has.
    # @raise [ArgumentError] always
    # @api public
    def select_value(*sql)
      refuse_reading__rails("select_value")
      ""
    end

    # (see #select_value)
    # @api public
    def select_values(*sql)
      refuse_reading__rails("select_values")
      [""]
    end

    # (see #select_value)
    # @api public
    def select_one(*sql)
      refuse_reading__rails("select_one")
      { "" => "" }
    end

    # (see #select_value)
    # @api public
    def select_all(*sql)
      refuse_reading__rails("select_all")
      [{ "" => "" }]
    end

    # (see #select_value)
    # @api public
    def select_rows(*sql)
      refuse_reading__rails("select_rows")
      [[""]]
    end

    # (see #select_value)
    # @api public
    def exec_query(*sql)
      refuse_reading__rails("exec_query")
      [{ "" => "" }]
    end

    # @api private
    def refuse_reading__rails(step)
      refuse_step__rails(step, "the steps run after the migration has been read, so it sees no rows; write one " \
                               "execute that does the work in SQL")
    end

    # @api private
    def refuse_step__rails(step, way)
      message = "#{step}: #{way}"
      raise ArgumentError, message
    end

    # Steps of Rails, and of its adapters and gems, that there are not here:
    # each is refused with what to write.
    # @raise [ArgumentError] always
    # @api public
    def add_unique_constraint(*args) = refuse_step__rails("add_unique_constraint", "write add_index with unique: true")

    # (see #add_unique_constraint)
    # @api public
    def remove_unique_constraint(*args) = refuse_step__rails("remove_unique_constraint", "write remove_index")

    # (see #add_unique_constraint)
    # @api public
    def add_exclusion_constraint(*args)
      refuse_step__rails("add_exclusion_constraint", "an exclusion constraint is PostgreSQL's; " \
                                                     "check for it in the model")
    end

    # (see #add_unique_constraint)
    # @api public
    def remove_exclusion_constraint(*args)
      refuse_step__rails("remove_exclusion_constraint", "an exclusion constraint is PostgreSQL's; remove the line")
    end

    # (see #add_unique_constraint)
    # @api public
    def create_enum(*args)
      refuse_step__rails("create_enum", "an enum type is PostgreSQL's; " \
                                        "write the column as t.string, with an enum in the model")
    end

    # (see #add_unique_constraint)
    # @api public
    def drop_enum(*args) = refuse_step__rails("drop_enum", "an enum type is PostgreSQL's; remove the line")

    # (see #add_unique_constraint)
    # @api public
    def create_trigger(*args) = refuse_step__rails("create_trigger", "write the CREATE TRIGGER statement (execute)")

    # (see #add_unique_constraint)
    # @api public
    def drop_trigger(*args) = refuse_step__rails("drop_trigger", "write the DROP TRIGGER statement (execute)")

    # (see #add_unique_constraint)
    # @api public
    def change_column_comment(*args)
      refuse_step__rails("change_column_comment", "no comment is kept here; remove the line")
    end

    # (see #add_unique_constraint)
    # @api public
    def change_table_comment(*args)
      refuse_step__rails("change_table_comment", "no comment is kept here; remove the line")
    end

    # A statement, run where it is written among the steps; see
    # {Cybertrain::Migration::Base#execute}. Not undone.
    # @return [nil]
    # @api public
    def execute(sql, binds = [])
      @rec__rails.irreversible("execute has no inverse; write up and down, or reversible") if @rec__rails.reverting?

      values = Cybertrain::Cast.empty_binds
      binds.each { |v| values << Cybertrain::Cast.to_sql(v) }
      @rec__rails.step(RecordedStep.for_execute(sql.to_s, values))
    end

    # See {Cybertrain::Migration::Base#encrypt_column}.
    # @api public
    def encrypt_column(table, column)
      return @rec__rails.undo { decrypt_column(table, column) } if @rec__rails.reverting?

      @rec__rails.step(RecordedStep.for_column_encryption(:encrypt_column, table.to_s, column.to_s))
    end

    # See {Cybertrain::Migration::Base#decrypt_column}.
    # @api public
    def decrypt_column(table, column)
      return @rec__rails.undo { encrypt_column(table, column) } if @rec__rails.reverting?

      @rec__rails.step(RecordedStep.for_column_encryption(:decrypt_column, table.to_s, column.to_s))
    end

    # The migration itself, which has the connection's steps and questions, as
    # far as there are any here.
    # @api public
    def connection = self

    # @param value [Object]
    # @return [String] the value as SQL text, for {#execute}
    # @api public
    def quote(value)
      case value
      when nil then "NULL"
      when Integer, Float then value.to_s
      when true then "1"
      when false then "0"
      else Cybertrain::DB::Dialect.sanitize_quote(Cybertrain::Migration::ColumnDefault.value_text(value))
      end
    end

    # @return [String] "SQLite" or "Mysql2"
    # @api public
    def adapter_name = Cybertrain::DB::Dialect.transactional_ddl? ? "SQLite" : "Mysql2"

    # @return [Boolean]
    # @api public
    def table_exists?(table)
      !@rec__rails.known_table(table.to_s, "table_exists?").nil?
    end

    # @return [Boolean]
    # @api public
    def data_source_exists?(table) = table_exists?(table)

    # @param type [Symbol, nil] when given, the column must be of it
    # @return [Boolean]
    # @api public
    def column_exists?(table, name, type = nil, **options)
      o = StepOptions.new("column_exists?", options)
      kind = type.nil? ? :none : @rec__rails.steps.kind_of(type, o)
      strict = o.given?(:null)
      null = o.flag(:null, true)
      o.finish
      found = @rec__rails.known_table(table.to_s, "column_exists?")
      return false if found.nil?

      column = found.column(name.to_s)
      return false if column.nil?

      (kind == :none || column.type == kind) && (!strict || column.null == null)
    end

    # @param options `name:`, `unique:`
    # @return [Boolean]
    # @api public
    def index_exists?(table, columns, **options)
      o = StepOptions.new("index_exists?", options)
      name = o.text_of(:name)
      strict = o.given?(:unique)
      unique = o.flag(:unique, false)
      @rec__rails.steps.close(o)
      names = @rec__rails.steps.names_of(columns)
      found = @rec__rails.known_table(table.to_s, "index_exists?")
      return false if found.nil?

      found.indexes.any? do |index|
        same = index.key_columns == names ||
               (names.size == 1 && index.expression != "" && index.expression == names[0])
        same && (name == "" || index.name == name) && (!strict || index.unique == unique)
      end
    end

    # @return [Array<Cybertrain::Schema::Index>] with `name`, `columns` and
    #   `unique`; none for a table that is not there
    # @api public
    def indexes(table)
      found = @rec__rails.known_table(table.to_s, "indexes")
      found.nil? ? Cybertrain::Schema::Table.new("").indexes : found.indexes
    end

    # @return [Boolean]
    # @api public
    def index_name_exists?(table, name)
      found = @rec__rails.known_table(table.to_s, "index_name_exists?")
      return false if found.nil?

      found.indexes.any? { |index| index.name == name.to_s }
    end

    # @return [Boolean]
    # @api public
    def foreign_key_exists?(from_table, to_table = nil, **options)
      o = StepOptions.new("foreign_key_exists?", options)
      column = o.text_of(:column)
      to = to_table.nil? ? o.text_of(:to_table) : to_table.to_s
      o.pass(:to_table)
      o.refuse("give the other table or column: (a foreign key has no name here)") if to == "" && column == ""
      o.finish
      found = @rec__rails.known_table(from_table.to_s, "foreign_key_exists?")
      return false if found.nil?

      !@rec__rails.foreign_keys_at(found, to, column).empty?
    end

    # @return [Boolean]
    # @api public
    def check_constraint_exists?(table, **options)
      rest = StepOptions.without(options, :expression)
      check = @rec__rails.steps.check("check_constraint_exists?", table.to_s, options[:expression], rest)
      found = @rec__rails.known_table(table.to_s, "check_constraint_exists?")
      return false if found.nil?

      @rec__rails.check_at?(found, check.check_name)
    end
  end

  # The `dir` of {Migration#reversible}.
  # @api public
  class MigrationDirection
    def initialize(recorder, reverting)
      @recorder = recorder
      @reverting = reverting
    end

    # The block's steps run when migrating.
    # @return [nil]
    # @api public
    def up
      @recorder.as_written { yield } unless @reverting
      nil
    end

    # The block's steps run when rolling back.
    # @return [nil]
    # @api public
    def down
      @recorder.as_written { yield } if @reverting
      nil
    end
  end
end
