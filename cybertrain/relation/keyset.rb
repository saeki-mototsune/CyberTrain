# Cybertrain::Relation, continued: keyset pagination (docs/design.md D196).
# Required at the end of cybertrain/relation.rb, as relation/aggregates.rb
# is; the private helpers it calls (select_sql's refuse_having, qualify)
# stay there.
require "cybertrain/keyset_cursor"

module Cybertrain
  class Relation
    # Narrows the relation to the `per` rows after the cursor `after` in its
    # own order and returns where that page ends. Unlike {#page} it skips no
    # rows, so with an index on the order the last page costs what the first
    # one does, and a row inserted or deleted between two pages neither
    # repeats nor hides another; it knows no page number, and only goes
    # forward.
    #
    # The order is the relation's: its own columns, each ascending or
    # descending (`order("created_at DESC")`), by id when it has none. `id`
    # is added as the last term, in the direction of the term before it, so
    # rows with equal values keep one order. NULL sorts before every value,
    # which the adapter asks for where the database would not
    # (`Dialect.relation_nulls_first`). Call it last, after where and
    # order; an earlier limit or offset is replaced.
    #
    # The page is read once here (the order columns and the id of per + 1
    # rows); `to_a` and `each` then load those rows, as typed records, by id.
    #
    # A cursor is {KeysetPage#next_cursor}: the id for an order by id alone,
    # else a URL-safe text holding the last row's order values. It is not
    # signed, so do not order by a column whose values the client may not
    # see.
    # @example
    #   @articles = Article.order("created_at DESC")
    #   @page = @articles.keyset_page(after: params[:after], per: 20)
    # @param after [String, Integer, nil] the cursor, usually `params[:after]`;
    #   nil or "" is the first page
    # @param per [Integer] rows per page, 1 to 1000 ({Page::MAX_PER})
    # @return [KeysetPage]
    # @raise [CursorInvalid] when `after` is not a cursor of this order
    #   (answered 400)
    # @raise [ArgumentError] when per is out of range, the order is not by
    #   the relation's own columns or is by a json, encrypted or binary one,
    #   or the relation is one page already
    # @api public
    def keyset_page(after: "", per: 50)
      drop_preloaded
      if per < 1 || per > Page::MAX_PER
        raise ArgumentError, "keyset_page: per must be from 1 to #{Page::MAX_PER} (got #{per})"
      end
      if @keyset_paged
        raise ArgumentError, "keyset_page: the relation is one page already; call it on a new relation, or on a dup " \
                             "taken before"
      end

      refuse_having
      refuse_rows__group("keyset_page")
      if @source__sql != "" || @with__sql != ""
        raise ArgumentError, "keyset_page: a relation with from or with has no pages"
      end

      terms = keyset_terms
      # The terms as SQL, but for the OWN marks what a cursor names its order by.
      order = terms.map { |t| t.order_sql_text }.join(", ")
      cursor = Relation.keyset_cursor_text(after)
      values = Cast.empty_binds
      unless cursor == ""
        values = KeysetCursor.load("#{@table} #{order}", terms.size, cursor, text_key__id?)
        check_keyset_values(terms, values)
      end

      found = keyset_rows(terms, order, values, per + 1)
      more = found.size > per
      ids = Cast.empty_array
      i = 0
      while i < found.size && i < per
        id = cell_key__id(found[i]["k#{terms.size - 1}"])
        # A join can repeat a row; the order ends in the id, so its copies
        # are neighbours.
        ids << id if ids.empty? || ids[ids.size - 1] != id
        i += 1
      end
      # By id, not by the condition again: a row inserted between the two
      # reads would push the last one out of the page, past the cursor.
      add_term__where(keyset_ids_term(ids), key_name__id, ids.size)
      @order = order
      @limit = per
      @offset = 0
      @offset_given = true
      @keyset_paged = true
      next_cursor = more ? KeysetCursor.dump("#{@table} #{order}", keyset_values(found[per - 1], terms.size)) : ""
      KeysetPage.new(per, cursor == "", next_cursor)
    end

    # `after:` as text, "" for none.
    def self.keyset_cursor_text(after)
      case after
      when nil then ""
      when Integer then after.to_s
      when String then after
      else raise ArgumentError, "keyset_page: after: takes a cursor String, an Integer id or nil"
      end
    end

    private

    # The relation's order as terms, the id last: what follows the id cannot
    # change the order, and neither can a column named again.
    def keyset_terms
      terms = Array.new(0) { KeysetTerm.new("", false, false) }
      names = Array.new(0) { "" }
      descending = false
      key = key_name__id
      quote = Relation.quote_ident(key)[0, 1].to_s
      @order.split(",").each do |fragment|
        words = fragment.strip.split(" ")
        # order marks each column (OWN); anything else came from order_sql or
        # names a function, a joined table or NULLS.
        own = words.size == 1 || (words.size == 2 && (words[1] == "ASC" || words[1] == "DESC"))
        own = false if own && !words[0].start_with?(OWN + quote)
        unless own
          raise ArgumentError, "keyset_page: the order must be the table's own columns " \
                               "(order(\"created_at DESC\")), not SQL"
        end

        name = words[0].delete(OWN + quote)
        next if names.include?(name) || names.include?(key)

        check_keyset_column(name)
        descending = words.size == 2 && words[1] == "DESC"
        names << name
        terms << KeysetTerm.new(name, descending, name == key)
      end
      terms << KeysetTerm.new(key, descending, true) unless names.include?(key)
      terms
    end

    def check_keyset_column(name)
      check_not_json("keyset_page: order by", name)
      check_not_encrypted("keyset_page: order by", name)
      return nil unless binary_column?(name)

      raise ArgumentError, "keyset_page: order by on a binary column (#{name}) is not supported"
    end

    # A forged value MySQL would refuse to compare is a bad cursor, not a
    # DB::Error.
    def check_keyset_values(terms, values)
      i = 0
      while i < terms.size
        type = i < terms.size - 1 || text_key__id? ? column_type(terms[i].keyset_column) : :integer
        KeysetCursor.invalid! unless Cybertrain::DB::Dialect.relation_cursor_value?(type, values[i])
        i += 1
      end
      nil
    end

    # The order values of a row keyset_rows read.
    def keyset_values(row, count)
      out = Cast.empty_binds
      i = 0
      while i < count
        out << row["k#{i}"]
        i += 1
      end
      out
    end

    def keyset_ids_term(ids)
      return "1 = 0" if ids.empty?

      own_terms__copy
      ids.each { |id| @binds << id }
      "#{OWN}#{Relation.quote_ident(key_name__id)} IN (#{ids.map { "?" }.join(", ")})"
    end

    # Up to `limit` rows after `values` (all of them when empty), each as
    # its order cells k0, k1, ....
    #
    # The condition starts with a bound on the first column alone, so that
    # an index on it is entered at the cursor: neither database seeks by the
    # OR behind it, and `c <= ? OR c IS NULL` would lose the seek too. So
    # the rows on the other side of the NULL boundary of the first column
    # are a second read, made only when the first one ends the list.
    def keyset_rows(terms, order, values, limit)
      return keyset_select(terms, order, "", values, limit) if values.empty?

      binds = Cast.empty_binds
      return keyset_select(terms, order, keyset_beyond(terms, values, 0, binds), binds, limit) if terms.size == 1

      column = terms[0].quoted_column
      descending = terms[0].descending?
      first = values[0]
      if first.nil?
        clause = "#{column} IS NULL AND #{keyset_beyond(terms, values, 1, binds)}"
        rest = descending ? "" : "#{column} IS NOT NULL"
      else
        op = descending ? "<" : ">"
        binds << first
        binds << first
        binds << first
        clause = "#{column} #{op}= ? AND (#{column} #{op} ? OR (#{column} = ? AND " \
                 "#{keyset_beyond(terms, values, 1, binds)}))"
        rest = descending ? "#{column} IS NULL" : ""
      end
      found = keyset_select(terms, order, clause, binds, limit)
      return found if rest == "" || found.size >= limit

      keyset_select(terms, order, rest, Cast.empty_binds, limit - found.size).each { |row| found << row }
      found
    end

    # The condition "after `values`" over the terms from `from` on, its
    # binds onto `binds`: `(a > ? OR (a = ? AND id > ?))`, with IS NULL for a
    # NULL value and for the NULLs that end a descending column.
    def keyset_beyond(terms, values, from, binds)
      text = +""
      closing = +""
      i = from
      while i < terms.size - 1
        column = terms[i].quoted_column
        value = values[i]
        if value.nil?
          text << (terms[i].descending? ? "((" : "(#{column} IS NOT NULL OR (")
          text << column << " IS NULL AND "
        else
          text << "(" << column << (terms[i].descending? ? " < ? OR #{column} IS NULL OR (" : " > ? OR (")
          text << column << " = ? AND "
          binds << value
          binds << value
        end
        closing << "))"
        i += 1
      end
      text << terms[i].quoted_column << (terms[i].descending? ? " < ?" : " > ?")
      binds << values[i]
      text + closing
    end

    def keyset_select(terms, order, clause, clause_binds, limit)
      columns = Array.new(0) { "" }
      terms.each { |t| columns << "#{t.quoted_column} AS k#{columns.size}" }
      where = condition_sql
      where = where == "" || clause == "" ? where + clause : "(#{where}) AND #{clause}"
      sql = +"#{@distinct || repeats_records__order? ? "SELECT DISTINCT" : "SELECT"} #{columns.join(", ")} FROM #{Relation.quote_ident(@table)}"
      sql << @joins.join("")
      sql << " WHERE " << where unless where == ""
      sql << " ORDER BY " << order << " LIMIT " << limit.to_s
      binds = Cast.empty_binds
      Relation.append_binds(binds, @binds)
      Relation.append_binds(binds, clause_binds)
      locked_cells__sql(qualify(sql), binds, statement_name__sql("Pluck"))
    end
  end
end
