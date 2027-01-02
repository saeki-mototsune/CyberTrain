# Cybertrain::Relation, continued: the relations of associations. One whose
# line has a scope (`has_many :latest, -> { order(id: :desc) }`): the scope is a
# method of the generated Relation of the model it leads to, called on a new
# relation; what that answers is then added to the keys of the owner, never
# run on them: an `or` in it would let other owners' records in. Only an
# `unscope` or a `rewhere` of the key takes it off, as in Rails. And a
# `through:`, which joins the tables on the way. Required at the end of
# cybertrain/relation.rb, as relation/aggregates.rb is.
module Cybertrain
  class Relation
    # Adds what the scope of an association answered, a relation of the same
    # model: its conditions stand beside the ones here, also on one column,
    # but for those that it unscoped, the owner's key too.
    # @api private
    def take_scope__assoc(scope)
      take_parts__assoc(scope)
      scope.give_scope__assoc(self)
      @scope_values = scope.equalities__rewrite
      @whole__assoc = !@association_owners.empty?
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
      target.take_merged_select__rewrite(@select_texts, @select_star)
      target.add_included__calc(@included)
      give_queries__rewrite(target, OWN)
      target.check_named_joins__rewrite
    end

    # What a scope unscoped goes from the conditions here, the owner's key.
    # A through takes its own scope first and that of the table next to the
    # owner last, the other way round than Rails: what the scopes taken
    # before unscoped goes from the next one, and the key is not here yet
    # (add_owner__assoc).
    def take_parts__assoc(scope)
      before = @unscoped_parts
      own = scope.unscoped_parts__assoc
      if @way_tables.empty?
        size = @wheres.size
        given = @create_with
        own.each { |part| unscope_part__rewrite(part) }
        # An owner without a key has no records.
        set_none if @wheres.size < size && (given.empty? || given.any? { |_k, v| v == 0 })
      else
        before.each { |part| scope.unscope_part__rewrite(part) }
        @unscoped_parts = before + own.reject { |part| before.include?(part) }
      end
      nil
    end

    # The conditions and the order that this scope unscoped.
    def unscoped_parts__assoc = @unscoped_parts.select { |part| part.start_with?("where") || part == "order" }

    # Whether a scope taken here unscoped the column of that table.
    def lifted__assoc?(table, column)
      ["where", "where:#{column}", "where:#{table}.#{column}"].any? { |part| @unscoped_parts.include?(part) }
    end

    # This association's records that have the owner's key, whatever its
    # scope unscoped: what includes loads, as in Rails.
    # @api private
    def add_lifted_keys__assoc
      keys = Cast.empty_hash
      @owner_keys.each { |k, v| keys[k] = v if lifted__assoc?(@table, k) }
      add_where(keys) unless keys.empty?
      nil
    end

    # What `<<` writes into a record: the owner's keys and the values of the
    # conditions chained since, but as in Rails none of the scope's, which
    # only a record built here has.
    # @api private
    def pushed_values__assoc
      return create_with_attrs if @scope_values.empty?

      create_with_attrs.reject { |k, v| @scope_values.key?(k) && @scope_values[k] == v && !@owner_keys.key?(k) }
    end

    # Refuses to load for several records at once a scope with a limit or an
    # offset, or a through whose own scope takes a condition off on its way.
    # @api private
    def check_preload__assoc(name)
      check_way_scope__assoc(name)
      unless @row_groups == ""
        raise ArgumentError, "includes: the scope of #{name} groups its rows, which one query for several records would " \
                             "do over all of them; read #{name} of each record"
      end
      return nil unless @limit >= 0 || @offset > 0

      raise ArgumentError, "includes: the scope of #{name} has a limit or an offset, which one query for several " \
                           "records would count over all of them; read #{name} of each record"
    end

    # @api private
    def check_way_scope__assoc(name)
      if @way_unscoped
        raise ArgumentError, "includes: the scope of #{name} unscopes a condition of the association it goes " \
                             "through, which Rails' includes keeps and its reader does not; read #{name} of each record"
      end
      nil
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
      @way_tables = @way_tables + [table]
      nil
    end

    # Refuses to join an association of the through's records whose table is
    # on its way.
    def check_way__assoc(path)
      return nil if @way_tables.empty?

      table = association_table__where(Relation.path_head(path))
      return nil unless @way_tables.include?(table)

      raise ArgumentError, "joins: #{table} is already in the query, joined by the through this relation reads: leave the " \
                           "join out, conditions and the order may name #{table}"
    end

    # Adds what the scope of an association on the way answered, a relation
    # of the table joined as `as`: as in Rails its conditions and its order,
    # not its limit.
    # @api private
    def take_step_scope__assoc(scope, as)
      before = scope.condition_sql
      take_parts__assoc(scope)
      @way_unscoped = true unless scope.condition_sql == before
      scope.give_step_scope__assoc(self, as)
    end

    def give_step_scope__assoc(target, as)
      unless @joins.empty? || as == @table
        raise ArgumentError, "through: a scope on the way joins other tables, and the way has #{@table} twice; " \
                             "write that condition in the query"
      end
      check_names_table__assoc unless as == @table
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

    # The way has this scope's table twice, and a condition that writes its
    # name would be about the other one: Rails' includes and its reader
    # answer other rows there.
    def check_names_table__assoc
      names = ["#{@table}.", "#{Relation.quote_ident(@table)}."]
      return nil if (@wheres + [@order]).none? { |sql| names.any? { |name| sql.include?(name) } }

      raise ArgumentError, "through: the way has #{@table} twice, and a scope on it names the table; write its " \
                           "columns alone (where(kind: ...), order(weight: :desc))"
    end

    # The condition that the way of a through starts at these owners: a
    # value, or an Array of them, of the first table's key; none when a
    # scope on the way unscoped that key and `kept` does not hold it, as
    # includes does.
    # @api private
    def add_owner__assoc(table, as, column, value, kept)
      waiting = false
      case value
      when 0 then waiting = !kept
      end
      @waiting_key = "#{as}.#{column}" if waiting
      if !kept && lifted__assoc?(as, column)
        case value
        when 0, Array then set_none
        end
        return nil
      end

      before = @binds.size
      sql = value_term__where(Relation.of_table__where(table), as, column, value)
      add_term__where(sql, "#{as}.#{column}", @binds.size - before)
    end

    # The rows of a through for several owners, each with the owner's key it
    # was reached by as cybertrain_owner: in the order of the scopes, then of
    # the keys of the tables `ways` (comma-separated, each with the name of its
    # key after a dot unless that is id) and the target's own.
    # @api private
    def owner_rows__assoc(as, column, ways)
      if @rows_joined
        raise ArgumentError, "includes: a scope of this through has an eager_load, which would load each record once " \
                             "for all owners; write joins or includes in the scope"
      end
      order = Array.new(0) { "" }
      order << @order unless @order == ""
      # Rows that are equal but for these are one under distinct.
      unless @distinct
        ways.split(",").each do |way|
          name, key = way.split(".")
          order << "#{Relation.quote_ident(name.to_s)}.#{Relation.quote_ident(key.nil? ? "id" : key)}"
        end
      end
      order << OWN + Relation.quote_ident(key_name__id)
      owner = "#{Relation.quote_ident(as)}.#{Relation.quote_ident(column)} AS cybertrain_owner"
      sql = select_sql("#{record_columns_sql}, #{owner}", order.join(", "), -1, 0)
      Relation.select_models(sql, binds, statement_name__sql("Load"))
    end

    # Whether the association at this path is loaded by eager_load, or by
    # includes beside one, for which Rails joins it too: each record of a
    # through is there once then. preload alone keeps the repeats.
    # @api private
    def eager_loaded__assoc?(path)
      @rows_joined && (@eager_parts.include?(path) || @included.include?(path))
    end

    # The last character of a path that nested_include_paths hands on and
    # that is eager_loaded__assoc?.
    ONCE = "\x02"

    # @api private
    def self.unmarked__assoc(path) = path.delete_suffix(ONCE)

    # Keeps the mark of such a path for this relation's own loads.
    # @api private
    def take_mark__assoc(path)
      return nil unless path.end_with?(ONCE)

      @rows_joined = true
      add_included__calc([Relation.unmarked__assoc(path)])
    end

    # --- joins of a through ---------------------------------------------------

    # Whether joins has the way of the through `name`.
    # @api private
    def self.way_joined__assoc?(joins, kind, name)
      joins.any? { |join| join.start_with?(kind) && join.include?(" ON /*#{name}*/ ") }
    end

    # Adds the way of the through `name`, joined apart: `way` its joins and
    # `passed` the table they start from and one for each. A table on the way
    # that the query has already gets an alias; the last, whose name the
    # conditions go by, cannot. As in Rails an INNER JOIN is shared with no
    # other association, so a comment names whose it is, and of LEFT OUTER
    # JOINs the first is, with one that joins the same. The last of two is
    # shared here when it finds one row by its id, which repeats nothing.
    # @api private
    def self.add_way__assoc(name, kind, joins, tables, way, passed)
      list = Array.new(0) { "" }
      way.each { |join| list << join }
      fresh = Array.new(0) { "" }
      names = Array.new(0) { "" }
      outer = kind == " LEFT OUTER JOIN "
      i = 0
      while i < list.size
        table = passed[i + 1]
        last = i == list.size - 1
        shared = outer && (i == 0 || (list.size == 2 && Relation.by_id__assoc?(list[i], table)))
        unless shared && Relation.joined__assoc?(joins, list[i])
          if tables.include?(table) || names.include?(table)
            # Of two throughs Rails shares some LEFT OUTER JOINs and repeats
            # others.
            throughs = joins.select { |join| join.start_with?(kind) && join.include?(" ON /*") }
            Relation.refuse_same__assoc(last ? joins : throughs, way[i], table) if last || outer
            Relation.refuse_join__rewrite(table) if last

            Relation.refuse_outer__assoc(name, joins, tables, table) unless outer
            as = Relation.free_name__assoc("#{table}_#{name.split("#").last}", tables + passed + names)
            list = Relation.renamed_joins__assoc(list, i, table, as)
            table = as
          end
          mark = " ON /*#{name}#{":#{table}" unless last}*/ "
          marked = list[i].include?(mark) || shared
          fresh << (marked ? list[i] : list[i].sub(" ON ", mark))
          names << table
        end
        i += 1
      end
      fresh.each { |join| joins << join }
      names.each { |table| tables << table }
      nil
    end

    # Whether the join finds the row of `table` by its id.
    def self.by_id__assoc?(join, table)
      name = Relation.quote_ident(table)
      Relation.condition_of__assoc(join).start_with?("#{name}.#{Relation.quote_ident(Relation.of_table__where(table).key_name__id)} = ")
    end

    # The ON of a join without the comments that name associations.
    def self.condition_of__assoc(join)
      on = join[join.index(" ON ").to_i + 4, join.size].to_s
      on = on[on.index("*/ ").to_i + 3, on.size].to_s while on.start_with?("/*")
      on
    end

    # The same association joined twice, by its own name and by a through or
    # as INNER and as LEFT OUTER JOIN: where Rails joins both, the rows of the
    # one repeat. Of the two kinds the LEFT OUTER JOIN is to go: without the
    # INNER one there would be more rows.
    def self.refuse_same__assoc(joins, join, table)
      head = " JOIN #{Relation.quote_ident(table)} ON "
      on = Relation.condition_of__assoc(join)
      same = joins.find { |other| other.include?(head) && Relation.condition_of__assoc(other) == on }
      return nil if same.nil?

      left = " LEFT OUTER JOIN "
      which = same.start_with?(left) == join.start_with?(left) ? "one of the two" : "the LEFT OUTER JOIN"
      raise ArgumentError, "joins: #{table} is already in the query, joined in the same way; leave #{which} out"
    end

    # Rails puts the INNER JOINs first: the through's join then has the
    # table's name, and the LEFT OUTER JOIN that is here already the alias.
    def self.refuse_outer__assoc(name, joins, tables, table)
      at = tables.index(table).to_i - 1
      return nil if at < 0 || !joins[at].start_with?(" LEFT OUTER JOIN ")

      raise ArgumentError, "joins: #{table} is already in the query by a LEFT OUTER JOIN, and is on the way of " \
                           "#{name}, whose join a condition on #{table} would mean; leave the LEFT OUTER JOIN out"
    end

    # A table that a through brought is no other association's: Rails joins it
    # again, and a condition on it is about the through's.
    def self.refuse_way__assoc(joins, table)
      way = joins.find { |join| join.include?(":#{table}*/ ") }
      return nil if way.nil?

      at = way.index("/*").to_i + 2
      through = way[at, way.index(":#{table}*/ ").to_i - at].to_s
      raise ArgumentError, "joins: #{table} is already in the query, on the way of #{through}: leave the join out, " \
                           "conditions may name #{table}"
    end

    def self.free_name__assoc(name, taken)
      return name unless taken.include?(name)

      n = 2
      n += 1 while taken.include?("#{name}_#{n}")
      "#{name}_#{n}"
    end

    # The joins of a way with the table of the one at `at` as `as`. A scope
    # that writes the table's name means the one the query has already.
    def self.renamed_joins__assoc(list, at, table, as)
      name = Relation.quote_ident(table)
      i = -1
      list.each do |join|
        i += 1
        scope = join[join.index(" AND ") || join.size, join.size].to_s
        next unless scope.include?(" #{table}.") || scope.include?("(#{table}.") || (i != at && scope.include?("#{name}."))

        raise ArgumentError, "joins: #{table} is already in the query, and a scope on the way of a through names it; " \
                             "join that one alone, or write its conditions in the query"
      end
      new_name = Relation.quote_ident(as)
      out = list.map { |join| join.gsub("#{name}.", "#{new_name}.") }
      head = " JOIN #{name} ON "
      out[at] = if out[at].include?(head)
                  out[at].sub(head, " JOIN #{name} AS #{new_name} ON ")
                else
                  out[at].sub(" AS #{name} ON ", " AS #{new_name} ON ")
                end
      out
    end

    # Puts the conditions of this scope, a through's own, on the last join of
    # its way.
    # @api private
    def scope_last_join__assoc(name, way)
      last = way[way.size - 1]
      at = last.index(" ON ").to_i + 4
      on = last[at, last.size].to_s
      if on.start_with?("/*") && unscoped_parts__assoc.any? { |part| part != "order" }
        raise ArgumentError, "joins: the scope of #{name} unscopes conditions of the scope of its source, which a join " \
                             "has already; write joins and where in the query"
      end
      way[way.size - 1] = last[0, at].to_s + joined_on__assoc(name, on)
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
