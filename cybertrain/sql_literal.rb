require "cybertrain/cast"

module Cybertrain
  # SQL text that the application marked as such with `Arel.sql(text)`: a
  # query method that takes names or values otherwise (order, pluck,
  # update_all) writes it as it stands. Never make one of request data.
  # Not a String, unlike Rails' (Spinel compiles no subclass of String).
  #
  # With cybertrain/arel (an application that names `arel_table`, or more of
  # Arel than `Arel.sql`) it is also what every expression of Arel is, and
  # has the comparisons, `and`, `or`, `asc`, `as` and the like.
  # @api public
  class SqlLiteral
    # The SQL with one `?` for each of the binds.
    # @api private
    attr_reader :bound_sql__literal
    # @api private
    attr_reader :binds__literal
    # The table and the column of `Post.arel_table[:title]`, "" for any
    # other expression.
    # @api private
    attr_reader :table__literal, :column__literal

    # @param text [String]
    # @param binds [Array<Object>] what Cast.to_sql answers
    def initialize(text, binds = Cast.empty_binds, table = "", column = "")
      @bound_sql__literal = text.to_s
      @binds__literal = binds
      @table__literal = table
      @column__literal = column
    end

    # The text, its values written in as literals.
    # @api private
    def text__literal
      @binds__literal.empty? ? @bound_sql__literal : Model.written_binds__sanitize(@bound_sql__literal, @binds__literal)
    end

    def to_s = text__literal
    # @return [String] the SQL, its values written in as literals
    # @api public
    def to_sql = text__literal
  end
end

# Rails' `Arel.sql`, the mark of raw SQL. The rest of Arel is in
# cybertrain/arel, which gen/app.rb requires where the application uses it.
module Arel
  # @example
  #   Arel.sql("LOWER(title)")
  #   Arel.sql("views + ?", 2)
  # @param text [String] SQL, never built from request data
  # @param binds [Array<Object>] a value for each `?`, or a Hash for the
  #   `:name`s, as `where` takes them
  # @return [Cybertrain::SqlLiteral]
  # @api public
  def self.sql(text, *binds)
    return Cybertrain::SqlLiteral.new(text) if binds.empty?

    values = Cybertrain::Cast.empty_binds
    sql = Cybertrain::SqlBinds.expand_for("Arel.sql", text, binds, values)
    Cybertrain::SqlLiteral.new(sql, values)
  end
end
