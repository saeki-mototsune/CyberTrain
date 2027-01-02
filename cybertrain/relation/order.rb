# Cybertrain::Relation, continued: ORDER BY (order, order_sql, reorder,
# reverse_order, in_order_of). Required at the end of cybertrain/relation.rb,
# as relation/aggregates.rb is.
require "cybertrain/sql_literal"
require "cybertrain/relation/sql_binds"

module Cybertrain
  class Relation
    # order: adds terms behind the ones there are, as Rails does (reorder
    # replaces them). An argument is
    #
    # - a Symbol or a String: a comma-separated list of `column [ASC|DESC]`,
    #   where the column may name its table (`posts.title`), stand in a
    #   function of one argument (`LOWER(title)`) and be followed by
    #   `COLLATE name` and `NULLS FIRST` or `NULLS LAST`. Each name is
    #   checked and quoted;
    # - a Hash: `{ title: :desc }`, or `{ comments: { id: :desc } }` for a
    #   joined table, by its name or its association's;
    # - `Arel.sql(text)`: SQL, as given;
    # - an Array of these; nil and a blank String add nothing.
    #
    # Anything else (an expression, a stray `;`) raises ArgumentError. The
    # order is the DEVELOPER's (an allowlisted value, a literal), so a bad
    # one is a programmer error and a 500 at error level, not a 400: it is
    # not the client's fault. Request data must never reach `order`
    # unvalidated, because even a well-formed term can name a column that
    # does not exist (a DB::Error, a 500) or a secret column (ordering by it
    # leaks the values' relative order). Only an allowlist is safe:
    # Post.order(SORTS.fetch(params[:sort].to_s, "id")).
    # The term is shown with String#inspect (identical on both runtimes), so
    # a decoded newline in it cannot forge a log line.
    def add_orders__order(args)
      raise ArgumentError, "order: name at least one column" if args.empty?

      append_order__order(order_text__order("order", args))
    end

    # add_orders__order of one argument.
    def set_order(order)
      args = Cast.empty_array
      args << order
      add_orders__order(args)
    end

    # @api private
    def set_default_order__id
      return set_order(:id) if implicit_order__id == ""

      append_order__order(default_order__id)
    end

    # A raw ORDER BY fragment, added as given: order_sql("lower(title) DESC").
    # Never pass request data here.
    def add_order_sql(sql)
      check_exact_order(sql)
      append_order__order(sql.strip == "" ? "" : sql)
    end

    # reorder: the terms given take the place of all there are; nil clears
    # the order.
    def set_reorder__order(args)
      raise ArgumentError, "reorder: name at least one column, or nil for no order" if args.empty?

      before = @order_joins.size
      text = order_text__order("reorder", args)
      joins = @order_joins[before, @order_joins.size - before]
      clear_order__order
      @reordered = true
      append_order__order(text)
      @order_joins = joins
      nil
    end

    # reverse_order: every term turned around, by id descending without one.
    def set_reversed__order
      @order = Relation.reversed__order(order_or_id)
      nil
    end

    # in_order_of(:state, ["open", "closed"]): the rows in the order of the
    # values, only those with one of them unless `filter` is false. The
    # values are bound and cast as where's are; nil stands for NULL. Without
    # a value no row is left, as in Rails.
    def set_in_order_of__order(column, values, filter)
      name = column_name__alias(Key.string_of(column))
      if column_type(name) == :unknown
        raise ArgumentError, "in_order_of: #{name.inspect} is not a column of #{@table}"
      end

      check_not_json("in_order_of", name)
      check_not_encrypted("in_order_of", name)
      list = Cast.empty_array
      case values
      when Params then raise ArgumentError, "in_order_of: takes a list of values, not #{values.class.name}"
      else values.each { |v| list << v }
      end
      return set_none if list.empty?

      quoted = OWN + Relation.quote_ident(name)
      terms = @wheres.size
      binds = @binds.size
      own = Cast.empty_binds
      text = +"CASE"
      # The condition first: it refuses what is no value of the column.
      add_term__where(list_term__where(self, quoted, name, list), name, @binds.size - binds)
      i = 0
      while i < list.size
        value = list[i]
        if value.nil?
          text << " WHEN #{quoted} IS NULL"
        else
          text << " WHEN #{quoted} = ?"
          case value
          when Model then own << value.id
          else own << bind_for(name, value)
          end
        end
        text << " THEN #{i + 1}"
        i += 1
      end
      cut_terms__where(terms, binds) unless filter
      text << " ELSE #{list.size + 1}" unless filter
      append_order__order(text + " END ASC")
      @order_binds = Relation.joined_binds__copy(@order_binds, own)
      nil
    end

    def clear_order__order
      @order = ""
      @order_binds = NO_BINDS
      @order_joins = NO_TEXTS
      nil
    end

    def append_order__order(text)
      return nil if text == ""

      @order = @order == "" ? text : "#{@order}, #{text}"
      nil
    end

    # The terms of a list of arguments as one text, "" for none. The
    # associations they go by are added to @order_joins.
    def order_text__order(method, args)
      terms = Array.new(0) { "" }
      args.each { |arg| add_order_terms__order(method, terms, arg) }
      terms.join(", ")
    end

    def add_order_terms__order(method, terms, arg)
      case arg
      when nil then nil
      when SqlLiteral
        text = arg.text__literal
        check_exact_order(text)
        terms << text unless text.strip == ""
      when Hash then add_order_hash__order(method, terms, arg)
      when Array then arg.each { |each| add_order_terms__order(method, terms, each) }
      when String, Symbol then add_order_words__order(method, terms, Key.string_of(arg))
      else
        raise ArgumentError, "#{method} takes column names, a Hash of column => :asc or :desc, or Arel.sql(\"...\"), " \
                             "not #{arg.to_s.inspect}"
      end
      nil
    end

    def add_order_words__order(method, terms, order)
      stripped = order.strip
      return nil if stripped == ""

      # split drops trailing empty strings, so "title," needs this check; a
      # leading comma yields an empty first term the loop rejects itself.
      Relation.refuse_order__order(method, stripped) if stripped.end_with?(",")
      stripped.split(",").each do |fragment|
        sql = order_term__order(fragment)
        Relation.refuse_order__order(method, fragment.strip) if sql == ""
        check_exact_sql(method, fragment) if fragment.include?("(")
        terms << sql
      end
      nil
    end

    def self.refuse_order__order(method, term)
      raise ArgumentError, "#{method}: #{term.inspect} is not `column [ASC|DESC]` " \
                           "(mark raw SQL as such: #{method}(Arel.sql(\"...\")))"
    end

    # One term of an order String as SQL, "" for one it does not take.
    def order_term__order(term)
      words = term.split(" ")
      return "" if words.empty?

      sql = order_primary__order(words[0])
      return "" if sql == ""

      table = words[0].include?("(") ? "" : Relation.unquoted__order(words[0].split(".")[0].to_s)
      refer_to__rewrite(table) if words[0].include?(".") && table != "" && table != @table
      i = 1
      if i + 1 < words.size && words[i].upcase == "COLLATE"
        return "" unless Ident.column?(words[i + 1])

        sql += " COLLATE #{words[i + 1]}"
        i += 2
      end
      direction = ""
      if i < words.size && (words[i].upcase == "ASC" || words[i].upcase == "DESC")
        direction = " " + words[i].upcase
        i += 1
      end
      nulls = ""
      if i + 1 < words.size && words[i].upcase == "NULLS"
        nulls = words[i + 1].upcase
        return "" unless nulls == "FIRST" || nulls == "LAST"

        i += 2
      end
      return "" unless i == words.size
      return sql + direction if nulls == ""

      Cybertrain::DB::Dialect.relation_order_nulls(sql, direction, nulls == "FIRST")
    end

    # A column, or a function of one or none, quoted; "" for anything else.
    def order_primary__order(text)
      open = text.index("(")
      return order_column__order(text) if open.nil?

      name = text[0, open].to_s
      return "" unless Ident.column?(name) && text.end_with?(")")

      inner = text[open + 1, text.size - open - 2].to_s
      return "#{name}()" if inner == ""

      sql = order_primary__order(inner)
      sql == "" ? "" : "#{name}(#{sql})"
    end

    # `title`, `posts.title` or either with its names quoted, as SQL; "" for
    # anything else.
    def order_column__order(text)
      return "" if text.end_with?(".")

      parts = text.split(".").map { |part| Relation.unquoted__order(part) }
      return "" unless parts.size == 1 || parts.size == 2

      parts.each { |part| return "" unless Ident.column?(part) }
      if parts.size == 1
        name = column_name__alias(parts[0])
        # A name that select gives to what it works out.
        named = knows_columns__calc? && column_type(name) == :unknown
        return named ? Relation.quote_ident(name) : OWN + Relation.quote_ident(name)
      end

      Relation.order_table__order(@table, parts[0]) + Relation.quote_ident(parts[1])
    end

    # `table`.<dot> before a column; the mark for a relation's own.
    def self.order_table__order(own, table) = table == own ? OWN : "#{Relation.quote_ident(table)}."

    def self.unquoted__order(name)
      quote = name[0, 1].to_s
      return name unless name.size > 2 && (quote == "`" || quote == "\"") && name.end_with?(quote)

      name[1, name.size - 2].to_s
    end

    def add_order_hash__order(method, terms, hash)
      hash.each do |key, value|
        name = Key.string_of(key)
        case value
        when Hash
          table = order_joined__order(method, name)
          refer_to__rewrite(name) unless table == @table
          value.each do |column, direction|
            quoted = Relation.order_table__order(@table, table) + Relation.checked_column(method, column)
            terms << quoted + Relation.order_direction__order(method, column, direction)
          end
        else
          quoted = order_column__order(name)
          if quoted == ""
            raise ArgumentError, "#{method}: #{name.inspect} is not a column name (mark raw SQL as such: " \
                                 "#{method}(Arel.sql(\"... DESC\")))"
          end

          terms << quoted + Relation.order_direction__order(method, key, value)
        end
      end
      nil
    end

    # The table of `order(comments: { ... })`, by an association's name or
    # its own.
    def order_joined__order(method, name)
      table = association_table__where(name)
      table = name if table == ""
      raise ArgumentError, "#{method}: #{name.inspect} is not a table name" unless Ident.column?(table)
      unless table == @table && name != table
        check_joined_as__rewrite(name, @joins, @join_tables)
        @order_joins = @order_joins + [name] unless association_table__where(name) == ""
        return table
      end

      raise ArgumentError, "#{method}: #{name} is of the table #{table} itself, which a join cannot tell apart; " \
                           "join it with a JOIN clause String and use Arel.sql"
    end

    def self.order_direction__order(method, key, direction)
      word = Key.string_of(direction).upcase
      return " " + word if word == "ASC" || word == "DESC"

      raise ArgumentError, "#{method}: #{key.to_s.inspect} => #{direction.to_s.inspect} is not :asc or :desc"
    end

    # --- each record once -----------------------------------------------------

    # Whether eager_load's records come in several rows: a join that does
    # not go by the joined table's id may find more than one. (A has_one
    # too: nothing in the table keeps it to one row.)
    def repeats_records__order?
      return false unless @rows_joined

      i = 0
      while i < @joins.size
        table = @join_tables[i + 1]
        one = Relation.quote_ident(table) + "." +
              Relation.quote_ident(Relation.of_table__where(table).key_name__id) + " = "
        return true if table == "" || !Relation.join_condition__rewrite(@joins[i]).start_with?(one)

        i += 1
      end
      false
    end

    # Whether a SELECT of `columns` is one of records or their ids.
    def record_cells__order?(columns)
      id = OWN + Relation.quote_ident(key_name__id)
      columns == "#{OWN}*" || columns == id || columns == "#{id} AS v" || columns == record_columns_sql
    end

    # An order by the id alone, which a SELECT DISTINCT may have.
    def id_order__order?(order)
      id = OWN + Relation.quote_ident(key_name__id)
      order == id || order == "#{id} ASC" || order == "#{id} DESC"
    end

    # The SELECT of each record once, at the place of its first row in the
    # order, which may be by a joined table's columns: neither GROUP BY nor,
    # on MySQL, DISTINCT rows have those. The binds are the conditions' and
    # then the order's, as in every SELECT.
    def ranked_sql__order(columns, order)
      id = Relation.quote_ident(key_name__id)
      rows = "SELECT #{OWN}#{id} AS id, ROW_NUMBER() OVER cybertrain_order AS place#{from_sql__order} " \
             "WINDOW cybertrain_order AS (ORDER BY #{order})"
      "SELECT #{columns} FROM #{Relation.quote_ident(@table)} INNER JOIN (SELECT id, MIN(place) AS place FROM " \
        "(#{rows}) AS cybertrain_rows GROUP BY id) AS cybertrain_places ON cybertrain_places.id = #{OWN}#{id} " \
        "ORDER BY cybertrain_places.place"
    end

    # --- turning an order around --------------------------------------------

    # "title DESC, LOWER(a, b) NULLS LAST" -> "title ASC, LOWER(a, b) DESC
    # NULLS FIRST".
    def self.reversed__order(order)
      Relation.order_parts__order(order).map { |term| Relation.reversed_term__order(term) }.join(", ")
    end

    # The terms of an ORDER BY text: split at the commas outside
    # parentheses and quotes. A comment (as SqlBinds reads them) is a space.
    def self.order_parts__order(order)
      out = Array.new(0) { "" }
      n = order.bytesize
      depth = 0
      term = +""
      from = 0
      i = 0
      while i < n
        b = order.getbyte(i).to_i
        if b == 39 || b == 34 || b == 96 # ' " `
          i = SqlBinds.after_quote(order, i, b, n)
          next
        end
        past = SqlBinds.after_comment(order, i, n)
        if past > i
          term << order.byteslice(from, i - from).to_s << " "
          from = past
          i = past
          next
        end
        depth += 1 if b == 40
        depth -= 1 if b == 41
        if b == 44 && depth == 0
          term << order.byteslice(from, i - from).to_s
          out << term
          term = +""
          from = i + 1
        end
        i += 1
      end
      term << order.byteslice(from, n - from).to_s
      out << term
      out
    end

    def self.reversed_term__order(term)
      text = term.strip
      nulls = ""
      first = Relation.before_word__order(Relation.before_word__order(text, "FIRST"), "NULLS")
      last = Relation.before_word__order(Relation.before_word__order(text, "LAST"), "NULLS")
      if first != ""
        text = first
        nulls = " NULLS LAST"
      elsif last != ""
        text = last
        nulls = " NULLS FIRST"
      end
      bare = Relation.before_word__order(text, "DESC")
      return "#{bare} ASC#{nulls}" unless bare == ""

      bare = Relation.before_word__order(text, "ASC")
      "#{bare == "" ? text : bare} DESC#{nulls}"
    end

    # `text` without the word it ends in, "" when it ends in another.
    def self.before_word__order(text, word)
      at = text.size - word.size
      return "" unless at > 1 && text[at, word.size].to_s.upcase == word

      before = text[0, at].to_s
      bare = before.rstrip
      bare == before ? "" : bare
    end
  end
end
