# Cybertrain::Relation, continued: the relations of associations. One whose
# line has a scope (`has_many :latest, -> { order(id: :desc) }`): the scope is a
# method of the generated Relation of the model it leads to, called on a new
# relation; what that answers is then added to the keys of the owner, never
# run on them: an `or` or an `unscope` in it would let other owners' records
# in. And a `through:`, which joins the tables on the way. Required at the
# end of cybertrain/relation.rb, as relation/aggregates.rb is.
module Cybertrain
  class Relation
    # Adds what the scope of an association answered, a relation of the same
    # model: its conditions stand beside the ones here, also on one column.
    # @api private
    def take_scope__assoc(scope)
      scope.give_scope__assoc(self)
      @scope_values = scope.equalities__rewrite
      nil
    end

    def give_scope__assoc(target)
      target.take_merged_joins__rewrite(@joins, @join_tables)
      target.append_terms__rewrite(@wheres, @where_columns, @where_bind_counts, @where_joins, @binds, @create_with)
      target.take_merged_order__rewrite(@order, @order_binds, @order_joins, @reordered)
      target.take_merged_window__rewrite(@limit, @offset, @offset_given, @distinct, @none, @keyset_paged)
      target.take_merged_rest__rewrite(@having, @having_binds, @lock)
      target.merge_eager__rewrite(@rows_joined, @eager_parts)
      target.take_merged_loads__rewrite(@select_columns, @select_names, @includes, @include_paths)
      target.add_included__calc(@included)
      target.check_named_joins__rewrite
    end

    # What `<<` writes into a record: the owner's keys and the values of the
    # conditions chained since, but as in Rails none of the scope's, which
    # only a record built here has.
    # @api private
    def pushed_values__assoc
      return create_with_attrs if @scope_values.empty?

      create_with_attrs.reject { |k, v| @scope_values.key?(k) && @scope_values[k] == v && !@owner_keys.key?(k) }
    end

    # Refuses to load a scope with a limit or an offset for several records
    # at once.
    # @api private
    def check_preload__assoc(name)
      return nil unless @limit >= 0 || @offset > 0

      raise ArgumentError, "includes: the scope of #{name} has a limit or an offset, which one query for several " \
                           "records would count over all of them; read #{name} of each record"
    end

    # The ON of a join that follows an association with this scope: `on` and
    # the scope's conditions, their values written in, since the binds of a
    # query are its WHERE's. As in Rails an order, a limit and distinct say
    # nothing there. The comment names the association: a time in the
    # condition is another one at each call, and the join still the same.
    # @api private
    def joined_on__assoc(name, on)
      unless @joins.empty?
        raise ArgumentError, "joins: the scope of #{name} joins other tables, which the ON of its own join cannot; " \
                             "write those joins and conditions in the query"
      end
      sql = condition_sql
      return on if sql == ""

      own = "#{Relation.quote_ident(@table)}."
      "/*#{name}*/ #{on} AND #{Model.literal_sql__sanitize(sql.gsub(OWN, own), @binds)}"
    end

    # --- through ------------------------------------------------------------

    # Joins a table on the way of a through, as `as` when the way has it
    # twice.
    # @api private
    def join_step__assoc(table, as, on)
      own_joins__copy
      name = Relation.quote_ident(as)
      name = "#{Relation.quote_ident(table)} AS #{name}" unless as == table
      @joins << " INNER JOIN #{name} ON #{on}"
      @join_tables << as
      nil
    end

    # Adds what the scope of an association on the way answered, a relation
    # of the table joined as `as`: as in Rails its conditions and its order,
    # not its limit.
    # @api private
    def take_step_scope__assoc(scope, as)
      scope.give_step_scope__assoc(self, as)
    end

    def give_step_scope__assoc(target, as)
      unless @joins.empty? || as == @table
        raise ArgumentError, "through: a scope on the way joins other tables, and the way has #{@table} twice; " \
                             "write that condition in the query"
      end
      own = "#{Relation.quote_ident(as)}."
      wheres = @wheres.map { |sql| sql.gsub(OWN, own) }
      columns = @where_columns.map { |name| name == "" || name.include?(".") ? name : "#{as}.#{name}" }
      target.take_merged_joins__rewrite(@joins, @join_tables)
      target.append_terms__rewrite(wheres, columns, @where_bind_counts, @where_joins.map { |_names| "" }, @binds,
                                   Cast.empty_hash)
      target.take_merged_order__rewrite(@order.gsub(OWN, own), @order_binds, NO_TEXTS, false)
      target.set_none if @none
      nil
    end

    # The condition that the way of a through starts at these owners: a
    # value, or an Array of them, of the first table's key.
    # @api private
    def add_owner__assoc(table, as, column, value)
      before = @binds.size
      sql = value_term__where(Relation.of_table__where(table), as, column, value)
      add_term__where(sql, "#{as}.#{column}", @binds.size - before)
    end

    # The rows of a through for several owners, each with the owner's key it
    # was reached by as cybertrain_owner: in the order of the scopes, then of
    # the ids of the tables `ways` (comma-separated) and the target's own.
    # @api private
    def owner_rows__assoc(as, column, ways)
      if @rows_joined
        raise ArgumentError, "includes: a scope of this through has an eager_load, which would load each record once " \
                             "for all owners; write joins or includes in the scope"
      end
      order = Array.new(0) { "" }
      order << @order unless @order == ""
      # Rows that are equal but for these are one under distinct.
      id = Relation.quote_ident("id")
      ways.split(",").each { |way| order << "#{Relation.quote_ident(way)}.#{id}" } unless @distinct
      order << OWN + id
      owner = "#{Relation.quote_ident(as)}.#{Relation.quote_ident(column)} AS cybertrain_owner"
      sql = select_sql("#{record_columns_sql}, #{owner}", order.join(", "), -1, 0)
      Relation.select_models(sql, binds, statement_name__sql("Load"))
    end

    # Whether eager_load loads the through `name`: as in Rails each record
    # once then.
    # @api private
    def eager_loaded__assoc?(name) = @eager_parts.include?(name)

    # Whether joins has the way of the through `name` with its scope.
    # @api private
    def self.scope_joined__assoc?(joins, kind, name)
      joins.any? { |join| join.start_with?(kind) && join.include?(" ON /*#{name}*/ ") }
    end

    # Puts the conditions of this scope, a through's own, on the last of
    # `joins`, that of its table; `before` is how many there were before the
    # way was joined.
    # @api private
    def scope_last_join__assoc(name, joins, before)
      on = Relation.last_join_on__assoc(@table, joins, before)
      Relation.replace_last_on__assoc(joins, joined_on__assoc(name, on))
    end

    # The same without a scope, and with `also`, a further condition.
    # @api private
    def self.name_last_join__assoc(name, table, joins, before, also = "")
      Relation.replace_last_on__assoc(joins, "/*#{name}*/ #{Relation.last_join_on__assoc(table, joins, before)}#{also}")
    end

    # The ON of the last of `joins`, that of `table`; one that was there
    # before is another association's.
    def self.last_join_on__assoc(table, joins, before)
      Relation.refuse_join__rewrite(table) if joins.size == before

      last = joins[joins.size - 1]
      last[last.index(" ON ").to_i + 4, last.size].to_s
    end

    def self.replace_last_on__assoc(joins, on)
      last = joins[joins.size - 1]
      joins[joins.size - 1] = last[0, last.index(" ON ").to_i + 4].to_s + on
      nil
    end

    # What this scope of a through says that a column of the middle table is
    # (`where(taggings: { active: true })`): the rows written there have it.
    # @api private
    def middle_values__assoc(table)
      out = Cast.empty_hash
      head = "#{table}."
      at = 0
      i = 0
      while i < @wheres.size
        column = @where_columns[i]
        if column.start_with?(head)
          name = column[head.size, column.size].to_s
          quoted = "#{Relation.quote_ident(table)}.#{Relation.quote_ident(name)}"
          out[name] = @binds[at] if @wheres[i] == "#{quoted} = ?"
          out[name] = nil if @wheres[i] == "#{quoted} IS NULL"
        end
        at += @where_bind_counts[i]
        i += 1
      end
      out
    end

    # The rows of the join table of a has_and_belongs_to_many that have
    # these values and, with `link`, one of the ids there. It has no model,
    # so its values are bound as given.
    # @api private
    def self.join_rows__assoc(table, values, link = "", ids = 0)
      rel = Relation.new(table)
      rel.add_where(values)
      unless link == ""
        named = Cast.empty_hash
        named[link] = ids
        rel.add_where(named)
      end
      rel
    end

    # Writes one: `values`, the id `link` and the time in `stamps`, the names
    # of its created_at and updated_at, comma-separated.
    # @api private
    def self.add_join_row__assoc(table, values, link, id, stamps)
      row = Cast.empty_hash
      values.each { |k, v| row[k] = v }
      row[link] = id
      now = Model.now_string
      stamps.split(",").each { |name| row[name] = now }
      binds = Cast.empty_binds
      row.each { |_k, v| binds << Cast.to_sql(v) }
      columns = row.keys.map { |name| Relation.quote_ident(name) }.join(", ")
      marks = Array.new(row.size) { "?" }.join(", ")
      Relation.execute_write("INSERT INTO #{Relation.quote_ident(table)} (#{columns}) VALUES (#{marks})", binds, "")
      nil
    end

    # Of a through whose records cannot be written: why, and whether build
    # is refused too.
    # @api private
    def association_readonly!(reason, nested)
      @readonly_reason = reason
      @readonly_nested = nested
      nil
    end

    # @api private
    def check_writable__assoc(build = false)
      return nil if @readonly_reason == "" || (build && !@readonly_nested)

      raise ArgumentError, @readonly_reason
    end

    # Whether joins has `clause`: the same text, or a join of the same
    # association with a scope (joined_on__assoc).
    def self.joined__assoc?(joins, clause)
      return true if joins.include?(clause)

      stop = clause.index("*/ ")
      return false if stop.nil? || !clause.include?(" ON /*")

      head = clause[0, stop + 3].to_s
      joins.any? { |join| join.start_with?(head) }
    end
  end
end
