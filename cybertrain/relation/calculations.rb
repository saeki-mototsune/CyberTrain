# Cybertrain::Relation, continued: the readers that answer what the column
# holds, as Rails has them (pluck, pick, sum, minimum, maximum, average,
# calculate), and how the columns they are given are read. Required at the
# end of cybertrain/relation.rb, after relation/aggregates.rb, which has the
# typed readers; group's are in relation/grouped.rb.
module Cybertrain
  # A column that a calculation is given: its SQL, and the relation that
  # knows how its cells are read.
  # @api private
  class CalculatedColumn
    # Its SQL; what the name of its aggregate says of it (`sum_views`); its
    # type (Relation#column_type), `:sql` for SQL text; and the table of the
    # records it stands for, "" for a column that is its value.
    attr_reader :sql__calc, :label__calc, :type__calc, :records__calc

    # `name` is "" for SQL text, which `relation` does not know.
    def initialize(relation, sql, name, type, label, records)
      @relation = relation
      @sql__calc = sql
      @name = name
      @type__calc = type
      @label__calc = label
      @records__calc = records
    end

    # What a pluck selects, which gives it a name of its own.
    def cell_sql__calc(method)
      return @sql__calc unless @type__calc == :sql

      CalculatedColumn.refuse_several__calc(method, @label__calc.inspect) if @sql__calc.strip.end_with?("*")
      @sql__calc.sub(/\s+AS\s+\w+\s*\z/i, "")
    end

    def self.refuse_several__calc(method, texts)
      raise ArgumentError, "#{method}: #{texts} is not one column; write one Arel.sql(...) for each"
    end

    # A cell as the attribute reads it.
    def read__calc(cell)
      return cell if @type__calc == :sql || cell.nil?

      @relation.read_cell__calc(@name, @type__calc, cell)
    end

    # The smallest or largest cell: the value an enum attribute stores, as
    # in Rails, and any other's as the attribute reads it.
    def extreme__calc(cell)
      return cell if @type__calc == :sql || cell.nil?
      return Relation.typed_cell(@type__calc, cell) if @relation.enum_column?(@name)

      @relation.read_cell__calc(@name, @type__calc, cell)
    end

    # A sum, 0 for none, a decimal's rounded to the places of the column.
    def total__calc(cell)
      case @type__calc
      when :integer then Cast.int(cell)
      when :float then Cast.float(cell)
      when :decimal then Cast.round_scale(Cast.float(cell), @relation.decimal_scale(@name))
      when :exact_decimal then @relation.exact_cell(cell.nil? ? 0 : cell, @relation.exact_scale(@name))
      else cell.nil? ? 0 : cell
      end
    end

    # The result of `operation` from its cell.
    def result__calc(operation, cell)
      case operation
      when "count" then Cast.int(cell)
      when "sum" then total__calc(cell)
      when "average" then Cast.float_or_nil(cell)
      else extreme__calc(cell)
      end
    end

    # Whether its cells are numbers.
    def numeric__calc? = [:integer, :float, :decimal, :exact_decimal].include?(@type__calc)

    # Raises for a column `operation` has no answer for.
    def check__calc(operation)
      return nil if @name == ""

      @relation.check_not_json(operation, @name)
      @relation.check_not_encrypted(operation, @name)
      @relation.check_not_exact(operation, @name) if operation == "average"
      return nil unless operation == "sum" || operation == "average"

      case @type__calc
      when :boolean
        # The share of the rows that have it.
        return nil if operation == "average"

        raise ArgumentError, "sum on a boolean column (#{@name}) is not supported: count the rows that have it, " \
                             "where(#{@name}: true).count"
      when :string, :text, :binary, :date, :datetime
        raise ArgumentError, "#{operation} on a #{@type__calc} column (#{@name}) is not supported: it takes a column of " \
                             "numbers"
      end
      nil
    end
  end

  class Relation
    # The columns' values in the matching rows, in the relation's order: a
    # flat Array for one column, an Array of them per row for several. Each
    # is what the attribute's reader answers: an enum's label, a Time, a
    # Date, `true`, the text of an encrypted column, nil for NULL; of a json
    # column what its text says, an Array too. A column of a joined table is
    # `"comments.body"` or `comments: :body`. Preloaded records answer
    # without a query. For an Array of one type there are {#ids},
    # {#pluck_int}, {#pluck_str} and {#pluck_float}.
    # @example
    #   Reading.order("id").pluck(:value)  # => [1.0, 2.0]
    #   Reading.order("id").pluck(:observed_at, :value)
    #   # => [[2026-10-01 09:00:00 UTC, 1.0], [2026-10-02 12:00:00 UTC, 2.0]]
    # @param columns [Array<Symbol, String, Hash, SqlLiteral>] column names;
    #   `Arel.sql(text)` is one expression, its cell as the database gives it
    # @return [Array<Object>, Array<Array<Object>>]
    # @raise [ArgumentError] without a column, for a name that is no column
    #   of the relation's tables, or for an Arel.sql of several columns
    # @api public
    def pluck(*columns) = plucked__calc("pluck", columns, @limit)

    # What {#pluck} answers for the first row, whatever limit the relation
    # has, nil when nothing matches.
    # @example
    #   Reading.order("id").pick(:value)       # => 1.0
    #   Reading.order("id").pick(:id, :value)  # => [1, 1.0]
    # @param columns [Array<Symbol, String, Hash, SqlLiteral>]
    # @return [Object, Array<Object>, nil]
    # @raise [ArgumentError] as {#pluck} does
    # @api public
    def pick(*columns)
      found = plucked__calc("pick", columns, 1)
      found.empty? ? nil : found[0]
    end

    # The sum of `column` over the matching rows, 0 without any: an Integer,
    # a Float, or for an exact_decimal column a BigDecimal. With a block,
    # what it answers for each record, added in Ruby.
    # @example
    #   Stat.where(project_id: 1).sum(:calls)          # => 12
    #   Line.joins(:order).sum(Arel.sql("price * quantity"))
    #   Post.all.sum { |post| post.title.size }
    # @param column [Symbol, String, SqlLiteral] a column of numbers; with a
    #   block, what to start from
    # @return [Integer, Float, BigDecimal]
    # @raise [ArgumentError] for a column of another type, or on a relation
    #   with a limit or offset
    # @api public
    def sum(column = nil, &blk)
      return to_a.map(&blk).sum(column.nil? ? 0 : column) unless blk.nil?

      calculated__calc("sum", column)
    end

    # The smallest value of `column`, by its type (an enum's stored value),
    # nil when no row matches or every one is NULL.
    # @example
    #   Post.minimum(:created_at)  # => 2026-10-01 09:00:00 UTC
    # @param column [Symbol, String, SqlLiteral]
    # @return [Object]
    # @raise [ArgumentError] for a json or an encrypted column, or on a
    #   relation with a limit or offset
    # @api public
    def minimum(column) = calculated__calc("minimum", column)

    # The largest value of `column`, as {#minimum}.
    # @example
    #   Post.maximum(:views)  # => 10
    # @param column [Symbol, String, SqlLiteral]
    # @return [Object]
    # @raise [ArgumentError] as {#minimum} does
    # @api public
    def maximum(column) = calculated__calc("maximum", column)

    # The calculation of that name: `calculate(:sum, :views)`.
    # @param operation [Symbol, String] count, sum, average, minimum or
    #   maximum
    # @param column [Symbol, String, SqlLiteral, nil]
    # @return [Object]
    # @raise [ArgumentError] for another name
    # @api public
    def calculate(operation, column = nil)
      case Relation.operation__calc(operation)
      when "count" then count(column)
      when "average" then average(column)
      when "sum" then calculated__calc("sum", column)
      when "minimum" then calculated__calc("minimum", column)
      else calculated__calc("maximum", column)
      end
    end

    # The name of a calculation, checked.
    def self.operation__calc(operation)
      name = Key.string_of(operation).downcase
      return name if ["count", "sum", "average", "minimum", "maximum"].include?(name)

      raise ArgumentError, "calculate takes :count, :sum, :average, :minimum or :maximum, not #{name.inspect}"
    end

    # The SQL function of one.
    def self.function__calc(operation)
      case operation
      when "count" then "COUNT"
      when "sum" then "SUM"
      when "average" then "AVG"
      when "minimum" then "MIN"
      else "MAX"
      end
    end

    # sum, minimum and maximum. Rails puts a limit and offset behind the one
    # row that the aggregate answers, so they cut nothing, or that row.
    def calculated__calc(operation, given)
      column = column__calc(operation, given)
      column.check__calc(operation)
      return column.result__calc(operation, nil) if @none

      check_includes__calc(operation) if operation == "sum"
      if windowed?
        list = operation == "sum" ? "sum" : operation[0, 3]
        raise ArgumentError, "#{operation} on a relation with a limit or offset is not supported, since Rails does not " \
                             "cut the rows then: write unscope(:limit, :offset).#{operation}(...) for every row, " \
                             "pluck(...).compact.#{list} for those of the relation"
      end

      column.result__calc(operation, aggregate_expr(Relation.function__calc(operation), column.sql__calc))
    end

    # Rails joins the associations of `includes` when it reads columns: a
    # record with three comments then comes, and is added, three times. Here
    # they are not joined, so what would repeat a record raises.
    def check_includes__calc(operation)
      return nil if @rows_joined

      name = repeated_include__calc
      return nil if name == ""

      raise ArgumentError, "#{operation} after includes(:#{name}) is not supported: Rails joins the association then, and a " \
                           "record comes once for each row of it; write unscope(:includes) for each record once, or " \
                           "eager_load for the join"
    end

    # The first included association that is no belongs_to, "" for none.
    def repeated_include__calc
      @included.each do |path|
        rel = self
        path.split(".").each do |name|
          return path.split(".")[0].to_s if rel.association_key__where(name) == ""

          rel = Relation.of_table__where(rel.association_table__where(name))
        end
      end
      ""
    end

    # Whether count is given no column, or what stands for the rows.
    def self.every_row__calc?(given) = given.nil? || given.to_s == "all" || given.to_s == "*"

    # Whether COUNT takes each value once although nobody said distinct, as
    # Rails does where an association is joined for the records, and for a
    # column where includes names one.
    def counts_once__calc?(column) = @rows_joined || (column && !@included.empty?)

    # Adds paths that includes named.
    def add_included__calc(paths)
      @included = @included + paths.reject { |path| @included.include?(path) }
      nil
    end

    # The column that Rails counts for a count without one: what select named;
    # "" for the rows, as where eager_load counts the records.
    def counted_select__calc
      return "" if @select_names.empty? || (@rows_joined && !@distinct)
      return "#{@table}.#{@select_names[0]}" if @select_names.size == 1
      return "" unless @distinct

      raise ArgumentError, "count of a distinct select of several columns is not supported, since Rails leaves out " \
                           "the rows whose last column is NULL: write count(:all) for every row"
    end

    # --- the columns given ----------------------------------------------------

    # What a method is given as columns, one name for each: Arrays and
    # `comments: [:body, :stars]` taken apart.
    def self.names__calc(method, given)
      out = Cast.empty_array
      given.each do |one|
        case one
        when Array then names__calc(method, one).each { |each| out << each }
        when Hash
          one.each do |table, columns|
            names__calc(method, [columns]).each do |column|
              out << "#{Key.string_of(table)}.#{Key.string_of(column)}"
            end
          end
        else out << one
        end
      end
      raise ArgumentError, "#{method}: name at least one column" if out.empty?

      out
    end

    # The column that `given` names: `title`, `"posts.title"`, one in a
    # function that takes a column (`"LOWER(title)"`, as order reads it) or
    # Arel.sql. Any other text raises: names may come from a request.
    def column__calc(method, given)
      case given
      when SqlLiteral
        return sql_column__calc(method, given.text__literal) if given.column__literal == ""

        named_column__calc(method, "#{given.table__literal}.#{given.column__literal}")
      when Symbol, String
        name = Key.string_of(given)
        name.include?("(") ? function_column__calc(method, name) : named_column__calc(method, name)
      else
        raise ArgumentError, "#{method} takes the name of a column or Arel.sql(\"...\"), not #{given.inspect}"
      end
    end

    # SQL text. One that is a column's name is that column, as in Rails.
    def sql_column__calc(method, text)
      text.split(".").each do |part|
        next if Ident.column?(part)

        check_exact_sql(method, text)
        return CalculatedColumn.new(self, text, "", :sql, text, "")
      end
      named_column__calc(method, text)
    end

    def function_column__calc(method, text)
      sql = order_primary__order(text)
      Relation.refuse_column__calc(method, text) if sql == ""
      from = text.rindex("(").to_i + 1
      inner = text[from, text.index(")").to_i - from].to_s
      column = inner == "" ? nil : named_column__calc(method, inner)
      unless column.nil?
        # The function's result has a type of its own.
        Relation.refuse_column__calc(method, text) if method == "sum" && !column.numeric__calc?
        column.check__calc(method)
      end
      check_exact_sql(method, text)
      CalculatedColumn.new(self, sql, "", :sql, text, "")
    end

    def self.refuse_column__calc(method, text)
      raise ArgumentError, "#{method}: #{text.inspect} is not a column name (mark raw SQL as such: " \
                           "#{method}(Arel.sql(\"...\")))"
    end

    def named_column__calc(method, text)
      parts = text.split(".")
      ok = parts.size == 1 || parts.size == 2
      parts.each { |part| ok = false unless Ident.column?(part) }
      Relation.refuse_column__calc(method, text) if !ok || text.end_with?(".")
      return joined_column__calc(method, parts[0], parts[1], text) if parts.size == 2 && parts[0] != @table

      name = column_name__alias(parts[parts.size - 1])
      type = column_type(name)
      if type == :unknown && knows_columns__calc?
        table = parts.size == 1 ? joined_with__calc(method, name) : ""
        raise ArgumentError, "#{method}: #{name.inspect} is not a column of #{@table}" if table == ""

        return joined_column__calc(method, table, name, text)
      end
      CalculatedColumn.new(self, OWN + Relation.quote_ident(name), name, type, text, "")
    end

    # A column of a table that the relation joins, given as `label`.
    def joined_column__calc(method, table, name, label)
      # A JOIN clause String may name any table, or an alias of one.
      unless @join_tables.include?(table) || @join_tables.include?("")
        raise ArgumentError, "#{method}: #{"#{table}.#{name}".inspect} is of a table that the relation does not join"
      end

      rel = Relation.of_table__where(table)
      type = rel.column_type(name)
      if type == :unknown && rel.knows_columns__calc?
        raise ArgumentError, "#{method}: #{name.inspect} is not a column of #{table}"
      end

      sql = "#{Relation.quote_ident(table)}.#{Relation.quote_ident(name)}"
      CalculatedColumn.new(rel, sql, name, type == :unknown ? :sql : type, label, "")
    end

    # The joined table that has the column `name`, "" for none.
    def joined_with__calc(method, name)
      found = Array.new(0) { "" }
      @join_tables.each { |table| found << table unless Relation.of_table__where(table).column_type(name) == :unknown }
      return "" if found.empty?
      return found[0] if found.size == 1

      raise ArgumentError, "#{method}: #{name} is a column of #{found.join(" and ")}; write \"#{found[0]}.#{name}\""
    end

    # Whether column_type is the schema's: a hand-written relation's answers
    # what it was written to.
    def knows_columns__calc? = column_type(key_name__id) != :unknown

    # --- cells ----------------------------------------------------------------

    # The cell of this table's column `name`, of the type `type`, as the
    # attribute's reader answers it.
    def read_cell__calc(name, type, cell)
      return enum_cell(name, cell) if enum_column?(name)
      return decrypted_cell__calc(name, cell) if encrypted_column?(name)

      case type
      when :json then Cast.json_value(Cast.str_or_nil(cell))
      when :exact_decimal then exact_cell(cell, exact_scale(name))
      else Relation.typed_cell(type, cell)
      end
    end

    # The text of an encrypted column's cell; the generated subclass of a
    # model with `encrypts` answers it.
    def decrypted_cell__calc(name, cell) = Cast.str_or_nil(cell)

    # Values of every type a cell can be (NOTES rules 9 and 46), for an
    # Array that Spinel types as the union.
    def self.empty_cells
      row = [nil, 0, 0.0, "", true, Time.at(0), Date.new(1970, 1, 1), Cast.empty_array, Cast.empty_hash]
      row.clear
      row
    end

    # select_rows' answer where no row can come.
    def self.no_rows__calc
      rows = [{ "k" => Cast.str_or_nil(""), "n" => nil, "v" => nil }]
      rows.clear
      rows
    end

    # A cell as the column type `type` (column_type) reads it.
    def self.typed_cell(type, v)
      case type
      when :integer then Cast.int_or_nil(v)
      when :float, :decimal then Cast.float_or_nil(v)
      when :boolean then Cast.bool_or_nil(v)
      when :datetime then Cast.time_or_nil(v)
      when :date then Cast.date_or_nil(v)
      when :sql then v
      else Cast.str_or_nil(v)
      end
    end

    def plucked__calc(method, given, limit)
      names = Relation.names__calc(method, given)
      whole = @records_preloaded && !@held_merged
      return loaded_cells__calc(names) if whole && names.all? { |name| attribute__calc?(name) }

      columns = names.map { |name| column__calc(method, name) }
      out = Relation.empty_cells
      return out if @none || limit == 0

      check_plucked__calc if method == "pluck"
      list = Array.new(0) { "" }
      i = -1
      columns.each do |column|
        i += 1
        list << "#{column.cell_sql__calc(method)} AS cybertrain_c#{i}"
      end
      sql = select_sql(list.join(", "), @order, limit, @offset)
      rows = locked_cells__sql(sql, binds, statement_name__sql("Pluck"))
      # "title, pages" is two: the first has no name of ours.
      if !rows.empty? && rows[0].size > columns.size
        texts = columns.select { |column| column.type__calc == :sql }.map { |column| column.label__calc.inspect }
        CalculatedColumn.refuse_several__calc(method, texts.join(" or "))
      end
      rows.each do |found|
        if columns.size == 1
          out << columns[0].read__calc(found["cybertrain_c0"])
        else
          row = Relation.empty_cells
          i = -1
          columns.each do |column|
            i += 1
            row << column.read__calc(found["cybertrain_c#{i}"])
          end
          out << row
        end
      end
      out
    end

    # Of a join that repeats the records, Rails cuts the records, a SELECT
    # its rows.
    def check_plucked__calc
      check_includes__calc("pluck")
      return nil unless windowed? && repeats_records__order?

      raise ArgumentError, "pluck after eager_load with a limit or offset is not supported: the join repeats the records; " \
                           "write pluck on where(id: relation.ids)"
    end

    # Whether the records themselves can answer `name`: an attribute, and
    # not a json one, whose reader has a Hash for NULL and for an Array.
    def attribute__calc?(name)
      case name
      when Symbol, String
        type = column_type(column_name__alias(Key.string_of(name)))
        type != :unknown && type != :json
      else false
      end
    end

    # The attributes of the preloaded records.
    def loaded_cells__calc(names)
      keys = names.map { |name| column_name__alias(Key.string_of(name)).to_sym }
      out = Relation.empty_cells
      to_a.each do |rec|
        if keys.size == 1
          out << rec.read_attribute(keys[0])
        else
          row = Relation.empty_cells
          keys.each { |key| row << rec.read_attribute(key) }
          out << row
        end
      end
      out
    end
  end
end
