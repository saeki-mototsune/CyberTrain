# Cybertrain::Relation, continued: what takes conditions and other parts of
# a chain back or joins two chains (rewhere, unscope, invert_where,
# excluding, merge, eager_load). Required at the end of
# cybertrain/relation.rb, as relation/aggregates.rb is.
module Cybertrain
  class Relation
    # --- conditions ---------------------------------------------------------

    # rewhere(title: "x"): the conditions given take the place of the
    # earlier ones on the same columns. SQL text is about no column, so it
    # is only added; nil takes every condition off.
    def set_rewhere__rewrite(cond, binds)
      return unscope_part__rewrite("where") if cond.nil?

      drop_preloaded
      first = @wheres.size
      given = @create_with
      @create_with = Cast.empty_hash
      begin
        add_conditions__where(cond, binds)
      rescue StandardError
        @create_with = given
        raise
      end
      fresh = @create_with
      @create_with = given
      columns = Array.new(0) { "" }
      i = first
      while i < @where_columns.size
        columns << @where_columns[i]
        i += 1
      end
      drop_terms__rewrite(columns, first)
      fresh.each { |k, v| @create_with[k] = v }
      nil
    end

    # Drops those of the first `count` terms that are about one of
    # `columns`, their binds and what build takes from them.
    def drop_terms__rewrite(columns, count)
      wheres = Array.new(0) { "" }
      names = Array.new(0) { "" }
      counts = Array.new(0) { 0 }
      binds = Cast.empty_binds
      at = 0
      i = 0
      while i < @wheres.size
        size = @where_bind_counts[i]
        name = @where_columns[i]
        if i < count && name != "" && columns.include?(name)
          @create_with.delete(name)
        else
          wheres << @wheres[i]
          names << name
          counts << size
          j = at
          while j < at + size
            binds << @binds[j]
            j += 1
          end
        end
        at += size
        i += 1
      end
      @wheres = wheres
      @binds = binds
      take_terms__where(names, counts)
    end

    # invert_where: the conditions so far, negated as a whole.
    def set_inverted__rewrite
      drop_preloaded
      @create_with = Cast.empty_hash unless @wheres.empty?
      fold_terms__where(0, "NOT (", " AND ", ")")
    end

    # excluding(record, [records], relation, id): every row but these. A
    # record that is not saved is no row.
    def add_excluding__rewrite(given)
      ids = Cast.empty_array
      relations = 0
      given.each do |one|
        case one
        when Relation
          check_excluded__rewrite(one.record_class_names__where, one.record_class_name)
          relations += 1
        when Array then one.each { |each| add_excluded__rewrite(ids, each) }
        else add_excluded__rewrite(ids, one)
        end
      end
      drop_preloaded
      column = OWN + Relation.quote_ident("id")
      given.each do |one|
        case one
        when Relation
          before = @binds.size
          sql = one.subquery_of__where("id", @table)
          Relation.append_binds(@binds, one.subquery_binds__where)
          add_term__where("NOT (#{column} IN (#{sql}))", "id", @binds.size - before)
        end
      end
      return nil if ids.empty? && relations > 0

      before = @binds.size
      sql = list_term__where(self, column, "id", ids)
      add_term__where("NOT (#{sql})", "id", @binds.size - before)
    end

    def add_excluded__rewrite(ids, one)
      case one
      when nil then nil
      when Model
        check_excluded__rewrite(one.model_names__sti, one.model_name)
        ids << one.id unless one.id == 0
      when Integer, String then ids << one
      else
        raise ArgumentError, "excluding takes records of #{record_class_name}, their ids or a relation, not " \
                             "#{one.to_s.inspect}"
      end
      nil
    end

    def check_excluded__rewrite(names, given)
      return nil if names.include?(record_class_name)

      raise ArgumentError, "excluding takes records of #{record_class_name}, their ids or a relation, not #{given}"
    end

    # --- unscope ------------------------------------------------------------

    UNSCOPED_PARTS = %w[where order limit offset select includes preload joins left_outer_joins left_joins lock having]

    # unscope(:order, :limit, where: :title): takes those parts of the chain
    # off, for `where:` the conditions on those columns (a bare name is the
    # column of any table, `"comments.title"` of that one, as in Rails).
    # Conditions written as SQL text stay.
    def set_unscope__rewrite(args)
      raise ArgumentError, "unscope: name what to take off" if args.empty?

      parts = Array.new(0) { "" }
      args.each do |arg|
        case arg
        when Hash
          arg.each do |key, value|
            unless Key.string_of(key) == "where"
              raise ArgumentError, "unscope: takes where: :column, not #{Key.string_of(key)}:"
            end

            case value
            when Array then value.each { |each| parts << Relation.unscoped_column__rewrite(each) }
            else parts << Relation.unscoped_column__rewrite(value)
            end
          end
        when Symbol, String
          name = Key.string_of(arg)
          unless UNSCOPED_PARTS.include?(name)
            raise ArgumentError, "unscope: #{name.inspect} is none of #{UNSCOPED_PARTS.join(", ")}"
          end

          parts << name
        else raise ArgumentError, "unscope takes the names of query methods, or where: :column"
        end
      end
      parts.each { |part| unscope_part__rewrite(part) }
      nil
    end

    # "where:title", what unscope_part__rewrite takes for a column.
    def self.unscoped_column__rewrite(value)
      case value
      when Symbol, String then "where:" + Key.string_of(value)
      else raise ArgumentError, "unscope: where: takes the names of columns"
      end
    end

    # One part taken off, and remembered: a merge of this relation into
    # another takes it off there too, as in Rails.
    def unscope_part__rewrite(part)
      drop_preloaded
      @unscoped_parts << part unless @unscoped_parts.include?(part)
      case part
      when "where"
        clear_terms__where
        @binds.clear
        @create_with = Cast.empty_hash
      when "order" then clear_order__order
      when "limit" then @limit = -1
      when "offset" then @offset = 0
      when "select"
        @select_columns.clear
        @select_names.clear
      when "includes", "preload"
        @includes.clear
        @include_paths.clear
      when "joins" then drop_joins__rewrite(false)
      when "left_outer_joins", "left_joins" then drop_joins__rewrite(true)
      when "lock" then @lock = ""
      when "having"
        @having = ""
        @having_binds.clear
      else unscope_column__rewrite(part[6, part.size - 6].to_s)
      end
      nil
    end

    def unscope_column__rewrite(name)
      columns = Array.new(0) { "" }
      columns << (name.start_with?(@table + ".") ? name[@table.size + 1, name.size].to_s : name)
      unless name.include?(".")
        @where_columns.each { |column| columns << column if column.end_with?("." + name) }
      end
      drop_terms__rewrite(columns, @wheres.size)
    end

    # Drops the outer joins of associations, or every other join. The first
    # of @join_tables is the relation's own, then there is one per join.
    def drop_joins__rewrite(outer)
      joins = Array.new(0) { "" }
      tables = Array.new(0) { "" }
      i = 0
      while i < @joins.size
        table = @join_tables[i + 1]
        unless (table != "" && @joins[i].start_with?(" LEFT OUTER JOIN ")) == outer
          joins << @joins[i]
          tables << table
        end
        i += 1
      end
      tables.unshift(@table) unless joins.empty?
      @rows_joined = false if joins.empty?
      take_joins(joins, tables)
    end

    # --- merge --------------------------------------------------------------

    # merge(relation), as Rails: its conditions take the place of this
    # relation's on the same columns, its limit, offset and lock win, its
    # select, joins, includes and order are added (a reorder replaces), and
    # what it unscoped goes. A relation of another model brings its
    # conditions, joins and order, written with its table's name. A Hash is
    # conditions.
    def add_merge__rewrite(other)
      case other
      when Hash then add_where(other)
      when Relation then other.give_merge__rewrite(self, @table)
      else raise ArgumentError, "merge takes a relation or a Hash of conditions"
      end
      nil
    end

    # Hands this relation's chain to `target`, a relation of `table`. All
    # that may be refused comes before the first change; the copies are for
    # a relation merged into itself.
    def give_merge__rewrite(target, table)
      same = table == @table
      unless same
        unless @select_names.empty?
          raise ArgumentError, "merge: the select of a relation of #{@table} is no column of #{table}"
        end
        unless @includes.empty?
          raise ArgumentError, "merge: a relation of #{@table} brings no includes to one of #{table}; " \
                               "write includes(association: ...) there"
        end
      end
      target.take_merged_joins__rewrite(@joins, @join_tables)
      own = same ? OWN : Relation.quote_ident(@table) + "."
      wheres = @wheres.map { |sql| sql.gsub(OWN, own) }
      columns = @where_columns.map { |name| same ? name : Relation.merged_column__rewrite(@table, table, name) }
      counts = @where_bind_counts.map { |n| n }
      binds = Cast.empty_binds
      Relation.append_binds(binds, @binds)
      given = Cast.empty_hash
      @create_with.each { |k, v| given[k] = v } if same
      order_binds = Cast.empty_binds
      Relation.append_binds(order_binds, @order_binds)
      order = @order.gsub(OWN, own)
      parts = @unscoped_parts.map { |part| part }
      parts.each { |part| target.unscope_part__rewrite(part) }
      target.take_merged_terms__rewrite(wheres, columns, counts, binds, given)
      target.take_merged_order__rewrite(order, order_binds, @reordered)
      target.take_merged_window__rewrite(@limit, @offset, @distinct, @none, @keyset_paged)
      target.take_merged_rest__rewrite(@having, @having_binds, @lock, @rows_joined)
      target.take_merged_loads__rewrite(@select_columns, @select_names, @includes, @include_paths) if same
      nil
    end

    # The column of a condition of `from` as a relation of `table` names it.
    def self.merged_column__rewrite(from, table, name)
      return name if name == ""
      return "#{from}.#{name}" unless name.include?(".")

      name.start_with?(table + ".") ? name[table.size + 1, name.size].to_s : name
    end

    # The joins of a merged relation, each once; another join of a table
    # already here raises, as in add_join.
    def take_merged_joins__rewrite(joins, tables)
      return nil if joins.empty?

      own = Array.new(0) { "" }
      own << @table
      @join_tables.each { |table| own << table }
      fresh = Array.new(0) { "" }
      names = Array.new(0) { "" }
      i = 0
      while i < joins.size
        unless @joins.include?(joins[i])
          Relation.refuse_join__rewrite(tables[i + 1]) if tables[i + 1] != "" && own.include?(tables[i + 1])
          fresh << joins[i]
          names << tables[i + 1]
        end
        i += 1
      end
      @join_tables << @table if @join_tables.empty?
      fresh.each { |join| @joins << join }
      names.each { |name| @join_tables << name }
      nil
    end

    def self.refuse_join__rewrite(table)
      raise ArgumentError, "joins: #{table} is already in the query (joining a table twice needs aliases, " \
                           "which are not supported; use a JOIN clause String)"
    end

    def take_merged_terms__rewrite(wheres, columns, counts, binds, given)
      drop_preloaded
      drop_terms__rewrite(columns, @wheres.size)
      Relation.append_binds(@binds, binds)
      i = 0
      while i < wheres.size
        add_term__where(wheres[i], columns[i], counts[i])
        i += 1
      end
      given.each { |k, v| @create_with[k] = v }
      nil
    end

    def take_merged_order__rewrite(order, binds, reordered)
      if reordered
        clear_order__order
        @reordered = true
      end
      append_order__order(order)
      Relation.append_binds(@order_binds, binds)
      nil
    end

    def take_merged_window__rewrite(limit, offset, distinct, none, paged)
      @limit = limit if limit >= 0
      @offset = offset if offset > 0
      @distinct = true if distinct
      @none = true if none
      @keyset_paged = true if paged
      nil
    end

    def take_merged_rest__rewrite(having, binds, lock, rows_joined)
      unless having == ""
        @having = @having == "" ? having : "#{@having} AND #{having}"
        Relation.append_binds(@having_binds, binds)
      end
      @lock = lock if @lock == ""
      @rows_joined = true if rows_joined
      nil
    end

    def take_merged_loads__rewrite(columns, names, includes, paths)
      columns.each { |c| @select_columns << c unless @select_columns.include?(c) }
      names.each { |c| @select_names << c unless @select_names.include?(c) }
      includes.each { |name| @includes << name unless @includes.include?(name) }
      paths.each { |path| @include_paths << path unless @include_paths.include?(path) }
      nil
    end

    # --- eager_load ---------------------------------------------------------

    # The joins of eager_load: a LEFT OUTER JOIN of each first-level
    # association whose table is not in the query yet. A record joined with
    # several children is still one record, so the record readers and count
    # take each row once from now on (@rows_joined).
    def add_eager_joins__rewrite(names)
      raise ArgumentError, "eager_load: name at least one association" if names.empty?

      drop_preloaded
      joins = @joins.size
      tables = @join_tables.size
      @join_tables << @table if @join_tables.empty?
      begin
        Relation.include_spec_paths(names).each do |path|
          next if path.include?(".")

          table = association_table__where(path)
          join_through(path, " LEFT OUTER JOIN ") if table == "" || !@join_tables.include?(table)
        end
      rescue StandardError
        cut_joins__rewrite(joins, tables)
        raise
      end
      @rows_joined = true
      nil
    end
  end
end
