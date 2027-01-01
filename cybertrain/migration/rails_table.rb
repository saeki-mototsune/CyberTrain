require "cybertrain/migration/rails_steps"

module Cybertrain
  module Migration
    # The `t` of a Rails migration: of `create_table`, where its steps make up
    # the table, and of `change_table`, where each is a step of the migration
    # on that table (`t.string` an `add_column`, `t.remove` a
    # `remove_columns`), and is rolled back as that step is.
    # @api public
    class RailsTable
      # `table`: the one being created; `changing` false for that.
      def initialize(migration, steps, table, changing)
        @migration = migration
        @steps = steps
        @table = table
        @changing = changing
      end

      def built_table
        @table
      end

      def string(*names, **options) = columns(names, :string, options)
      def text(*names, **options) = columns(names, :text, options)
      def integer(*names, **options) = columns(names, :integer, options)
      def bigint(*names, **options) = columns(names, :bigint, options)
      def float(*names, **options) = columns(names, :float, options)
      def decimal(*names, **options) = columns(names, :decimal, options)
      def numeric(*names, **options) = columns(names, :numeric, options)
      def boolean(*names, **options) = columns(names, :boolean, options)
      def datetime(*names, **options) = columns(names, :datetime, options)
      def timestamp(*names, **options) = columns(names, :timestamp, options)
      def timestamptz(*names, **options) = columns(names, :timestamptz, options)
      def date(*names, **options) = columns(names, :date, options)
      def binary(*names, **options) = columns(names, :binary, options)
      def blob(*names, **options) = columns(names, :blob, options)
      def json(*names, **options) = columns(names, :json, options)
      def exact_decimal(*names, **options) = columns(names, :exact_decimal, options)

      def jsonb(*names, **options) = columns(names, :jsonb, options)
      def uuid(*names, **options) = columns(names, :uuid, options)

      # Refused, with what to write (RailsSteps::OTHER_TYPES).
      def inet(*names, **options) = columns(names, :inet, options)
      def cidr(*names, **options) = columns(names, :cidr, options)
      def citext(*names, **options) = columns(names, :citext, options)
      def hstore(*names, **options) = columns(names, :hstore, options)
      def tsvector(*names, **options) = columns(names, :tsvector, options)
      def vector(*names, **options) = columns(names, :vector, options)
      def time(*names, **options) = columns(names, :time, options)
      def virtual(*names, **options) = columns(names, :virtual, options)
      def macaddr(*names, **options) = columns(names, :macaddr, options)
      def ltree(*names, **options) = columns(names, :ltree, options)
      def enum(*names, **options) = columns(names, :enum, options)
      def bit(*names, **options) = columns(names, :bit, options)
      def bit_varying(*names, **options) = columns(names, :bit_varying, options)
      def interval(*names, **options) = columns(names, :interval, options)
      def money(*names, **options) = columns(names, :money, options)
      def int4range(*names, **options) = columns(names, :int4range, options)
      def int8range(*names, **options) = columns(names, :int8range, options)
      def numrange(*names, **options) = columns(names, :numrange, options)
      def daterange(*names, **options) = columns(names, :daterange, options)
      def tsrange(*names, **options) = columns(names, :tsrange, options)
      def tstzrange(*names, **options) = columns(names, :tstzrange, options)
      def serial(*names, **options) = columns(names, :serial, options)
      def bigserial(*names, **options) = columns(names, :bigserial, options)
      def oid(*names, **options) = columns(names, :oid, options)
      def xml(*names, **options) = columns(names, :xml, options)
      def point(*names, **options) = columns(names, :point, options)
      def line(*names, **options) = columns(names, :line, options)
      def lseg(*names, **options) = columns(names, :lseg, options)
      def box(*names, **options) = columns(names, :box, options)
      def path(*names, **options) = columns(names, :path, options)
      def polygon(*names, **options) = columns(names, :polygon, options)
      def circle(*names, **options) = columns(names, :circle, options)
      def unsigned_integer(*names, **options) = columns(names, :unsigned_integer, options)
      def unsigned_bigint(*names, **options) = columns(names, :unsigned_bigint, options)
      def tinyint(*names, **options) = columns(names, :tinyint, options)
      def tinytext(*names, **options) = columns(names, :tinytext, options)
      def mediumtext(*names, **options) = columns(names, :mediumtext, options)
      def longtext(*names, **options) = columns(names, :longtext, options)
      def tinyblob(*names, **options) = columns(names, :tinyblob, options)
      def mediumblob(*names, **options) = columns(names, :mediumblob, options)
      def longblob(*names, **options) = columns(names, :longblob, options)

      # `t.column :title, :string`, for any of the types; `index: true`, or the
      # index's options, adds an index on it.
      # @return [nil]
      def column(name, type, **options)
        rest = StepOptions.none
        options.each { |key, v| rest[key] = v unless key == :index }
        if @changing
          @migration.add_column(@table.name, name, type, **rest)
        else
          put_column(@table.name, name.to_s, type, rest)
        end
        given = options[:index]
        return nil if given.nil? || given == false

        put_index(@table.name, name, @steps.options_of(given))
      end

      # The table's key, in one with `id: false`.
      # @return [nil]
      def primary_key(name, type = :primary_key, **options)
        o = StepOptions.new("primary_key #{name}", options)
        o.refuse("a table that exists keeps its primary key") if @changing
        @steps.not_kept(o, "a primary key", [:default, :collation, :comment, :null, :unsigned, :charset])
        unless RailsSteps::KEYS.include?(type)
          o.refuse("a primary key is an integer, a :uuid or a :string, not a #{type}")
        end
        @table.assign_key(name, type, o.whole(:limit, 0))
        o.finish
        @table.mark_with_id
        nil
      end

      # @return [nil]
      def index(columns, **options)
        refuse_condition("t.index", options)
        put_index(@table.name, columns, options)
      end

      # @return [nil]
      def references(*names, **options)
        refuse_condition("t.references", options)
        names.each do |name|
          if @changing
            @migration.add_reference(@table.name, name, **options)
          else
            @steps.reference("t.references", self, @table.name, name, options)
          end
        end
        nil
      end

      def belongs_to(*names, **options) = references(*names, **options)

      # `created_at` and `updated_at`, NOT NULL unless `null: true` (or in a
      # migration of Rails 4.2).
      # @return [nil]
      def timestamps(**options)
        refuse_condition("t.timestamps", options)
        if @changing
          @migration.add_timestamps(@table.name, **options)
        else
          @steps.timestamps(self, @table.name, StepOptions.without(options, :index))
          given = options[:index]
          return nil if given.nil? || given == false

          ["created_at", "updated_at"].each { |name| put_index(@table.name, name, @steps.options_of(given)) }
        end
        nil
      end

      # @return [nil]
      def foreign_key(to_table, **options)
        refuse_condition("t.foreign_key", options)
        put_foreign_key(@table.name, to_table.to_s, options)
      end

      # @return [nil]
      def check_constraint(condition, **options)
        if @changing
          @migration.add_check_constraint(@table.name, condition, **options)
        else
          @table.add_check(@steps.check("t.check_constraint", @table.name, condition, options))
        end
        nil
      end

      # Those below are for `change_table`.

      # @return [nil]
      def remove(*names, **options)
        changing!("remove")
        refuse_condition("t.remove", options)
        @migration.remove_columns(@table.name, *names, **options)
        nil
      end

      # @return [nil]
      def rename(from, to)
        changing!("rename")
        @migration.rename_column(@table.name, from, to)
        nil
      end

      # @return [nil]
      def change(name, type, **options)
        changing!("change")
        refuse_condition("t.change", options)
        @migration.change_column(@table.name, name, type, **options)
        nil
      end

      # @return [nil]
      def change_default(name, change = nil, **ends)
        changing!("change_default")
        @migration.change_column_default(@table.name, name, change, **ends)
        nil
      end

      # @return [nil]
      def change_null(name, null, default = nil)
        changing!("change_null")
        @migration.change_column_null(@table.name, name, null, default)
        nil
      end

      # @return [nil]
      def rename_index(from, to)
        changing!("rename_index")
        @migration.rename_index(@table.name, from, to)
        nil
      end

      # @return [nil]
      def remove_index(columns = nil, **options)
        changing!("remove_index")
        refuse_condition("t.remove_index", options)
        @migration.remove_index(@table.name, columns, **options)
        nil
      end

      # @return [nil]
      def remove_references(*names, **options)
        changing!("remove_references")
        refuse_condition("t.remove_references", options)
        names.each { |name| @migration.remove_reference(@table.name, name, **options) }
        nil
      end

      def remove_belongs_to(*names, **options) = remove_references(*names, **options)

      # @return [nil]
      def remove_timestamps(**options)
        changing!("remove_timestamps")
        @migration.remove_timestamps(@table.name, **options)
        nil
      end

      # @return [nil]
      def remove_foreign_key(to_table = nil, **options)
        changing!("remove_foreign_key")
        refuse_condition("t.remove_foreign_key", options)
        @migration.remove_foreign_key(@table.name, to_table, **options)
        nil
      end

      # @return [nil]
      def remove_check_constraint(condition = nil, **options)
        changing!("remove_check_constraint")
        @migration.remove_check_constraint(@table.name, condition, **options)
        nil
      end

      # @return [Boolean]
      def column_exists?(name, type = nil, **options) = @migration.column_exists?(@table.name, name, type, **options)
      # @return [Boolean]
      def index_exists?(columns, **options) = @migration.index_exists?(@table.name, columns, **options)

      # What RailsSteps#reference hands its parts to, for a table being
      # created.
      def put_column(table, name, type, options)
        if @table.name == table && !@table.column(name).nil?
          message = "create_table #{table}: the column #{name} is declared twice"
          raise ArgumentError, message
        end
        if name == @table.key_name && !@table.without_id?
          message = "create_table #{table}: the primary key #{name} is declared as it is; give id: false for a table " \
                    "without one"
          raise ArgumentError, message
        end
        if options[:primary_key] == true
          rest = StepOptions.without(options, :primary_key)
          given = @steps.column("t.#{type}", name, type, rest)
          @table.assign_key(name, type.to_s == "uuid" ? :uuid : given.type, given.limit)
          @table.mark_with_id
          return nil
        end
        @table.add_column(@steps.column("t.#{type}", name, type, options))
        nil
      end

      def put_index(table, columns, options)
        if @changing
          @migration.add_index(table, columns, **options)
        else
          @table.add_index(@steps.index("t.index", table, columns, options))
        end
        nil
      end

      def put_foreign_key(table, to_table, options)
        if @changing
          @migration.add_foreign_key(table, to_table, **options)
        else
          @table.add_foreign_key(@steps.foreign_key("t.foreign_key", table, to_table, options))
        end
        nil
      end

      private

      def columns(names, type, options)
        if names.empty?
          message = "t.#{type} needs the name of a column"
          raise ArgumentError, message
        end
        names.each { |name| column(name, type, **options) }
        nil
      end

      def changing!(step)
        return nil if @changing

        message = "t.#{step} is for change_table, not create_table"
        raise ArgumentError, message
      end

      # As in Rails, where the steps of a `t` take no condition.
      def refuse_condition(step, options)
        return nil unless options.key?(:if_exists) || options.key?(:if_not_exists)

        message = "#{step} takes no if_exists: or if_not_exists:; write the step outside the block, " \
                  "with the table's name"
        raise ArgumentError, message
      end
    end
  end
end
