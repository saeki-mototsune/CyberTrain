require "digest"
require "cybertrain/migration"
require "cybertrain/migration/column_default"
require "cybertrain/migration/step_options"

module Cybertrain
  module Migration
    # The options of a Rails migration's steps as the schema's columns,
    # indexes, foreign keys and checks: what `create_table`, `change_table` and
    # the steps on a table have in common. An option is acted on, noted
    # (RailsRecorder#note), or refused.
    class RailsSteps
      # The schema type of each type of Rails; an :integer of limit 8 for a
      # bigint.
      TYPES = {
        string: :string, text: :text, integer: :integer, int: :integer, bigint: :integer, float: :float,
        decimal: :decimal, numeric: :decimal, boolean: :boolean, bool: :boolean,
        datetime: :datetime, timestamp: :datetime, timestamptz: :datetime,
        date: :date, binary: :binary, blob: :binary, json: :json, jsonb: :json,
        exact_decimal: :exact_decimal, uuid: :string
      }.freeze
      ENDS = "a column for each end"
      NUMBERS = "t.float for each number"
      # What to write for the types of other databases.
      OTHER_TYPES = {
        inet: "t.string", cidr: "t.string", citext: "t.string",
        hstore: "t.json", tsvector: "a virtual table for the search (execute)", vector: "t.binary or t.json",
        time: "t.string or t.integer", virtual: "the expression in the model",
        macaddr: "t.string", ltree: "t.string", enum: "t.string", bit: "t.integer", bit_varying: "t.binary",
        interval: "t.integer", money: "t.decimal", oid: "t.bigint", xml: "t.text",
        int4range: ENDS, int8range: ENDS, numrange: ENDS, daterange: ENDS, tsrange: ENDS, tstzrange: ENDS,
        point: NUMBERS, line: NUMBERS, lseg: NUMBERS, box: NUMBERS, path: "t.json", polygon: "t.json", circle: NUMBERS,
        serial: "t.integer", bigserial: "t.bigint", unsigned_integer: "t.integer", unsigned_bigint: "t.bigint",
        tinyint: "t.integer, or t.boolean", tinytext: "t.text", mediumtext: "t.text", longtext: "t.text",
        tinyblob: "t.binary", mediumblob: "t.binary", longblob: "t.binary"
      }.freeze
      KEYS = [:primary_key, :integer, :bigint, :serial, :bigserial, :uuid, :string].freeze
      REFERENCES = [:integer, :bigint, :uuid, :string].freeze
      # Rails' longest derived index name, in bytes.
      LONGEST_NAME = 62

      def initialize(recorder)
        @recorder = recorder
      end

      def column(step, name, type, given)
        o = StepOptions.new("#{step} #{name}", given)
        kind = kind_of(type, o)
        limit = limit_of(type.to_s.to_sym, kind, o)
        note("a jsonb column is a json column here") if type.to_s == "jsonb"
        precision = o.whole(:precision, 0)
        scale = o.whole(:scale, -1)
        if kind != :decimal && kind != :exact_decimal
          note("precision: of a #{kind} column is not kept") if precision != 0 && !(kind == :datetime && precision == 6)
          note("scale: of a #{kind} column is not kept") if scale >= 0
          precision = 0
          scale = -1
        end
        o.refuse("no column is an array here; use t.json, or a table of its own") if o.flag(:array, false)
        o.refuse("a table that exists keeps its primary key") if o.flag(:primary_key, false)
        not_kept(o, "a column", [:collation, :comment, :unsigned, :size, :charset, :after, :first])
        default = ColumnDefault.sql(o.value(:default), kind)
        null = o.flag(:null, true)
        close(o)
        Cybertrain::Schema::Column.check_decimal(precision, scale)
        Cybertrain::Schema::Column.check_exact_decimal(name, precision, scale, default) if kind == :exact_decimal
        Cybertrain::Schema::Column.new(name, kind, null, default, limit, precision, scale)
      end

      def kind_of(type, options)
        key = type.to_s.to_sym
        other = OTHER_TYPES.fetch(key, "")
        options.refuse("there is no column type #{key}; write #{other}") if other != ""
        kind = TYPES.fetch(key, :none)
        options.refuse("there is no column type #{key}") if kind == :none
        kind
      end

      def limit_of(type, kind, options)
        limit = options.whole(:limit, 0)
        case kind
        when :string then type == :uuid ? Cybertrain::Schema::Table::UUID_LIMIT : limit
        when :integer
          return 8 if type == :bigint || limit > 4

          note("limit: below 4 of an integer column is not kept") if limit > 0 && limit < 4
          0
        else
          note("limit: of a #{kind} column is not kept") if limit > 0
          0
        end
      end

      def not_kept(options, what, keys)
        keys.each do |key|
          v = options.value(key)
          note("#{key}: of #{what} is not kept") unless v.nil? || v == false
        end
        nil
      end

      # An option that is taken and has no effect.
      def no_effect(options, key)
        v = options.value(key)
        note("#{key}: has no effect") unless v.nil? || v == false
        nil
      end

      # `validate: false` adds a constraint without looking at the rows.
      def validated(options)
        note("validate: false has no effect: the rows are checked at once") unless options.flag(:validate, true)
        nil
      end

      # What is left of a step's options, which nothing here knows. Rails
      # refuses them since 7.1 and passed over them before, so an older
      # migration only says it.
      def close(options)
        if @recorder.rails_of_migration < 71
          options.unread.each do |key|
            note("#{key}: is no option of the step#{" (index: { unique: true } is)" if key == :unique}")
          end
        else
          options.finish
        end
        nil
      end

      def note(text)
        @recorder.note(text)
      end

      # The index of an `add_index` or a `t.index`. A String that is no column
      # name is an expression.
      def index(step, table, columns, given)
        o = StepOptions.new("#{step} on #{table}", given)
        names = names_of(columns)
        expression = ""
        if names.size == 1 && names[0].match?(/\W/)
          expression = names[0]
          names = Array.new(0) { "" }
        end
        name = o.text_of(:name)
        if name == ""
          parts = names
          parts = [expression.scan(/\w+/).join("_")] if expression != ""
          name = index_name(table, parts)
        end
        ordered = order_of(names, o)
        expression = ordered if ordered != ""
        check_method(o)
        o.refuse("nulls_not_distinct: is PostgreSQL's") if o.flag(:nulls_not_distinct, false)
        o.refuse("there is no index of type: #{o.text_of(:type)}") if o.text_of(:type) != ""
        not_kept(o, "an index", [:length, :opclass, :include, :comment])
        no_effect(o, :algorithm)
        o.pass(:internal)
        unique = o.flag(:unique, false)
        where = o.text_of(:where)
        close(o)
        Cybertrain::Schema::Index.new(table, names, unique, name, where, expression)
      end

      def names_of(columns)
        names = Array.new(0) { "" }
        case columns
        when Array then columns.each { |c| names << c.to_s }
        when nil then nil
        else names << columns.to_s
        end
        names
      end

      def check_method(options)
        using = options.text_of(:using)
        return nil if using == "" || using == "btree"

        options.refuse("using: #{using} is an index of PostgreSQL's; leave the index out, or make a plain one")
      end

      # The key of an index with `order:`, "" without one.
      def order_of(names, options)
        given = options.value(:order)
        return "" if given.nil?

        each = options.nested(:order)
        whole = options.nested?(:order) ? "" : given.to_s
        turned = false
        parts = names.map do |name|
          order = whole == "" ? each.text_of(name.to_sym) : whole
          turned = true if order != "" && order.downcase != "asc"
          key = Cybertrain::DB::Dialect.migrator_index_key(name)
          order == "" ? key : "#{key} #{order.upcase}"
        end
        turned ? parts.join(", ") : ""
      end

      # The name Rails derives. Since 7.1 one past 62 bytes is
      # "idx_on_<columns>_<hash>".
      def index_name(table, columns, version = @recorder.rails_of_migration)
        name = Cybertrain::Schema::Index.derived_name(table, columns)
        return name if version < 71 || name.bytesize <= LONGEST_NAME

        hash = "_#{Digest::SHA256.hexdigest(name)[0, 10]}"
        short = "idx_on_#{columns.join("_")}"
        short = short[0, short.size - 1].to_s while short.bytesize > LONGEST_NAME - hash.bytesize
        "#{short}#{hash}"
      end

      # The foreign key of an `add_foreign_key`, a `t.foreign_key` or a
      # reference.
      def foreign_key(step, table, to_table, given)
        o = StepOptions.new("#{step} from #{table} to #{to_table}", given)
        column = o.text_of(:column)
        column = Cybertrain::Schema::ForeignKey.default_column(to_table) if column == ""
        key = o.text_of(:primary_key)
        on_update = o.symbol(:on_update, :restrict)
        if on_update != :restrict && on_update != :no_action
          note("on_update: of a foreign key is not kept (an id never changes)")
        end
        o.refuse("deferrable: is not offered") if o.flag(:deferrable, false)
        on_delete = o.symbol(:on_delete, :no_action)
        Cybertrain::Schema::ForeignKey.check_on_delete(on_delete)
        name = o.text_of(:name)
        if name != "" && Cybertrain::DB::Dialect.transactional_ddl?
          note("name: of a foreign key is not kept: SQLite has none")
          name = ""
        end
        validated(o)
        o.pass(:to_table)
        close(o)
        made = Cybertrain::Schema::ForeignKey.new(table, column, to_table, on_delete)
        made.assign_to_key(key) if key != ""
        made.assign_key_name(name)
        made
      end

      def check(step, table, condition, given)
        o = StepOptions.new("#{step} on #{table}", given)
        name = o.text_of(:name)
        if name == ""
          o.refuse("name: or the condition is needed") if condition.to_s == ""
          name = "chk_rails_#{Digest::SHA256.hexdigest("#{table}_#{condition}_chk")[0, 10]}"
        end
        validated(o)
        close(o)
        Cybertrain::Schema::CheckConstraint.new(table, name, condition.to_s)
      end

      # The parts of a reference, each handed to the migration or to the table
      # that is being created, in Rails' order: the columns, the index, the
      # foreign key. `target` answers put_column, put_index and
      # put_foreign_key.
      def reference(step, target, table, name, given)
        o = StepOptions.new("#{step} #{name}", given)
        polymorphic = o.flag(:polymorphic, false)
        old = @recorder.rails_of_migration
        indexed = o.flag(:index, old >= 50)
        keyed = o.flag(:foreign_key, false)
        o.refuse("a polymorphic reference has no foreign key") if polymorphic && keyed
        type = o.symbol(:type, :integer)
        o.refuse("a reference is an integer, a :uuid or a :string, not a #{type}") unless REFERENCES.include?(type)
        limit = o.whole(:limit, 0)
        rest = StepOptions.none
        if type == :string
          rest[:limit] = limit if limit != 0
        else
          o.refuse("a reference has no limit: #{limit}") if limit != 0 && limit != 8 && limit != 4
          note("limit: of a reference is not kept") if limit != 0
        end
        given.each do |key, v|
          rest[key] = v unless [:polymorphic, :index, :foreign_key, :type, :limit].include?(key)
        end
        columns = Array.new(0) { "" }
        if polymorphic
          kind = options_of(given[:polymorphic])
          kind[:null] = given[:null] if given.key?(:null)
          kind[:if_not_exists] = given[:if_not_exists] if given.key?(:if_not_exists)
          columns << "#{name}_type"
          target.put_column(table, "#{name}_type", :string, kind)
        end
        columns << "#{name}_id"
        target.put_column(table, "#{name}_id", type, rest)
        if indexed
          index = options_of(given[:index])
          if polymorphic && old >= 61 && !index.key?(:name)
            index[:name] = Cybertrain::Schema::Index.polymorphic_name(table, name.to_s)
          end
          index[:if_not_exists] = given[:if_not_exists] if given.key?(:if_not_exists)
          target.put_index(table, columns, index)
        end
        return nil unless keyed

        key = options_of(given[:foreign_key])
        to_table = Cybertrain::Inflector.pluralize(name.to_s)
        to_table = key[:to_table].to_s if key.key?(:to_table)
        key[:column] = "#{name}_id"
        key[:if_not_exists] = given[:if_not_exists] if given.key?(:if_not_exists)
        target.put_foreign_key(table, to_table, key)
        nil
      end

      # The options an option holds, as a Hash of its own.
      def options_of(value)
        out = StepOptions.none
        case value
        when Hash then value.each { |k, v| out[k.to_s.to_sym] = v }
        end
        out
      end

      # `created_at` and `updated_at` on the migration or on the table being
      # created. They may be NULL in a migration of Rails 4.2.
      def timestamps(target, table, options)
        rest = StepOptions.without(options, :null)
        null = options[:null]
        null = @recorder.rails_of_migration < 50 if null.nil?
        rest[:null] = null
        target.put_column(table, "created_at", :datetime, rest)
        target.put_column(table, "updated_at", :datetime, rest)
        nil
      end

      def join_table_name(first, second, options)
        name = options[:table_name]
        name.nil? ? join_name(first, second) : name.to_s
      end

      # What Rails keeps of the column on MySQL when it is not given.
      def kept_by(options)
        return :none if options.key?(:null) && options.key?(:default)
        return :keep_default if options.key?(:null)

        options.key?(:default) ? :keep_null : :keep_both
      end

      # The name of the table that joins the two (Rails'
      # derive_join_table_name): both in order, a prefix they share once.
      def join_name(first, second)
        a, b = [first.to_s, second.to_s].sort
        shared = 0
        i = 0
        while i < a.size - 1 && i < b.size - 1 && a[i] == b[i]
          shared = i + 1 if a[i] == "_" || a[i] == "."
          i += 1
        end
        "#{a}_#{b[shared, b.size - shared]}"
      end
    end
  end
end
