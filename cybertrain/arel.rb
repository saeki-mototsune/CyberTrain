# cybertrain/arel: the part of Arel that an application's queries are written
# with (docs/design.md D278): `Post.arel_table[:score].gt(3)`, `and`, `or`,
# `asc`, `lower`, `as`, `Arel.star`, `relation.arel.exists`. gen/app.rb
# requires it when a file of the application names `arel_table` or calls more
# of Arel than `Arel.sql`. Arel's own classes (Arel::Nodes, the managers)
# are not here.
require "cybertrain/model"
require "cybertrain/relation/typed"
require "cybertrain/sql_literal"

module Arel
  # `*`: `Post.arel_table[Arel.star]` in `select`, `Arel.star.count`.
  # @return [Cybertrain::SqlLiteral]
  # @api public
  def self.star = Cybertrain::SqlLiteral.new("*")
end

module Cybertrain
  # Every expression is SQL text with its binds. Where the other side of a
  # comparison is a column, a function or `Arel.sql(...)` it is written as
  # it is; any other value is bound, as the column's type stores it.
  class SqlLiteral
    # --- comparisons -------------------------------------------------------

    # `=`; of nil `IS NULL`.
    # @param value [Object]
    # @return [Cybertrain::SqlLiteral]
    # @api public
    def eq(value)
      return sql_node__arel("#{@bound_sql__literal} IS NULL", Cast.empty_binds) if value.nil?

      compared__arel("=", value)
    end

    # `!=`; of nil `IS NOT NULL`. A NULL is not among the rows, as in SQL.
    # @api public
    def not_eq(value)
      return sql_node__arel("#{@bound_sql__literal} IS NOT NULL", Cast.empty_binds) if value.nil?

      compared__arel("!=", value)
    end

    # @api public
    def gt(value) = compared__arel(">", value)
    # @api public
    def gteq(value) = compared__arel(">=", value)
    # @api public
    def lt(value) = compared__arel("<", value)
    # @api public
    def lteq(value) = compared__arel("<=", value)

    # `BETWEEN` the ends of a Range; an open end is not compared.
    # @param range [Range]
    # @api public
    def between(range)
      from = range.begin
      to = range.end
      return sql_node__arel("1 = 1", Cast.empty_binds) if from.nil? && to.nil?
      return range.exclude_end? ? lt(to) : lteq(to) if from.nil?
      return gteq(from) if to.nil?

      gteq(from).and(range.exclude_end? ? lt(to) : lteq(to))
    end

    # @api public
    def not_between(range) = between(range).not

    # `IN`, of a list or of a relation's rows. An empty list matches nothing.
    # @param values [Array, Cybertrain::Relation]
    # @api public
    def in(values) = among__arel("IN", "1 = 0", values)

    # `NOT IN`. An empty list matches every row.
    # @api public
    def not_in(values) = among__arel("NOT IN", "1 = 1", values)

    # `LIKE` the pattern, whose `%` and `_` stand for other text; a
    # backslash before them, as sanitize_sql_like writes, makes them text.
    # Whether case counts is up to the database: not in SQLite's ASCII
    # letters, and in MySQL as the column's collation says. `case_sensitive`
    # changes neither, as in Rails.
    # @param pattern [String, Cybertrain::SqlLiteral]
    # @param escape [String, nil] another escape character
    # @api public
    def matches(pattern, escape = nil, _case_sensitive = false) = like__arel("LIKE", pattern, escape)

    # @api public
    def does_not_match(pattern, escape = nil, _case_sensitive = false) = like__arel("NOT LIKE", pattern, escape)

    # Whether any of the patterns matches.
    # @param patterns [Array<String>]
    # @api public
    def matches_any(patterns, escape = nil, _case_sensitive = false) = joined_likes__arel(patterns, escape, " OR ")

    # @api public
    def matches_all(patterns, escape = nil, _case_sensitive = false) = joined_likes__arel(patterns, escape, " AND ")

    # --- joining conditions ------------------------------------------------

    # @param other [Cybertrain::SqlLiteral]
    # @api public
    def and(other) = joined__arel(" AND ", other)

    # @api public
    def or(other) = joined__arel(" OR ", other)

    # @api public
    def not = sql_node__arel("NOT (#{@bound_sql__literal})", @binds__literal)

    # --- order ---------------------------------------------------------------

    # @api public
    def asc = sql_node__arel("#{@bound_sql__literal} ASC", @binds__literal)
    # @api public
    def desc = sql_node__arel("#{@bound_sql__literal} DESC", @binds__literal)
    # After `asc` or `desc`.
    # @api public
    def nulls_first = nulls__arel(true)
    # @api public
    def nulls_last = nulls__arel(false)

    # --- functions -------------------------------------------------------------

    # @api public
    def lower = function__arel("LOWER")
    # @api public
    def count(distinct = false)
      return sql_node__arel("COUNT(DISTINCT #{@bound_sql__literal})", @binds__literal) if distinct

      function__arel("COUNT")
    end
    # @api public
    def sum = function__arel("SUM")
    # @api public
    def average = function__arel("AVG")
    # @api public
    def minimum = function__arel("MIN")
    # @api public
    def maximum = function__arel("MAX")

    # @api public
    def +(other) = calculated__arel("+", other)
    # @api public
    def -(other) = calculated__arel("-", other)
    # @api public
    def *(other) = calculated__arel("*", other)
    # @api public
    def /(other) = calculated__arel("/", other)

    # The expression under a name, for `select`: the records answer it as
    # `record.total` and `record.read_attribute(:total)`.
    # @param name [String, Symbol]
    # @api public
    def as(name)
      text = Key.string_of(name)
      raise ArgumentError, "as: #{text.inspect} is not a name of letters, digits and _" unless Ident.column?(text)

      sql_node__arel("#{@bound_sql__literal} AS #{Relation.quote_ident(text)}", @binds__literal)
    end

    # --- how they are written ----------------------------------------------------

    # @api private
    def sql_node__arel(sql, binds) = SqlLiteral.new(sql, binds)

    def function__arel(name) = sql_node__arel("#{name}(#{@bound_sql__literal})", @binds__literal)

    def compared__arel(operator, value)
      binds = copied_binds__arel
      right = operand__arel("Arel", value, binds)
      sql_node__arel("#{@bound_sql__literal} #{operator} #{right}", binds)
    end

    def calculated__arel(operator, value)
      binds = copied_binds__arel
      right = operand__arel("Arel", value, binds)
      sql_node__arel("(#{@bound_sql__literal} #{operator} #{right})", binds)
    end

    def copied_binds__arel
      out = Cast.empty_binds
      Relation.append_binds(out, @binds__literal)
      out
    end

    # The SQL of the other side of a comparison, its binds onto `out`.
    def operand__arel(method, value, out)
      case value
      when SqlLiteral
        Relation.append_binds(out, value.binds__literal)
        value.bound_sql__literal
      when Relation
        Relation.append_binds(out, value.subquery_binds__where)
        "(#{value.subquery_sql__where})"
      when Array, Range, Hash, GroupedRelation
        raise ArgumentError, "#{method}: a comparison takes one value, got #{value.class.name}; write in(list) or " \
                             "between(range)"
      else
        out << bound__arel(value)
        "?"
      end
    end

    # A value as the column stores it; of an expression as `where` binds
    # one to a `?`.
    def bound__arel(value)
      case value
      when Model then value.no_key__id? ? nil : value.key_value__id
      when Params, UploadedFile then nil
      else
        return Cast.to_sql(value) if @column__literal == ""

        rel = Relation.of_table__where(@table__literal)
        rel.check_not_json("Arel", @column__literal)
        rel.check_not_encrypted("Arel", @column__literal)
        rel.bind_for(@column__literal, value)
      end
    end

    def among__arel(operator, without, values)
      binds = copied_binds__arel
      case values
      when Relation
        Relation.append_binds(binds, values.subquery_binds__where)
        return sql_node__arel("#{@bound_sql__literal} #{operator} (#{values.subquery_sql__where})", binds)
      when SqlLiteral
        Relation.append_binds(binds, values.binds__literal)
        return sql_node__arel("#{@bound_sql__literal} #{operator} (#{values.bound_sql__literal})", binds)
      when Range then return operator == "IN" ? between(values) : not_between(values)
      when Array then nil
      else raise ArgumentError, "Arel: #{operator} takes a list or a relation, got #{values.class.name}"
      end
      marks = Array.new(0) { "" }
      null = false
      values.each do |value|
        null = true if value.nil?
        marks << operand__arel("Arel", value, binds) unless value.nil?
      end
      # As in Rails: a nil in the list asks for NULL.
      alone = operator == "IN" ? eq(nil) : not_eq(nil)
      return null ? alone : sql_node__arel(without, Cast.empty_binds) if marks.empty?

      listed = "#{@bound_sql__literal} #{operator} (#{marks.join(", ")})"
      return sql_node__arel(listed, binds) unless null

      sql_node__arel("(#{listed} #{operator == "IN" ? "OR" : "AND"} #{alone.bound_sql__literal})", binds)
    end

    def like__arel(operator, pattern, escape)
      binds = copied_binds__arel
      text = pattern.is_a?(SqlLiteral) ? operand__arel("matches", pattern, binds) : "?"
      binds << pattern.to_s unless pattern.is_a?(SqlLiteral)
      tail = Cybertrain::DB::Dialect.relation_like_escape
      tail = " ESCAPE #{Model.literal__sanitize(escape.to_s)}" unless escape.nil?
      sql_node__arel("#{@bound_sql__literal} #{operator} #{text}#{tail}", binds)
    end

    def joined_likes__arel(patterns, escape, word)
      return sql_node__arel(word == " OR " ? "1 = 0" : "1 = 1", Cast.empty_binds) if patterns.empty?

      texts = Array.new(0) { "" }
      binds = Cast.empty_binds
      patterns.each do |pattern|
        one = like__arel("LIKE", pattern, escape)
        texts << one.bound_sql__literal
        Relation.append_binds(binds, one.binds__literal)
      end
      sql_node__arel("(#{texts.join(word)})", binds)
    end

    def joined__arel(word, other)
      case other
      when SqlLiteral
        binds = copied_binds__arel
        Relation.append_binds(binds, other.binds__literal)
        sql_node__arel("(#{@bound_sql__literal}#{word}#{other.bound_sql__literal})", binds)
      else raise ArgumentError, "Arel: and and or take another condition of Arel, got #{other.class.name}"
      end
    end

    def nulls__arel(first)
      text = @bound_sql__literal
      direction = ""
      direction = " ASC" if text.end_with?(" ASC")
      direction = " DESC" if text.end_with?(" DESC")
      bare = text[0, text.size - direction.size].to_s
      sql_node__arel(Cybertrain::DB::Dialect.relation_order_nulls(bare, direction, first), @binds__literal)
    end
  end

  # `Post.arel_table`: the columns of a model's table, as expressions.
  # @api public
  class ArelTable
    # @return [String]
    # @api public
    attr_reader :name

    def initialize(name)
      @name = name
    end

    # A column, by its name or that of an `alias_attribute`, or `*`.
    # @param column [Symbol, String, Cybertrain::SqlLiteral]
    # @return [Cybertrain::SqlLiteral]
    # @raise [ArgumentError] for a name the table has no column of
    # @api public
    def [](column)
      quoted = Relation.quote_ident(@name)
      case column
      when SqlLiteral then return SqlLiteral.new("#{quoted}.#{column.text__literal}", Cast.empty_binds, @name, "*")
      end
      rel = Relation.of_table__where(@name)
      given = Key.string_of(column)
      name = rel.column_name__alias(given)
      if rel.column_type(name) == :unknown
        raise ArgumentError, "arel_table: #{given.inspect} is not a column of #{@name}"
      end

      SqlLiteral.new("#{quoted}.#{Relation.quote_ident(name)}", Cast.empty_binds, @name, name)
    end

    # `LOWER(...)` of a text or an expression.
    # @api public
    def lower(value) = function__arel("LOWER", [value])

    # The first of the values that is not NULL.
    # @api public
    def coalesce(*values) = function__arel("COALESCE", values)

    def function__arel(name, values)
      binds = Cast.empty_binds
      texts = Array.new(0) { "" }
      blank = SqlLiteral.new("")
      values.each { |value| texts << blank.operand__arel(name, value, binds) }
      SqlLiteral.new("#{name}(#{texts.join(", ")})", binds)
    end
  end

  module RelationDelegation
    # The model's table, whose columns `where`, `order`, `select` and the
    # like take as Arel's expressions.
    # @example
    #   posts = Post.arel_table
    #   Post.where(posts[:score].gt(3).or(posts[:pinned].eq(true)))
    # @return [Cybertrain::ArelTable]
    # @api public
    def arel_table = ArelTable.new(table_name)
  end

  class Relation
    # As the model's, in the body of a scope.
    # @return [Cybertrain::ArelTable]
    # @api public
    def arel_table = ArelTable.new(@table)

    # What Rails' `relation.arel` is given to: `in(relation.arel)`, and
    # `where(relation.arel.exists)`. Here it is the relation itself.
    # @return [Cybertrain::Relation]
    # @api public
    def arel = self

    # `EXISTS (SELECT ...)`: whether the relation has a row, which may ask
    # about the row of the query around it.
    # @example
    #   stars = Star.arel_table
    #   Post.where(Star.where(stars[:post_id].eq(Post.arel_table[:id])).arel.exists)
    # @return [Cybertrain::SqlLiteral]
    # @api public
    def exists
      refuse_having
      binds = Cast.empty_binds
      Relation.append_binds(binds, subquery_binds__where)
      SqlLiteral.new("EXISTS (#{select_from_sql("1", windowed? ? @order : "", @limit, @offset, true)})", binds)
    end

    # The one column that the relation selects, of its first row, under a
    # name: a value for `select` that another table gives.
    # @example
    #   last = Review.where(Review.arel_table[:book_id].eq(Book.arel_table[:id])).select(:stars).limit(1)
    #   Book.select(:id, :title, last.arel.as("last_stars"))
    # @param name [String, Symbol]
    # @return [Cybertrain::SqlLiteral]
    # @api public
    def as(name)
      binds = Cast.empty_binds
      Relation.append_binds(binds, subquery_binds__where)
      subquery_sql__where # refuses what is no single column
      cell = @select_texts.empty? ? OWN + Relation.quote_ident(subquery_column__where) : @select_texts[0].to_s
      SqlLiteral.new("(#{select_from_sql(cell, windowed? ? @order : "", @limit, @offset, true)})", binds).as(name)
    end
  end
end
