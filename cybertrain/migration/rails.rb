# cybertrain/migration/rails: ActiveRecord::Migration, the superclass of a
# Rails application's migrations. gen/migrations.rb requires it for an
# application that has one.
require "cybertrain/migration"
require "cybertrain/migration/rails_extras"
require "cybertrain/migration/rails_table"
require "cybertrain/migration/schema_state"
require "cybertrain/squish"

module ActiveRecord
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
    Op = Cybertrain::Migration::Operation

    def initialize
      super
      @steps = Cybertrain::Migration::RailsSteps.new(self)
      attach(nil, true)
    end

    # The Rails of the brackets, 71 for `[7.1]`: overridden by the class that
    # gen/migrate has of the file.
    def rails_version = 82

    # `connection` nil: the steps are only looked at, not settled against a
    # schema.
    def attach(connection, quiet)
      @looking = connection.nil?
      @state = Cybertrain::Migration::SchemaState.new(connection)
      @hushed = quiet || @looking
      @rolling_back = false
      @noted = Array.new(0) { "" }
      @reverting = false
      @deferring = false
      @pending = Op.empty_list
      nil
    end

    # @return [void]
    # @api public
    def up
      @operations = Op.empty_list
      change
      nil
    end

    # What undoes `change`, step by step, last first.
    # @return [void]
    # @raise [IrreversibleMigration]
    # @api public
    def down
      @operations = Op.empty_list
      @rolling_back = true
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
      collected(!@reverting) { yield }
    end

    # @return [Boolean] whether the steps are being undone
    # @api public
    def reverting?
      @reverting
    end

    # Steps that differ by direction. Those of `dir.up` run when migrating,
    # those of `dir.down` when rolling back, both as they are written.
    # @example
    #   reversible do |dir|
    #     dir.up { change_column :posts, :views, :bigint }
    #     dir.down { change_column :posts, :views, :integer }
    #   end
    # @yieldparam dir [Direction]
    # @return [nil]
    # @api public
    def reversible
      yield Direction.new(self, @reverting)
      nil
    end

    # Steps for migrating alone.
    # @return [nil]
    # @api public
    def up_only
      yield unless @reverting
      nil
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
      note("transaction: the steps in it run one by one here") if !ddl_transaction? && !@reverting
      yield
      nil
    end

    # @return [nil]
    # @api public
    def say(message, subitem = false)
      puts "#{subitem ? "   ->" : "--"} #{message}" unless @hushed || @reverting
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

    # Something of a step that has no effect here, once a migration.
    def note(text)
      return nil if @hushed || @rolling_back || @noted.include?(text)

      @noted << text
      puts "   note: #{text}"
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
      if @reverting
        collected(false) { step(Op.for_drop_table(name.to_s)) }
        return nil
      end
      t = new_table(name.to_s, options)
      yield t if block_given?
      put_table(t, options)
    end

    # Undone when the columns are given as to create_table, or any option.
    # @param names the table, or several
    # @return [nil]
    # @api public
    def drop_table(*names, **options)
      if @reverting
        irreversible("drop_table is only reversible if given a single table") if names.size > 1
        unless block_given? || !options.empty?
          irreversible("drop_table is only reversible if given options or a block (which can be empty)")
        end
        rest = without(options, :if_exists)
        t = new_table(names[0].to_s, rest)
        yield t if block_given?
        collected(false) { put_table(t, rest) }
        return nil
      end
      o = Cybertrain::Migration::StepOptions.new("drop_table", options)
      gone = o.flag(:if_exists, false)
      [:force, :id, :primary_key, :options, :comment, :charset, :collation, :temporary].each { |key| o.pass(key) }
      o.finish
      names.each { |name| step(guarded(Op.for_drop_table(name.to_s), gone, :if_exists)) }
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
      if @reverting
        collected(false) { step(Op.for_drop_table(join_table_name(first, second, options))) }
        return nil
      end
      t = new_join_table(first, second, options)
      yield t if block_given?
      put_table(t, options)
    end

    # The inverse of {#create_join_table}, with its arguments.
    # @return [nil]
    # @api public
    def drop_join_table(first, second, **options)
      if @reverting
        rest = without(options, :if_exists)
        t = new_join_table(first, second, rest)
        yield t if block_given?
        collected(false) { put_table(t, rest) }
        return nil
      end
      o = Cybertrain::Migration::StepOptions.new("drop_join_table", options)
      gone = o.flag(:if_exists, false)
      [:table_name, :column_options, :force, :options].each { |key| o.pass(key) }
      o.finish
      step(guarded(Op.for_drop_table(join_table_name(first, second, options)), gone, :if_exists))
    end

    # Steps on one table, written on `t`: a column of any type, `t.index`,
    # `t.references`, `t.timestamps`, `t.remove`, `t.rename`, `t.change`,
    # `t.change_default`, `t.change_null`, ... Each is undone as the step of
    # the migration that it stands for.
    # @param table [String, Symbol]
    # @param options `bulk:` has no effect: the steps run one after another
    # @yieldparam t [Cybertrain::Migration::RailsTable]
    # @return [nil]
    # @api public
    def change_table(table, **options)
      o = Cybertrain::Migration::StepOptions.new("change_table #{table}", options)
      o.pass(:bulk)
      o.finish
      yield Cybertrain::Migration::RailsTable.new(self, @steps, Cybertrain::Schema::Table.new(table.to_s), true)
      nil
    end

    # @param old_name [String, Symbol]
    # @param new_name [String, Symbol]
    # @return [nil]
    # @api public
    def rename_table(old_name, new_name, **options)
      Cybertrain::Migration::StepOptions.new("rename_table #{old_name}", options).finish
      return collected(false) { rename_table(new_name, old_name) } if @reverting

      step(Op.for_rename_table(old_name.to_s, new_name.to_s))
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
      return collected(false) { remove_column(table, name) } if @reverting

      put_column(table.to_s, name.to_s, type, options)
    end

    # Undone when it is given the column's type.
    # @param type [Symbol] and the options of {#add_column}: how to put it back
    # @return [nil]
    # @api public
    def remove_column(table, name, type = nil, **options)
      if @reverting
        irreversible("remove_column is only reversible if given a type") if type.nil?
        return collected(false) { add_column(table, name, type, **without(options, :if_exists)) }
      end
      drop_columns("remove_column", table.to_s, [name.to_s], options)
    end

    # @example
    #   add_columns :posts, :width, :height, type: :integer
    # @return [nil]
    # @api public
    def add_columns(table, *names, **options)
      return collected(false) { drop_columns("add_columns", table.to_s, texts(names), no_options) } if @reverting

      type = type_given("add_columns", options)
      names.each { |name| add_column(table, name, type, **without(options, :type)) }
      nil
    end

    # Undone when it is given `type:`.
    # @return [nil]
    # @api public
    def remove_columns(table, *names, **options)
      if @reverting
        irreversible("remove_columns is only reversible if given a type") unless options.key?(:type)
        return collected(false) { add_columns(table, *names, **without(options, :if_exists)) }
      end
      drop_columns("remove_columns", table.to_s, texts(names), options)
    end

    # @return [nil]
    # @api public
    def rename_column(table, from, to)
      return collected(false) { rename_column(table, to, from) } if @reverting

      step(Op.for_rename_column(table.to_s, from.to_s, to.to_s))
    end

    # Declares the column anew. On SQLite what is not given is reset, on MySQL
    # `null:` and `default:` are then kept, as with Rails. Not undone.
    # @return [nil]
    # @api public
    def change_column(table, name, type, **options)
      irreversible("change_column has no inverse; write up and down, or reversible") if @reverting
      return change_id(table, type) if name.to_s == "id"

      column = @steps.column("change_column #{table}", name.to_s, type, options)
      op = Op.for_change_column(table.to_s, name.to_s, column.type, column.null, column.default, column.limit,
                                column.precision, column.scale)
      op.assign_guard(kept_by(options))
      step(op)
    end

    # @example
    #   change_column_default :posts, :state, from: nil, to: "draft"
    # @param change the new default; undone when it is `from:` and `to:`
    # @return [nil]
    # @api public
    def change_column_default(table, name, change = nil, **ends)
      given = ends.empty? ? @steps.options_of(change) : ends
      both = given.key?(:from) && given.key?(:to)
      if @reverting
        irreversible("change_column_default is only reversible if given from: and to:") unless both
        return collected(false) { change_column_default(table, name, from: given[:to], to: given[:from]) }
      end
      to = Cybertrain::Migration::ColumnDefault.sql(both ? given[:to] : change, :text)
      from = Cybertrain::Migration::ColumnDefault.sql(both ? given[:from] : nil, :text)
      step(Op.for_change_column_default(table.to_s, name.to_s, both, from, to))
    end

    # @param null [Boolean]
    # @param default the value for the rows that are NULL, when they may no
    #   longer be
    # @return [nil]
    # @api public
    def change_column_null(table, name, null, default = nil)
      return collected(false) { change_column_null(table, name, !null, default) } if @reverting

      binds = Cybertrain::Cast.empty_binds
      binds << Cybertrain::Cast.to_sql(default) unless default.nil? || null
      step(Op.for_change_column_null(table.to_s, name.to_s, null ? true : false, binds))
    end

    # `created_at` and `updated_at`.
    # @return [nil]
    # @api public
    def add_timestamps(table, **options)
      return collected(false) { remove_timestamps(table) } if @reverting

      put_timestamps(self, table.to_s, options)
    end

    # @return [nil]
    # @api public
    def remove_timestamps(table, **options)
      return collected(false) { add_timestamps(table, **without(options, :if_exists)) } if @reverting

      drop_columns("remove_timestamps", table.to_s, ["updated_at", "created_at"], options)
    end

    # @example
    #   add_reference :posts, :author, null: false, foreign_key: { to_table: :users }
    # @param options `index:`, `foreign_key:`, `polymorphic:` (true, or the
    #   options of that part), `null:`, `default:`, `if_not_exists:`
    # @return [nil]
    # @api public
    def add_reference(table, name, **options)
      return collected(false) { remove_reference(table, name, **without(options, :if_not_exists)) } if @reverting

      @steps.reference("add_reference #{table}", self, table.to_s, name.to_s, options)
    end

    # Undone with the options {#add_reference} takes.
    # @return [nil]
    # @api public
    def remove_reference(table, name, **options)
      return collected(false) { add_reference(table, name, **without(options, :if_exists)) } if @reverting

      columns = ["#{name}_id"]
      given = options[:polymorphic]
      columns << "#{name}_type" unless given.nil? || given == false
      drop_columns("remove_reference", table.to_s, columns, without(options, :type))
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
      if @reverting
        index = @steps.index("add_index", table.to_s, columns, without(options, :if_not_exists))
        op = Op.for_remove_index(table.to_s, index.columns, index.name)
        op.assign_guard(:or_on_columns) unless options.key?(:name)
        op.assign_expression(index.expression)
        return collected(false) { step(op) }
      end
      put_index(table.to_s, columns, options)
    end

    # The index on these columns, or `name:`. Undone when it is given the
    # columns.
    # @return [nil]
    # @api public
    def remove_index(table, columns = nil, **options)
      on = columns.nil? ? options[:column] : columns
      rest = without(options, :column)
      if @reverting
        irreversible("remove_index is only reversible if given the column") if on.nil?
        return collected(false) { add_index(table, on, **without(rest, :if_exists)) }
      end
      name = rest[:name].to_s
      names = @steps.names_of(on)
      if names.size == 1 && names[0].match?(/\W/)
        name = @steps.index_name(table.to_s, [names[0].scan(/\w+/).join("_")]) if name == ""
        names = texts([])
      end
      if name == "" && names.empty?
        message = "remove_index #{table}: which one? Give the column or name:"
        raise ArgumentError, message
      end
      o = Cybertrain::Migration::StepOptions.new("remove_index #{table}", rest)
      gone = o.flag(:if_exists, false)
      [:name, :unique, :algorithm, :where, :order, :using, :length, :opclass, :include].each { |key| o.pass(key) }
      o.finish
      step(guarded(Op.for_remove_index(table.to_s, names, name), gone, :if_exists))
    end

    # @param from [String, Symbol]
    # @param to [String, Symbol]
    # @return [nil]
    # @api public
    def rename_index(table, from, to)
      return collected(false) { rename_index(table, to, from) } if @reverting

      index = Cybertrain::Schema::Index.new(table.to_s, texts([]), false, from.to_s)
      step(Op.for_rename_index(table.to_s, index, to.to_s))
    end

    # @param options `column:`, `on_delete:`, `if_not_exists:`
    # @return [nil]
    # @api public
    def add_foreign_key(from_table, to_table, **options)
      if @reverting
        column = options[:column].to_s
        return collected(false) { step(Op.for_remove_foreign_key(from_table.to_s, to_table.to_s, column)) }
      end
      put_foreign_key(from_table.to_s, to_table.to_s, options)
    end

    # Undone when it is given the other table.
    # @return [nil]
    # @api public
    def remove_foreign_key(from_table, to_table = nil, **options)
      to = to_table.nil? ? options[:to_table] : to_table
      if @reverting
        irreversible("remove_foreign_key is only reversible if given a second table") if to.nil?
        rest = without(options, :if_exists)
        return collected(false) { add_foreign_key(from_table, to, **without(rest, :to_table)) }
      end
      o = Cybertrain::Migration::StepOptions.new("remove_foreign_key #{from_table}", options)
      gone = o.flag(:if_exists, false)
      column = o.text_of(:column)
      if column == "" && to.nil?
        o.refuse("give the other table or column: (a foreign key has no name here)")
      end
      [:name, :to_table, :primary_key, :on_delete, :on_update, :validate].each { |key| o.pass(key) }
      @steps.close(o)
      step(guarded(Op.for_remove_foreign_key(from_table.to_s, to.to_s, column), gone, :if_exists))
    end

    # @example
    #   add_check_constraint :products, "price > 0", name: "price_check"
    # @return [nil]
    # @api public
    def add_check_constraint(table, condition, **options)
      if @reverting
        rest = without(options, :if_not_exists)
        rest[:if_exists] = options[:if_not_exists] if options.key?(:if_not_exists)
        return collected(false) { remove_check_constraint(table, condition, **rest) }
      end
      check = @steps.check("add_check_constraint", table.to_s, condition, without(options, :if_not_exists))
      missing = !options[:if_not_exists].nil? && options[:if_not_exists] != false
      op = Op.for_check(:add_check_constraint, table.to_s, check.check_name, check.check_sql)
      step(guarded(op, missing, :if_missing))
    end

    # Undone when it is given the condition.
    # @return [nil]
    # @api public
    def remove_check_constraint(table, condition = nil, **options)
      if @reverting
        irreversible("remove_check_constraint is only reversible if given an expression") if condition.nil?
        rest = without(options, :if_exists)
        rest[:if_not_exists] = options[:if_exists] if options.key?(:if_exists)
        return collected(false) { add_check_constraint(table, condition, **rest) }
      end
      check = @steps.check("remove_check_constraint", table.to_s, condition, without(options, :if_exists))
      gone = !options[:if_exists].nil? && options[:if_exists] != false
      op = Op.for_check(:remove_check_constraint, table.to_s, check.check_name, check.check_sql)
      step(guarded(op, gone, :if_exists))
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

    # A statement, run where it is written among the steps; see
    # {Cybertrain::Migration::Base#execute}. Not undone.
    # @return [nil]
    # @api public
    def execute(sql, binds = [])
      irreversible("execute has no inverse; write up and down, or reversible") if @reverting

      values = Cybertrain::Cast.empty_binds
      binds.each { |v| values << Cybertrain::Cast.to_sql(v) }
      step(Op.for_execute(sql.to_s, values))
    end

    # See {Cybertrain::Migration::Base#encrypt_column}.
    # @api public
    def encrypt_column(table, column)
      return collected(false) { decrypt_column(table, column) } if @reverting

      step(Op.for_column_encryption(:encrypt_column, table.to_s, column.to_s))
    end

    # See {Cybertrain::Migration::Base#decrypt_column}.
    # @api public
    def decrypt_column(table, column)
      return collected(false) { encrypt_column(table, column) } if @reverting

      step(Op.for_column_encryption(:decrypt_column, table.to_s, column.to_s))
    end

    # The migration itself, which has the connection's steps and questions, as
    # far as there are any here.
    # @api public
    def connection = self

    # @return [String] "SQLite" or "Mysql2"
    # @api public
    def adapter_name = Cybertrain::DB::Dialect.transactional_ddl? ? "SQLite" : "Mysql2"

    # @return [Boolean]
    # @api public
    def table_exists?(table)
      !known_table(table.to_s, "table_exists?").nil?
    end

    # @return [Boolean]
    # @api public
    def data_source_exists?(table) = table_exists?(table)

    # @param type [Symbol, nil] when given, the column must be of it
    # @return [Boolean]
    # @api public
    def column_exists?(table, name, type = nil, **options)
      o = Cybertrain::Migration::StepOptions.new("column_exists?", options)
      kind = type.nil? ? :none : @steps.kind_of(type, o)
      strict = o.given?(:null)
      null = o.flag(:null, true)
      o.finish
      found = known_table(table.to_s, "column_exists?")
      return false if found.nil?

      column = found.column(name.to_s)
      return false if column.nil?

      (kind == :none || column.type == kind) && (!strict || column.null == null)
    end

    # @param options `name:`, `unique:`
    # @return [Boolean]
    # @api public
    def index_exists?(table, columns, **options)
      o = Cybertrain::Migration::StepOptions.new("index_exists?", options)
      name = o.text_of(:name)
      strict = o.given?(:unique)
      unique = o.flag(:unique, false)
      @steps.close(o)
      names = @steps.names_of(columns)
      found = known_table(table.to_s, "index_exists?")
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
      found = known_table(table.to_s, "indexes")
      found.nil? ? Cybertrain::Schema::Table.new("").indexes : found.indexes
    end

    # @return [Boolean]
    # @api public
    def index_name_exists?(table, name)
      found = known_table(table.to_s, "index_name_exists?")
      return false if found.nil?

      found.indexes.any? { |index| index.name == name.to_s }
    end

    # @return [Boolean]
    # @api public
    def foreign_key_exists?(from_table, to_table = nil, **options)
      o = Cybertrain::Migration::StepOptions.new("foreign_key_exists?", options)
      column = o.text_of(:column)
      to = to_table.nil? ? o.text_of(:to_table) : to_table.to_s
      o.pass(:to_table)
      o.refuse("give the other table or column: (a foreign key has no name here)") if to == "" && column == ""
      o.finish
      found = known_table(from_table.to_s, "foreign_key_exists?")
      return false if found.nil?

      foreign_key_at(found, to, column) >= 0
    end

    # @return [Boolean]
    # @api public
    def check_constraint_exists?(table, **options)
      check = @steps.check("check_constraint_exists?", table.to_s, options[:expression], without(options, :expression))
      found = known_table(table.to_s, "check_constraint_exists?")
      return false if found.nil?

      check_at?(found, check.check_name)
    end

    # What {Cybertrain::Migration::RailsSteps#reference} hands its parts to.
    def put_column(table, name, type, options)
      column = @steps.column("add_column #{table}", name, type, without(options, :if_not_exists))
      op = Op.for_add_column(table, name, column.type, column.null, column.default, column.limit, column.precision,
                             column.scale)
      missing = !options[:if_not_exists].nil? && options[:if_not_exists] != false
      step(guarded(op, missing, :if_missing))
    end

    def put_index(table, columns, options)
      index = @steps.index("add_index", table, columns, without(options, :if_not_exists))
      op = Op.for_add_index(table, index.columns, index.unique, index.name, index.where)
      op.assign_expression(index.expression)
      missing = !options[:if_not_exists].nil? && options[:if_not_exists] != false
      step(guarded(op, missing, :if_missing))
    end

    def put_foreign_key(table, to_table, options)
      key = @steps.foreign_key("add_foreign_key", table, to_table, without(options, :if_not_exists))
      missing = !options[:if_not_exists].nil? && options[:if_not_exists] != false
      step(guarded(Op.for_add_foreign_key(table, to_table, key.column, key.on_delete), missing, :if_missing))
    end

    # `created_at` and `updated_at` on the migration or on the table being
    # created. They may be NULL in a migration of Rails 4.2.
    def put_timestamps(target, table, options)
      rest = without(options, :null)
      null = options[:null]
      null = rails_version < 50 if null.nil?
      rest[:null] = null
      target.put_column(table, "created_at", :datetime, rest)
      target.put_column(table, "updated_at", :datetime, rest)
      nil
    end

    private

    # Rails 5.1 made the ids of older tables bigints. On SQLite an id has 64
    # bits anyway.
    def change_id(table, type)
      wide = [:bigint, :integer, :int, :primary_key, :bigserial].include?(type.to_s.to_sym)
      if wide && Cybertrain::DB::Dialect.transactional_ddl?
        note("change_column #{table} id: an id has 64 bits as it is")
        return nil
      end
      message = "change_column #{table} id: the id is not changed here; write the ALTER TABLE with execute"
      raise ArgumentError, message
    end

    def irreversible(message)
      raise Cybertrain::Migration::IrreversibleMigration, message
    end

    # The block's steps as one group: with `reverting` true each step undone,
    # last first. The group takes the place of the step that is being undone.
    def collected(reverting)
      outer = @pending
      was_deferring = @deferring
      was_reverting = @reverting
      @pending = Op.empty_list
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

    def step(op)
      if @deferring
        @pending << op
      else
        settle(op)
      end
      nil
    end

    def guarded(op, given, guard)
      op.assign_guard(guard) if given
      op
    end

    def without(options, key)
      rest = Cybertrain::Migration::StepOptions.none
      options.each { |k, v| rest[k] = v unless k == key }
      rest
    end

    def no_options
      Cybertrain::Migration::StepOptions.none
    end

    def texts(names)
      out = Array.new(0) { "" }
      names.each { |name| out << name.to_s }
      out
    end

    def type_given(step, options)
      type = options[:type]
      if type.nil?
        message = "#{step} needs type:"
        raise ArgumentError, message
      end
      type.to_s.to_sym
    end

    # What a `remove_column` says of the column beside its name is there to
    # put it back, so it is not read here.
    def drop_columns(step, table, names, options)
      gone = !options[:if_exists].nil? && options[:if_exists] != false
      if names.empty?
        message = "#{step} #{table} needs the name of a column"
        raise ArgumentError, message
      end
      step(guarded(Op.for_drop_columns(table, names), gone, :if_exists))
    end

    def new_table(name, options)
      o = Cybertrain::Migration::StepOptions.new("create_table #{name}", options)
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
      @steps.not_kept(o, name, [:options, :comment, :charset, :collation])
      o.finish
      Cybertrain::Migration::RailsTable.new(self, @steps, table, false)
    end

    def refuse_id(options, type)
      return nil if Cybertrain::Migration::RailsSteps::PLAIN_IDS.include?(type)

      options.refuse("the id is always an integer, not a #{type}")
    end

    # The operations that create `t`'s table.
    def put_table(t, options)
      table = t.built_table
      force = options[:force]
      step(guarded(Op.for_drop_table(table.name), true, :if_exists)) unless force.nil? || force == false
      missing = !options[:if_not_exists].nil? && options[:if_not_exists] != false
      step(guarded(Op.for_create_table(table), missing, :if_missing))
    end

    def join_table_name(first, second, options)
      name = options[:table_name]
      name.nil? ? @steps.join_name(first, second) : name.to_s
    end

    def new_join_table(first, second, options)
      rest = no_options
      options.each { |k, v| rest[k] = v unless [:table_name, :column_options, :id].include?(k) }
      rest[:id] = false
      name = join_table_name(first, second, options)
      t = new_table(name, rest)
      given = @steps.options_of(options[:column_options])
      given[:null] = false unless given.key?(:null)
      given[:index] = false unless given.key?(:index)
      [first, second].each do |side|
        t.references(Cybertrain::Inflector.singularize(side.to_s), **given)
      end
      t
    end

    # What Rails keeps of the column on MySQL when it is not given.
    def kept_by(options)
      return :none if options.key?(:null) && options.key?(:default)
      return :keep_default if options.key?(:null)

      options.key?(:default) ? :keep_null : :keep_both
    end

    # The table as it is at this step, for a question of the migration.
    def known_table(name, question)
      if @looking
        raise Cybertrain::Migration::SchemaUnknown, question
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
        @operations << op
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
      @operations << op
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
              when :add_foreign_key then foreign_key_at(table, op.to_table, op.name) >= 0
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

          add = Op.for_add_index(there.name, index.columns, index.unique, index.name, index.where)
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
      settled(Op.for_rename_index(table, index, name)) unless name == index.name
      nil
    end

    def each_index(name)
      if @state.blind?
        note("the indexes of #{name} keep their names (an execute above may have changed them)")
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
                    "remove_index: #{op.table_text} has #{found.size} indexes #{what}; give name: (#{found.join(", ")})"
                  end
        raise ArgumentError, message
      end
      settled(Op.for_remove_index(op.table_text, op.columns, found[0]))
    end

    def settle_rename_index(op)
      table = known_table(op.table_text, "rename_index")
      unless table.nil?
        table.indexes.each do |index|
          next unless index.name == op.name

          settled(Op.for_rename_index(op.table_text, index, op.new_name))
          return nil
        end
      end
      message = "rename_index: #{op.table_text} has no index named #{op.name}"
      raise ArgumentError, message
    end

    def settle_remove_foreign_key(op)
      table = known_table(op.table_text, "remove_foreign_key")
      at = table.nil? ? -1 : foreign_key_at(table, op.to_table, op.name)
      if at >= 0 && !table.nil?
        key = table.foreign_keys[at]
        settled(Op.for_remove_foreign_key(op.table_text, key.to_table, key.column))
        return nil
      end
      return nil if op.guard == :if_exists

      what = op.to_table == "" ? "on #{op.name}" : "to #{op.to_table}"
      message = "remove_foreign_key: #{op.table_text} has no foreign key #{what}"
      raise ArgumentError, message
    end

    # The first foreign key to the table and on the column, "" for any.
    def foreign_key_at(table, to_table, column)
      i = 0
      while i < table.foreign_keys.size
        key = table.foreign_keys[i]
        return i if (to_table == "" || key.to_table == to_table) && (column == "" || key.column == column)

        i += 1
      end
      -1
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
        settled(Op.for_change_column_default(op.table_text, op.name, op.from_given, op.from_default,
                                             Cybertrain::Migration::ColumnDefault.retyped(op.default, column.type)))
        return nil
      end
      null = op.null
      default = op.default
      unless Cybertrain::DB::Dialect.transactional_ddl?
        null = column.null if op.guard == :keep_null || op.guard == :keep_both
        if op.guard == :keep_default || op.guard == :keep_both
          default = Cybertrain::Migration::ColumnDefault.retyped(column.default, op.type)
        end
      end
      settled(Op.for_change_column(op.table_text, op.name, op.type, null, default, op.limit, op.precision, op.scale))
    end

    def settle_drop_columns(op)
      if op.guard == :none
        settled(op)
        return nil
      end
      table = known_table(op.table_text, "remove_column with if_exists: on")
      return nil if table.nil?

      names = op.columns.reject { |name| table.column(name).nil? }
      settled(Op.for_drop_columns(op.table_text, names)) unless names.empty?
      nil
    end
  end

  class Migration
    # The `dir` of {Migration#reversible}.
    # @api public
    class Direction
      def initialize(migration, reverting)
        @migration = migration
        @reverting = reverting
      end

      # The block's steps run when migrating.
      # @return [nil]
      # @api public
      def up
        @migration.as_written { yield } unless @reverting
        nil
      end

      # The block's steps run when rolling back.
      # @return [nil]
      # @api public
      def down
        @migration.as_written { yield } if @reverting
        nil
      end
    end
  end
end

Cybertrain::Schema.use_schema_extras(Cybertrain::Migration::RailsExtras.new)
