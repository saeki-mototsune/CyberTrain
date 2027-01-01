# Cybertrain::Schema::{Column,Index,ForeignKey,CheckConstraint,Table,TableDef} -- the plain
# data objects a schema is made of, plus the `t` builder that `create_table`
# yields. Everything here is pure in-memory data: no database, no SQL
# generation (that belongs to cybertrain/db/sqlite_ddl.rb).
require "cybertrain/generator/inflector"
require "cybertrain/decimal_units"

module Cybertrain
  module Schema
    class Column
      attr_reader :name, :type, :null, :default, :limit, :precision, :scale, :declared

      # type: Symbol (:string, :text, :integer, :float, :decimal,
      # :exact_decimal, :boolean,
      # :datetime, :date, :binary, :json). default: String|nil holding the SQL
      # literal text exactly as written in the DSL (e.g. "0", "'x'",
      # "false"), never a Ruby value. limit: a string's VARCHAR length, or 8
      # for a bigint (an :integer declared BIGINT); 0 none. precision and
      # scale: a decimal's DECIMAL(p,s); precision 0 and scale -1 mean none.
      def initialize(name, type, null, default, limit, precision = 0, scale = -1)
        @name = name.to_s
        @type = type
        @null = null
        @default = default
        @limit = limit
        @precision = precision
        @scale = scale
        @declared = ""
      end

      # The type as the live table's CREATE TABLE has it ("inet", "bool"), for
      # a column read from the database; "" for others. SQLite's rebuild writes
      # it again, since the type decides how values are stored.
      def declare(text)
        @declared = text
        nil
      end

      # The column with another null and default.
      def changed(null, default)
        column = Column.new(@name, @type, null, default, @limit, @precision, @scale)
        column.declare(@declared)
        column
      end

      # The column of a reference to a key of `type`.
      def self.reference(name, type, null, limit)
        case type
        when :integer then Column.new(name, :integer, null, nil, 0)
        when :bigint then Column.new(name, :integer, null, nil, 8)
        when :uuid then Column.new(name, :string, null, nil, Table::UUID_LIMIT)
        when :string then Column.new(name, :string, null, nil, limit)
        else
          message = "#{name}: type: is :integer, :bigint, :uuid or :string, not #{type.inspect}"
          raise ArgumentError, message
        end
      end

      # Raises when `default:` is blank (`""`): a default is SQL literal
      # text, so a blank one would write `DEFAULT` with nothing after it,
      # which the database refuses with a bare syntax error. An empty
      # string is `"''"`. Shared by TableDef and Migration::Base.
      # @param name [String, Symbol] the column, for the message
      # @param default [String, nil]
      # @return [nil]
      # @raise [ArgumentError]
      def self.check_default(name, default)
        return nil if default.nil?
        return nil unless default.strip.empty?

        message = "default: #{default.inspect} for #{name} is SQL literal text, not a value: " \
                  "an empty string is default: \"''\""
        raise ArgumentError, message
      end

      # Raises when a decimal's `scale:` comes without a `precision:`:
      # DECIMAL(,s) does not exist, so the scale would be dropped silently.
      # Shared by TableDef#decimal and Migration::Base#add_column.
      def self.check_decimal(precision, scale)
        if scale >= 0 && precision <= 0
          raise ArgumentError, "scale: #{scale} needs a precision: (DECIMAL(precision,scale))"
        end
        nil
      end

      # check_decimal's rules, and an :exact_decimal's own (docs/design.md
      # D187): 1 to 18 digits, no more places than digits, and a default
      # that is a number of the declared size. Shared by TableDef and
      # Migration::Base.
      def self.check_exact_decimal(name, precision, scale, default)
        if precision < 1 || precision > DecimalUnits::MAX_PRECISION
          raise ArgumentError, "exact_decimal #{name} needs a precision: from 1 to #{DecimalUnits::MAX_PRECISION} " \
                               "(got #{precision})"
        end
        if scale < 0 || scale > precision
          raise ArgumentError, "exact_decimal #{name} needs a scale: from 0 to its precision #{precision} (got #{scale})"
        end
        DecimalUnits.default_sql(name, default, precision, scale) unless default.nil?
        nil
      end
    end

    class Index
      attr_reader :table, :columns, :unique, :name, :where, :expression

      # `name` overrides the derived "index_<table>_on_<cols>" name when
      # non-empty; this is what lets the exact text Dumper.to_ruby prints
      # (which always includes `name:`, since the name is deterministic)
      # round-trip through Definition#add_index without ever landing on a
      # name that disagrees with the derived one.
      #
      # `where` is a partial index's predicate (`"deleted_at IS NULL"`) and
      # `expression` an expression index's key text (`"LOWER(email)"`, with
      # `columns` empty); "" means none for both, never nil (one type per
      # attribute).
      def initialize(table, columns, unique, name = "", where = "", expression = "")
        @table = table.to_s
        @columns = columns
        @unique = unique
        @name = name == "" ? Index.derived_name(@table, @columns) : name
        @where = where
        @expression = expression
      end

      # The columns, also of an index on "a, b DESC", whose key is kept as
      # text; none for an expression.
      # @return [Array<String>]
      def key_columns
        return @columns if @expression == ""

        names = key_parts.map { |part| part.delete("`\"").sub(/\s+(asc|desc)\z/i, "") }
        names.all? { |name| name.match?(/\A\w+\z/) } ? names : Array.new(0) { "" }
      end

      # The key's text without the columns `dropped`, "" when it is no text.
      def key_without(dropped)
        names = key_columns
        return @expression if @expression == "" || names.empty?

        kept = Array.new(0) { "" }
        key_parts.each_with_index { |part, i| kept << part unless dropped.include?(names[i]) }
        kept.join(", ")
      end

      def key_parts = @expression.split(",").map { |part| part.strip }

      # "index_<table>_on_<col>_and_<col>": the one definition of the
      # derived name, called by both adapters' DDL (SqliteDDL and
      # DB::MySQL::DDL, for the DROP INDEX of a remove_index without
      # `name:`) and by the Migrator's bookkeeping. MySQL shortens a derived
      # name past 64 characters (DB::MySQL::DDL.checked_index_name).
      def self.derived_name(table, columns)
        "index_#{table}_on_#{columns.join("_and_")}"
      end

      # "index_<table>_on_<name>": the name Rails gives the index of a
      # polymorphic reference (on `<name>_type` and `<name>_id`;
      # docs/design.md D94).
      def self.polymorphic_name(table, name)
        "index_#{table}_on_#{name}"
      end
    end

    class ForeignKey
      attr_reader :from_table, :column, :to_table, :on_delete, :key_name, :to_key

      # on_delete: :no_action (the default; the DDL writes no ON DELETE),
      # :cascade, :nullify (SET NULL) or :restrict.
      def initialize(from_table, column, to_table, on_delete = :no_action)
        @from_table = from_table.to_s
        @column = column.to_s
        @to_table = to_table.to_s
        @on_delete = on_delete
        @key_name = ""
        @to_key = "id"
      end

      # The column of `to_table` it refers to, for one that is not "id".
      def assign_to_key(name)
        @to_key = name
        nil
      end

      # The name the live table has it under or is to have, "" where that is
      # not known or there is none (SQLite).
      def assign_key_name(name)
        @key_name = name.to_s
        nil
      end

      # Whether somebody gave it its name: not MySQL (`posts_ibfk_1`) or Rails
      # (`fk_rails_` and ten hex digits), whose names db/schema.rb leaves out.
      def given_name?
        return false if @key_name == ""

        !@key_name.match?(/_ibfk_\d+\z/) && !@key_name.match?(/\Afk_rails_[0-9a-f]{10}\z/)
      end

      # Raises unless `action` is one of the four on_delete Symbols, so a
      # typo (`on_delete: :casade`) fails where it is written.
      def self.check_on_delete(action)
        case action
        when :no_action, :cascade, :nullify, :restrict
          nil
        else
          raise ArgumentError, "on_delete must be :no_action, :cascade, :nullify or :restrict, got #{action.inspect}"
        end
      end

      # Raises for on_delete: :nullify on a NOT NULL column: SET NULL would
      # fail at delete time. Shared by TableDef#references and
      # Migration::Base#add_reference.
      def self.check_nullify(action, null)
        if action == :nullify && !null
          raise ArgumentError, "on_delete: :nullify needs null: true (the column is NOT NULL)"
        end
        nil
      end

      # Raises unless `action` is :no_action: a polymorphic reference has no
      # foreign key for an ON DELETE to belong to.
      def self.check_polymorphic_on_delete(action)
        unless action == :no_action
          raise ArgumentError, "on_delete: needs a foreign key, and a polymorphic reference has none " \
                               "(got #{action.inspect}); use dependent: on the has_many"
        end
        nil
      end

      # The column a foreign key to `to_table` uses when none is given:
      # "<singular of to_table>_id" ("people" -> "person_id"). Shared by
      # Definition#add_foreign_key and Migration::Base#add_foreign_key.
      def self.default_column(to_table)
        "#{Cybertrain::Inflector.singularize(to_table.to_s)}_id"
      end
    end

    # A named CHECK of a table: `check_sql` is its condition as SQL text,
    # without the parentheses around it.
    class CheckConstraint
      attr_reader :check_table, :check_name, :check_sql

      def initialize(check_table, check_name, check_sql)
        @check_table = check_table.to_s
        @check_name = check_name.to_s
        @check_sql = check_sql.to_s
      end
    end

    class Table
      # model_class: the class of app/models that reads the table, "" for none
      # (Gen::ModelPlaces.name_tables, which sets it).
      # key_name, key_type, key_limit: the primary key, which is no entry of
      # `columns` -- :integer, which the database numbers, or :string; one of
      # 36 characters is a UUID the model makes (docs/design.md D277).
      attr_reader :name, :columns, :indexes, :foreign_keys, :check_constraints, :model_class, :key_name, :key_type,
                  :key_limit

      def initialize(name)
        @name = name.to_s
        @model_class = ""
        # Seeded with their element type per spikes/NOTES.md rule 9, so a
        # table that never gets a column/index/foreign key still compiles.
        @columns = Array.new(0) { Column.new("", :string, true, nil, 0) }
        @indexes = Array.new(0) { Index.new("", [], false) }
        @foreign_keys = Array.new(0) { ForeignKey.new("", "", "") }
        @check_constraints = Array.new(0) { CheckConstraint.new("", "", "") }
        @without_id = false
        @key_name = "id"
        @key_type = :integer
        @key_limit = 0
        @implicit_order = ""
      end

      # The column that the model's `implicit_order_column` names, "" for
      # none (Gen::ModelPlaces.name_tables).
      attr_reader :implicit_order

      def assign_implicit_order(name)
        @implicit_order = name
        nil
      end

      # Makes a String column of a table without a key its key: the model
      # says so with `self.primary_key =`.
      def take_key(column)
        assign_key(column.name, :string, column.limit)
        @without_id = false
        @columns.reject! { |c| c.name == column.name }
        nil
      end

      # The column `name`, the key as one called "id".
      def column_or_key(name)
        return column(name) if @without_id || (name != @key_name && name != "id")

        Column.new("id", @key_type, false, nil, @key_limit)
      end

      # True for a table declared `create_table "x", id: false` (a join
      # table, or one a dump found with no primary key of one column): its
      # DDL has no primary key, and the generator makes no model of it.
      def without_id?
        @without_id
      end

      def assign_model_class(name)
        @model_class = name
        nil
      end

      # Package-internal: Definition#create_table's `id: false`.
      def mark_without_id
        @without_id = true
        nil
      end

      # `t.primary_key :id` in a table made with `id: false`.
      def mark_with_id
        @without_id = false
        nil
      end

      # The length of a UUID as text.
      UUID_LIMIT = 36

      # The primary key, as `create_table` is given it: `type` is a type of
      # column, or :primary_key. Raises for a type no key has.
      def assign_key(name, type, limit = 0)
        @key_name = name.to_s
        case type
        when :primary_key, :integer, :bigint, :serial, :bigserial
          @key_type = :integer
          @key_limit = 0
        when :uuid
          @key_type = :string
          @key_limit = UUID_LIMIT
        when :string
          @key_type = :string
          @key_limit = limit
        else
          message = "create_table #{@name}: a primary key is an :integer, a :uuid or a :string, not #{type.inspect}"
          raise ArgumentError, message
        end
        nil
      end

      # Whether a column of the declared SQL type `text` can be a key here:
      # an integer, or a text ("uuid" is what Rails declares one as on SQLite).
      def self.key_type?(text)
        declared = text.to_s.upcase
        declared.include?("INT") || declared.include?("CHAR") || declared.include?("TEXT") || declared == "UUID"
      end

      # The primary key of `other`, or none as it has none.
      def copy_key(other)
        @without_id = other.without_id?
        @key_name = other.key_name
        @key_type = other.key_type
        @key_limit = other.key_limit
        nil
      end

      def text_key? = @key_type == :string
      def uuid_key? = text_key? && @key_limit == UUID_LIMIT

      def column(name)
        target = name.to_s
        @columns.each do |c|
          return c if c.name == target
        end
        nil
      end

      # Package-internal writers used by TableDef and Definition while a
      # table is being built. Not part of the task's public Interfaces.
      #
      # Each ends with an explicit `nil` rather than the implicit
      # `Array#<<` result: Migration::Base and Definition each declare their
      # own `add_column`/`add_index`/`add_foreign_key` DSL methods, and
      # Spinel infers a method's return type per name across every
      # unrelated class that defines it -- when the inferred types disagree
      # (here: Array from the push vs. whatever the DSL method returns) the
      # compiler corrupts one of them ("cannot box type N into a poly
      # value"). Giving every same-named mutator a `nil` return keeps them
      # unifiable. See spikes/NOTES.md rule 10.
      def add_column(column)
        @columns << column
        nil
      end

      def add_index(index)
        @indexes << index
        nil
      end

      def add_foreign_key(foreign_key)
        @foreign_keys << foreign_key
        nil
      end

      def add_check(check_constraint)
        @check_constraints << check_constraint
        nil
      end
    end

    # The `t` a `create_table` block yields.
    #
    # Every table also gets its primary key, `id INTEGER PRIMARY KEY
    # AUTOINCREMENT` unless `create_table` says otherwise; do not declare it.
    # The types are those below; there is no `time`.
    # `default:` is SQL literal text, and a new
    # record starts with it when it is a plain literal.
    # @example
    #   create_table "articles" do |t|
    #     t.string "title", null: false
    #     t.text "body"
    #     t.boolean "published", null: false, default: "false"
    #     t.references :author
    #     t.timestamps
    #   end
    # @api public
    class TableDef
      def initialize(table)
        @table = table
      end

      # A `VARCHAR` column, a String in the model.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"'draft'"`
      # @param limit [Integer] `VARCHAR(n)` when positive
      # @return [nil]
      # @api public
      def string(name, null: true, default: nil, limit: 0)
        push_column(name, :string, null, default, limit)
      end

      # A UUID as text, a String in the model: a `VARCHAR(36)` column, the
      # same as `t.string` with `limit: 36`.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text
      # @return [nil]
      # @api public
      def uuid(name, null: true, default: nil)
        push_column(name, :string, null, default, Table::UUID_LIMIT)
      end

      # A `TEXT` column, a String in the model.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`, `"'draft'"`,
      #   `"false"`
      # @param limit [Integer] ignored
      # @return [nil]
      # @api public
      def text(name, null: true, default: nil, limit: 0)
        push_column(name, :text, null, default, limit)
      end

      # An `INTEGER` column, an Integer in the model.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`, `"'draft'"`,
      #   `"false"`
      # @param limit [Integer] ignored
      # @return [nil]
      # @api public
      def integer(name, null: true, default: nil, limit: 0)
        push_column(name, :integer, null, default, limit)
      end

      # A `REAL` column, a Float in the model.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`, `"'draft'"`,
      #   `"false"`
      # @param limit [Integer] ignored
      # @return [nil]
      # @api public
      def float(name, null: true, default: nil, limit: 0)
        push_column(name, :float, null, default, limit)
      end

      # A `BOOLEAN` column (0/1), true/false in the model.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`, `"'draft'"`,
      #   `"false"`
      # @param limit [Integer] ignored
      # @return [nil]
      # @api public
      def boolean(name, null: true, default: nil, limit: 0)
        push_column(name, :boolean, null, default, limit)
      end

      # A `DATETIME` column, a UTC Time in the model (stored as
      # `"2026-10-05T09:00:00Z"`, to the second).
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`, `"'draft'"`,
      #   `"false"`
      # @param limit [Integer] ignored
      # @param precision [Integer] accepted for Rails' `precision: 6` and
      #   ignored (Rails' `datetime(6)` reads back as a plain datetime)
      # @return [nil]
      # @api public
      def datetime(name, null: true, default: nil, limit: 0, precision: 0)
        push_column(name, :datetime, null, default, limit)
      end

      # A `DECIMAL(precision,scale)` column (`DECIMAL(precision)` without a
      # scale, plain `DECIMAL` without either), as Rails declares one.
      # @example
      #   t.decimal "price", precision: 18, scale: 8
      # @param name [String, Symbol]
      # @param precision [Integer] total digits; 0 for none
      # @param scale [Integer] digits after the point; -1 for none (a
      #   scale needs a precision: ArgumentError otherwise)
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`
      # @return [nil]
      # @api public
      def decimal(name, precision: 0, scale: -1, null: true, default: nil)
        Cybertrain::Schema::Column.check_decimal(precision, scale)
        Cybertrain::Schema::Column.check_default(name, default)
        @table.add_column(Column.new(name, :decimal, null, default, 0, precision, scale))
      end

      # An exact decimal, a BigDecimal in the model: the value is stored as
      # an integer count of its last decimal place (`19.99` is 1999), so no
      # digit is lost on the way to the database and back. SQLite only.
      # @example
      #   t.exact_decimal "total", precision: 18, scale: 2, null: false, default: "0"
      # @param name [String, Symbol]
      # @param precision [Integer] total digits, 1 to 18
      # @param scale [Integer] digits after the point, 0 to `precision`
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] the number as text: `"0"`, `"19.99"`
      # @return [nil]
      # @raise [ArgumentError] for a precision, scale or default out of range
      # @api public
      def exact_decimal(name, precision:, scale:, null: true, default: nil)
        Cybertrain::Schema::Column.check_default(name, default)
        Cybertrain::Schema::Column.check_exact_decimal(name, precision, scale, default)
        @table.add_column(Column.new(name, :exact_decimal, null, default, 0, precision, scale))
      end

      # A `JSON` column, as Rails declares one on SQLite (the text of the
      # document).
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"'{}'"`
      # @return [nil]
      # @api public
      def json(name, null: true, default: nil)
        push_column(name, :json, null, default, 0)
      end

      # A `BIGINT` column, an Integer in the model: an `:integer` column
      # with `limit` 8.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`
      # @return [nil]
      # @api public
      def bigint(name, null: true, default: nil)
        push_column(name, :integer, null, default, 8)
      end

      # A `DATE` column, a String (`"2026-10-05"`) in the model.
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"0"`, `"'draft'"`,
      #   `"false"`
      # @param limit [Integer] ignored
      # @return [nil]
      # @api public
      def date(name, null: true, default: nil, limit: 0)
        push_column(name, :date, null, default, limit)
      end

      # A `BLOB` column, a String of raw bytes in the model (NUL and bytes
      # above 127 included; the model binds it as a {DB::Blob}).
      # @param name [String, Symbol]
      # @param null [Boolean] false adds NOT NULL
      # @param default [String, nil] SQL literal text: `"x''"`
      # @param limit [Integer] ignored
      # @return [nil]
      # @api public
      def binary(name, null: true, default: nil, limit: 0)
        push_column(name, :binary, null, default, limit)
      end

      # Adds "<name>_id" (an Integer, unless `type:` says otherwise), an index on it, and -- unless
      # `foreign_key: false` -- a foreign key to the pluralized table name
      # ("post" -> "posts", "person" -> "people" via Cybertrain::Inflector).
      #
      # The foreign key is what gives the two models their association
      # readers (`comment.article`, `article.comments`).
      # @example
      #   t.references :article   # article_id, NOT NULL, indexed, -> articles
      # @param name [Symbol, String] the singular (`:article`)
      # @param null [Boolean] the column is NOT NULL unless true
      # @param foreign_key [Boolean]
      # @param on_delete [Symbol] what deleting the referenced row does:
      #   `:no_action` (refused while referenced), `:cascade` (deletes this
      #   row too), `:nullify` (sets the column NULL; pass `null: true`) or
      #   `:restrict`
      # @param index [Boolean] false skips the index
      # @param type [Symbol] the type of the primary key it refers to:
      #   `:integer`, `:bigint`, `:uuid` or `:string`
      # @param limit [Integer] of a `:string` one
      # @param polymorphic [Boolean] a reference to one of several tables
      #   (`belongs_to :commentable, polymorphic: true`): the columns
      #   `<name>_type` (a string, the parent's class name) and `<name>_id`,
      #   in that order, both NOT NULL unless `null: true`, and the index on
      #   both named `index_<table>_on_<name>`, as Rails creates them; no
      #   foreign key (`foreign_key:` is not read, and `on_delete:` must
      #   stay `:no_action`)
      # @return [nil]
      # @api public
      def references(name, null: false, foreign_key: true, on_delete: :no_action, index: true, polymorphic: false,
                     type: :integer, limit: 0)
        Cybertrain::Schema::ForeignKey.check_on_delete(on_delete)
        Cybertrain::Schema::ForeignKey.check_nullify(on_delete, null)
        column_name = "#{name}_id"
        if polymorphic
          Cybertrain::Schema::ForeignKey.check_polymorphic_on_delete(on_delete)
          type_name = "#{name}_type"
          push_column(type_name, :string, null, nil, 0)
          @table.add_column(Column.reference(column_name, type, null, limit))
          index_name = Cybertrain::Schema::Index.polymorphic_name(@table.name, name.to_s)
          @table.add_index(Index.new(@table.name, [type_name, column_name], false, index_name)) if index
          return nil
        end
        @table.add_column(Column.reference(column_name, type, null, limit))
        @table.add_index(Index.new(@table.name, [column_name], false)) if index
        if foreign_key
          to_table = Cybertrain::Inflector.pluralize(name.to_s)
          @table.add_foreign_key(ForeignKey.new(@table.name, column_name, to_table, on_delete))
        end
        nil
      end

      # `created_at` and `updated_at`, NOT NULL datetimes that
      # {Model#save} fills in.
      # @return [nil]
      # @api public
      def timestamps
        push_column("created_at", :datetime, false, nil, 0)
        push_column("updated_at", :datetime, false, nil, 0)
      end

      # {Column#declare} for the column added last.
      # @api private
      def declare_last(text)
        @table.columns[-1].declare(text)
        nil
      end

      private

      def push_column(name, type, null, default, limit)
        Cybertrain::Schema::Column.check_default(name, default)
        @table.add_column(Column.new(name, type, null, default, limit))
      end
    end
  end
end
