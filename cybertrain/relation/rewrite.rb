# Cybertrain::Relation, continued: what takes conditions and other parts of
# a chain back or joins two chains (rewhere, unscope, invert_where,
# excluding, merge, eager_load). Required at the end of
# cybertrain/relation.rb, as relation/aggregates.rb is.
module Cybertrain
  class Relation
    # --- conditions ---------------------------------------------------------

    # rewhere(title: "x"): the conditions given take the place of the
    # earlier ones on the same columns. SQL text is about no column, so it
    # is only added; nil takes every condition off. What it is about is
    # unscoped, as in Rails: an association's scope may so leave the owner's
    # key.
    def set_rewhere__rewrite(cond, binds)
      return unscope_part__rewrite("where") if cond.nil?

      own_terms__copy
      first = @wheres.size
      given = @create_with
      @create_with = Cast.empty_hash
      add_conditions__where(cond, binds)
      fresh = @create_with
      @create_with = given
      columns = Array.new(0) { "" }
      i = first
      while i < @where_columns.size
        columns << @where_columns[i]
        i += 1
      end
      drop_terms__rewrite(columns, first)
      columns.each do |name|
        part = "where:#{"#{@table}." unless name.include?(".")}#{name}"
        @unscoped_parts = @unscoped_parts + [part] unless name == "" || @unscoped_parts.include?(part)
      end
      fresh.each { |k, v| @create_with[k] = v }
      nil
    end

    # Drops those of the first `count` terms that are about one of
    # `columns`, their binds and what build takes from them.
    def drop_terms__rewrite(columns, count)
      own_terms__copy
      wheres = Array.new(0) { "" }
      names = Array.new(0) { "" }
      counts = Array.new(0) { 0 }
      joins = Array.new(0) { "" }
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
          joins << @where_joins[i]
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
      @where_columns = names
      @where_bind_counts = counts
      @where_joins = joins
      nil
    end

    # invert_where: the conditions so far, negated as a whole.
    def set_inverted__rewrite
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
      column = OWN + Relation.quote_ident(key_name__id)
      own_terms__copy
      given.each do |one|
        case one
        when Relation
          before = @binds.size
          sql = one.subquery_of__where(one.key_name__id, @table)
          Relation.append_binds(@binds, one.subquery_binds__where)
          add_term__where("NOT (#{column} IN (#{sql}))", key_name__id, @binds.size - before)
        end
      end
      return nil if ids.empty? && relations > 0

      before = @binds.size
      sql = list_term__where(self, column, key_name__id, ids)
      add_term__where("NOT (#{sql})", key_name__id, @binds.size - before)
    end

    def add_excluded__rewrite(ids, one)
      case one
      when nil then nil
      when Model
        check_excluded__rewrite(one.model_names__sti, one.model_name)
        ids << one.id unless one.no_key__id?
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

    UNSCOPED_PARTS = %w[where order limit offset select includes preload eager_load joins left_outer_joins left_joins
                        lock having group from with]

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
      @unscoped_parts = @unscoped_parts + [part] unless @unscoped_parts.include?(part)
      case part
      when "where"
        clear_terms__where
        @binds = NO_BINDS
        @create_with = NO_VALUES
      when "order" then clear_order__order
      when "limit" then @limit = -1
      when "offset"
        @offset = 0
        @offset_given = false
      when "select"
        @select_columns = NO_TEXTS
        @select_names = NO_TEXTS
        @select_texts = NO_TEXTS
        @select_star = false
      when "includes"
        keep_loads__rewrite { |path| !@included.include?(path) }
        @included = NO_TEXTS
      when "preload" then keep_loads__rewrite { |path| @included.include?(path) || @eager_parts.include?(path) }
      when "eager_load" then drop_eager__rewrite
      when "joins" then drop_joins__rewrite("joins")
      when "left_outer_joins", "left_joins" then drop_joins__rewrite("left_outer_joins")
      when "lock" then @lock = ""
      when "having"
        @having = ""
        @having_binds = NO_BINDS
      when "group" then @row_groups = ""
      when "from"
        @source__sql = ""
        @source_name = ""
      when "with" then @with__sql = ""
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

    # What eager_load added: its joins, and the includes that were not there.
    def drop_eager__rewrite
      drop_joins__rewrite("eager_load")
      keep_loads__rewrite { |path| !@eager_parts.include?(path) }
      @eager_parts = NO_TEXTS
      @rows_joined = false
      nil
    end

    # Of the associations that are loaded with the records, those the block is
    # true for.
    def keep_loads__rewrite(&blk)
      @includes = @includes.select { |name| blk.call(name.to_s) }
      @include_paths = @include_paths.select { |path| blk.call(path) }
      nil
    end

    # Drops the joins that eager_load, left_outer_joins or joins (a JOIN
    # clause String's too) added. The first of @join_tables is the
    # relation's own, then there is one per join.
    def drop_joins__rewrite(method)
      joins = Array.new(0) { "" }
      tables = Array.new(0) { "" }
      i = 0
      while i < @joins.size
        table = @join_tables[i + 1]
        by = table != "" && @joins[i].start_with?(" LEFT OUTER JOIN ") ? "left_outer_joins" : "joins"
        by = "eager_load" if @eager_parts.include?(@joins[i])
        unless by == method
          joins << @joins[i]
          tables << table
        end
        i += 1
      end
      tables.unshift(@table) unless joins.empty?
      @joins = joins
      @join_tables = tables
      nil
    end

    # --- merge --------------------------------------------------------------

    # merge(relation), as Rails: its conditions take the place of this
    # relation's on the same columns, its limit and offset win, its lock is
    # taken when there is none here, its select, joins, includes and order
    # are added (a reorder replaces), and what it unscoped goes. A relation
    # of another model brings its conditions, joins and order, written with
    # its table's name.
    def add_merge__rewrite(other)
      case other
      when Relation then other.give_merge__rewrite(self, @table)
      when GroupedRelation then raise ArgumentError, "merge takes no grouped relation: merge first, then group"
      else raise ArgumentError, "merge takes a relation, or a Hash of the parts of a query"
      end
      nil
    end

    # A part of a merged Hash but for the includes, which the typed classes
    # check. Rails takes the names of its query's parts here, and a column's
    # is none of them.
    def set_part__rewrite(name, value)
      return nil if value.nil? && (name == "limit" || name == "offset")

      case name
      when "where" then add_conditions__where(value, Cast.empty_binds)
      when "order" then add_orders__order([value])
      when "limit" then set_limit(Relation.window_part__rewrite(name, value))
      when "offset" then set_offset(Relation.window_part__rewrite(name, value))
      when "select"
        RequestList.refuse_as_sql!(value, "merge(select: :title)")
        set_select(Relation.listed_part__rewrite(value))
      when "joins" then add_join_specs(Relation.listed_joins__rewrite(name, value), " INNER JOIN ")
      when "left_outer_joins"
        add_join_specs(Relation.listed_joins__rewrite(name, value), " LEFT OUTER JOIN ")
      when "unscope" then set_unscope__rewrite(Relation.listed_part__rewrite(value))
      when "lock" then set_lock(value)
      when "distinct"
        raise ArgumentError, "merge: distinct: takes true" unless value == true

        set_distinct
      else
        raise ArgumentError, "merge: #{name.inspect} is no part of a query (where, order, limit, offset, select, " \
                             "distinct, joins, left_outer_joins, includes, preload, eager_load, unscope, lock); " \
                             "for conditions write merge(where: { ... })"
      end
      nil
    end

    def self.window_part__rewrite(name, value)
      case value
      when Integer then value
      else raise ArgumentError, "merge: #{name}: takes an Integer"
      end
    end

    # listed_part__rewrite of joins, where a String is a JOIN clause as it is.
    def self.listed_joins__rewrite(name, value)
      RequestList.refuse_as_sql!(value, "merge(#{name}: :comments)", "association")
      listed_part__rewrite(value)
    end

    # An Array is the method's arguments, any other value its one. A part
    # that takes the texts in it for SQL refuses a list of the request first.
    def self.listed_part__rewrite(value)
      out = Cast.empty_array
      case value
      when Array then value.each { |each| out << each }
      else out << value
      end
      out
    end

    # Hands this relation's chain to `target`, a relation of `table` and a
    # copy that only the merge holds: one that raises changes nothing, and a
    # relation may be merged into itself.
    def give_merge__rewrite(target, table)
      same = table == @table
      unless same
        unless selected_nothing__where? && !@select_star
          raise ArgumentError, "merge: the select of a relation of #{@table} is no column of #{table}"
        end
        unless @includes.empty?
          raise ArgumentError, "merge: a relation of #{@table} brings no includes to one of #{table}; " \
                               "write includes(association: ...) there"
        end
      end
      # The associations of another model are not looked up in the target's.
      own = same ? OWN : "#{Relation.quote_ident(@table)}."
      wheres = @wheres.map { |sql| sql.gsub(OWN, own) }
      columns = @where_columns.map { |name| same ? name : Relation.merged_column__rewrite(@table, table, name) }
      joins = @where_joins.map { |names| same ? names : "" }
      order_joins = @order_joins.select { |_name| same }
      given = Cast.empty_hash
      @create_with.each { |k, v| given[k] = v } if same
      @unscoped_parts.each { |part| target.unscope_part__rewrite(part) }
      target.take_merged_joins__rewrite(@joins, @join_tables)
      target.take_merged_terms__rewrite(wheres, columns, @where_bind_counts, joins, @binds, given)
      target.take_merged_order__rewrite(@order.gsub(OWN, own), @order_binds, order_joins, @reordered)
      target.take_merged_window__rewrite(@limit, @offset, @offset_given, @distinct, @none, @keyset_paged)
      target.take_merged_rest__rewrite(@having, @having_binds, @lock)
      target.merge_eager__rewrite(@rows_joined, @eager_parts)
      target.take_merged_loads__rewrite(@select_columns, @select_names, @includes, @include_paths) if same
      target.take_merged_select__rewrite(@select_texts, @select_star) if same
      target.add_included__calc(@included) if same
      give_queries__rewrite(target, own)
      target.check_named_joins__rewrite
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

      # Of a join that both have, the other relation's.
      @eager_joined.each do |name|
        lift_referenced__rewrite(name) if tables.include?(association_table__where(name))
      end
      own = Array.new(0) { "" }
      own << @table
      @join_tables.each { |table| own << table }
      fresh = Array.new(0) { "" }
      names = Array.new(0) { "" }
      i = 0
      while i < joins.size
        unless Relation.joined__assoc?(@joins, joins[i])
          Relation.refuse_join__rewrite(tables[i + 1]) if tables[i + 1] != "" && own.include?(tables[i + 1])
          fresh << joins[i]
          names << tables[i + 1]
        end
        i += 1
      end
      own_joins__copy
      fresh.each { |join| @joins << join }
      names.each { |name| @join_tables << name }
      nil
    end

    def self.refuse_join__rewrite(table)
      raise ArgumentError, "joins: #{table} is already in the query (joining a table twice needs aliases, " \
                           "which are not supported; use a JOIN clause String)"
    end

    def take_merged_terms__rewrite(wheres, columns, counts, joins, binds, given)
      drop_terms__rewrite(columns, @wheres.size)
      append_terms__rewrite(wheres, columns, counts, joins, binds, given)
    end

    def append_terms__rewrite(wheres, columns, counts, joins, binds, given)
      own_terms__copy
      Relation.append_binds(@binds, binds)
      i = 0
      while i < wheres.size
        add_term__where(wheres[i], columns[i], counts[i])
        name_terms__where(@wheres.size - 1, joins[i])
        i += 1
      end
      given.each { |k, v| @create_with[k] = v }
      nil
    end

    def take_merged_order__rewrite(order, binds, joins, reordered)
      if reordered
        clear_order__order
        @reordered = true
      end
      append_order__order(order)
      @order_binds = Relation.joined_binds__copy(@order_binds, binds)
      @order_joins = @order_joins + joins
      nil
    end

    def take_merged_window__rewrite(limit, offset, offset_given, distinct, none, paged)
      @limit = limit if limit >= 0
      if offset_given
        @offset = offset
        @offset_given = true
      end
      @distinct = true if distinct
      @none = true if none
      @keyset_paged = true if paged
      nil
    end

    def take_merged_rest__rewrite(having, binds, lock)
      unless having == ""
        @having = @having == "" ? having : "#{@having} AND #{having}"
        @having_binds = Relation.joined_binds__copy(@having_binds, binds)
        settle_having__group
      end
      @lock = lock if @lock == ""
      nil
    end

    def merge_eager__rewrite(rows_joined, parts)
      @rows_joined = true if rows_joined
      @eager_parts = @eager_parts + parts.reject { |part| @eager_parts.include?(part) }
      nil
    end

    def take_merged_loads__rewrite(columns, names, includes, paths)
      @select_columns = @select_columns + columns.reject { |c| @select_columns.include?(c) }
      @select_names = @select_names + names.reject { |c| @select_names.include?(c) }
      @includes = @includes + includes.reject { |name| @includes.include?(name) }
      @include_paths = @include_paths + paths.reject { |path| @include_paths.include?(path) }
      nil
    end

    def take_merged_select__rewrite(texts, star)
      @select_texts = @select_texts + texts.reject { |text| @select_texts.include?(text) }
      @select_star = true if star
      nil
    end

    # --- eager_load ---------------------------------------------------------

    # The joins of eager_load: a LEFT OUTER JOIN of each first-level
    # association that is not joined yet. One whose table another
    # association's join has taken is only preloaded, and then no condition
    # and no order may go by it (check_joined_as__rewrite). A record joined
    # with several children is still one record, so the record readers and
    # count take each once from now on (@rows_joined).
    def add_eager_joins__rewrite(names)
      raise ArgumentError, "eager_load: name at least one association" if names.empty?

      own_joins__copy
      @eager_parts = @eager_parts.dup
      Relation.include_spec_paths(names).each do |path|
        first = !path.include?(".")
        add_eager_join__rewrite(path) if first
        known = first ? @includes.include?(path.to_sym) : @include_paths.include?(path)
        @eager_parts << path unless known || @eager_parts.include?(path)
        add_included__calc([path]) if known
      end
      check_named_joins__rewrite
      @rows_joined = true
      nil
    end

    def add_eager_join__rewrite(name)
      # A table does not join itself without an alias.
      return nil if association_table__where(name) == @table

      check_way__assoc(name)
      path = association_joins__rewrite(name)
      here = @joins.map { |join| Relation.join_condition__rewrite(join) }
      return nil if here.include?(Relation.join_condition__rewrite(path.join_fragments.last))
      return nil if @join_tables.include?(path.join_table_names.last)

      size = @joins.size
      join_through(name, " LEFT OUTER JOIN ")
      while size < @joins.size
        @eager_parts << @joins[size]
        size += 1
      end
      nil
    end

    # The LEFT OUTER JOINs that lead to the association `name`, of this
    # relation's table alone.
    def association_joins__rewrite(name)
      joins = @joins
      tables = @join_tables
      path = Relation.new(@table)
      path.own_joins__copy
      @joins = path.join_fragments
      @join_tables = path.join_table_names
      begin
        join_through(name, " LEFT OUTER JOIN ")
      rescue StandardError
        @joins = joins
        @join_tables = tables
        raise
      end
      @joins = joins
      @join_tables = tables
      path
    end

    # What a JOIN clause joins on, which tells one association's from
    # another's: "`users`.`id` = `comments`.`writer_id`". Of an association
    # with a scope, its name (joined_on__assoc).
    def self.join_condition__rewrite(join)
      at = join.index(" ON ")
      return join if at.nil?

      on = join[at + 4, join.size].to_s
      stop = on.start_with?("/*") ? on.index("*/") : nil
      stop.nil? ? on : on[0, stop + 2].to_s
    end

    # The associations that a condition or the order goes by.
    def named_joins__rewrite
      names = Array.new(0) { "" }
      @where_joins.each { |list| list.split(",").each { |name| names << name } }
      @order_joins.each { |name| names << name }
      names
    end

    def check_named_joins__rewrite
      named_joins__rewrite.each { |name| check_joined_as__rewrite(name, @joins, @join_tables) }
      nil
    end

    # `where(sponsor: { ... })` is a condition on the table users. When
    # another association (author) joined that table, it would silently be
    # one on the author.
    def check_joined_as__rewrite(name, joins, tables)
      table = association_table__where(name)
      return nil if name == table || !tables.include?(table)

      path = association_joins__rewrite(name).join_fragments
      on = Relation.join_condition__rewrite(path[path.size - 1])
      return nil if joins.any? { |join| Relation.join_condition__rewrite(join) == on }

      raise ArgumentError, "#{name}: the query joins #{table} for another association, and a table is joined only " \
                           "once (tables are not aliased; use a JOIN clause String)"
    end
  end
end
