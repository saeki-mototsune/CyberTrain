# Cybertrain::Model, continued: sanitize_sql, sanitize_sql_array and
# sanitize_sql_like, for SQL text that an application writes itself.
# Required at the end of cybertrain/model.rb.
module Cybertrain
  class Model
    # `string` with each `%`, `_` and `escape` in it escaped, so that LIKE
    # takes them as text: `where("title LIKE ?", "%#{Post.sanitize_sql_like(
    # term)}%")`. SQLite has no escape character of its own, so end the
    # condition there with `ESCAPE '\'`, or use `where_like`.
    # @param string [String]
    # @param escape [String]
    # @return [String]
    # @api public
    def self.sanitize_sql_like(string, escape = "\\")
      out = +""
      string.to_s.each_char do |char|
        out << escape if char == "%" || char == "_" || char == escape
        out << char
      end
      out
    end

    # SQL text from `[sql, *values]`, `?` or `:name` as a relation's `where`
    # takes them, each value written in as a quoted literal. For a place
    # that takes text alone; where a method takes values, give it those.
    # @example
    #   Post.sanitize_sql_array(["title = ? AND id IN (?)", "it's", [1, 2]])
    #   # => "title = 'it''s' AND id IN (1, 2)"
    # @param ary [Array]
    # @return [String]
    # @raise [ArgumentError] for a list of the request, or when the values
    #   do not match the placeholders, or one cannot be written as a literal
    # @api public
    def self.sanitize_sql_array(ary)
      RequestList.refuse_as_sql!(ary, "where(id: list)")
      values = Cast.empty_array
      i = -1
      ary.each do |value|
        i += 1
        values << value if i > 0
      end
      first = ary[0]
      case first
      when String then Model.literal_sql__sanitize(first, values)
      else raise ArgumentError, "sanitize_sql_array: the Array starts with its SQL String"
      end
    end

    # {.sanitize_sql_array} of an Array; a String as it is. nil is "".
    # @param condition [String, Array, nil]
    # @return [String]
    # @api public
    def self.sanitize_sql(condition)
      case condition
      when nil then ""
      when String then condition
      when SqlLiteral then condition.text__literal
      when Array then sanitize_sql_array(condition)
      else raise ArgumentError, "sanitize_sql takes a String or an Array of SQL and its values"
      end
    end

    # {.sanitize_sql} by the other names Rails has for it.
    # @api public
    def self.sanitize_sql_for_conditions(condition) = sanitize_sql(condition)

    # @api public
    def self.sanitize_sql_for_order(condition) = sanitize_sql(condition)

    # The SET of an UPDATE: as {.sanitize_sql}, and a Hash as `column = value`
    # for each pair.
    # @param assignments [String, Array, Hash]
    # @return [String]
    # @api public
    def self.sanitize_sql_for_assignment(assignments, _table = nil)
      case assignments
      when Hash
        assignments.map do |name, value|
          "#{Relation.checked_column("sanitize_sql_for_assignment", name)} = #{literal__sanitize(Cast.to_sql(value))}"
        end.join(", ")
      else sanitize_sql(assignments)
      end
    end

    def self.literal_sql__sanitize(sql, values)
      binds = Cast.empty_binds
      text = SqlBinds.expand_for("sanitize_sql_array", sql, values, binds)
      starts = Array.new(0) { 0 }
      stops = Array.new(0) { 0 }
      if SqlBinds.find_placeholders(text, starts, stops)
        raise ArgumentError, "sanitize_sql_array: a numbered parameter (?1) is not supported in #{sql.inspect}"
      end

      written_binds__sanitize(text, binds)
    end

    # `text` with each of `binds` written in as a literal for its `?`.
    # @api private
    def self.written_binds__sanitize(text, binds)
      return text if binds.empty?

      starts = Array.new(0) { 0 }
      stops = Array.new(0) { 0 }
      SqlBinds.find_placeholders(text, starts, stops)
      out = +""
      from = 0
      i = 0
      while i < binds.size
        out << text.byteslice(from, starts[i] - from).to_s << literal__sanitize(binds[i])
        from = stops[i]
        i += 1
      end
      out << text.byteslice(from, text.bytesize - from).to_s
      out
    end

    # A bound value as a literal of the adapter's SQL.
    def self.literal__sanitize(value)
      case value
      when nil then "NULL"
      when Integer then value.to_s
      when Float
        raise ArgumentError, "sanitize_sql_array: #{value} is not a number SQL can hold" unless value.finite?

        value.to_s
      when String then DB::Dialect.sanitize_quote(value)
      when Symbol then DB::Dialect.sanitize_quote(value.to_s)
      when DB::Blob then "X'#{value.blob_bytes.unpack1("H*")}'"
      else raise ArgumentError, "sanitize_sql_array: #{value.class} is no value of a placeholder"
      end
    end
  end
end
