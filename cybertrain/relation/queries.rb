# Cybertrain::Relation, continued: the query methods of Rails that few
# applications write (docs/design.md D297): a record for each group, `from`,
# `with`, create_with, references, reselect, except and only, and the async_
# calculations. Required at the end of cybertrain/relation.rb, as
# relation/aggregates.rb is; a method that no application calls is not
# compiled.
module Cybertrain
  class Relation
    # --- a record for each group --------------------------------------------

    # `group` of a chain that reads records or columns, and no calculation:
    # gen writes group_rows__sql in its place (Gen::QueryRewrite). What having
    # binds is written in as literals, so that @binds stays the conditions'.
    def add_row_groups__group(given)
      list = Array.new(0) { "" }
      list << @row_groups unless @row_groups == ""
      Relation.names__calc("group", given).each do |name|
        sql = row_group__group(name)
        list << sql unless list.include?(sql)
      end
      @row_groups = list.join(", ")
      settle_having__group
    end

    def row_group__group(given)
      case given
      when Symbol, String
        key = association_key__where(Key.string_of(given))
        given = key unless key == ""
      end
      column = column__calc("group", given)
      column.check__calc("group")
      column.sql__calc
    end

    def settle_having__group
      return nil if @row_groups == "" || @having_binds.empty?

      @having = Model.written_binds__sanitize(@having, @having_binds)
      @having_binds = NO_BINDS
      nil
    end

    # Raises for what Rails answers with a Hash of the groups.
    def refuse_rows__group(method)
      return nil if @row_groups == ""

      raise ArgumentError, "#{method} on a relation whose group reads records is not supported: write " \
                           "group(...).#{method} in one chain for a Hash of the groups, or to_a.size for how many " \
                           "there are"
    end

    # What a SELECT that only asks for rows selects: having may name what the
    # select list works out.
    def probe__group(columns) = @row_groups == "" || @having == "" ? columns : record_columns_sql

    # --- from and with --------------------------------------------------------

    # What `from` was given, in place of the table.
    def set_source__sql(source, name)
      raise ArgumentError, "from takes SQL or a relation, and the name of that" if source.nil?

      case source
      when Relation
        as = name.nil? ? "subquery" : Key.string_of(name)
        raise ArgumentError, "from: #{as.inspect} is not a table name" unless Ident.column?(as)

        @source__sql = "(#{source.written_sql__sql}) #{Relation.quote_ident(as)}"
        @source_name = as
      when GroupedRelation then raise ArgumentError, "from takes no grouped relation: give it a select"
      else
        RequestList.refuse_as_sql!(source, "from(\"posts\")")
        @source__sql = source.to_s
        @source_name = ""
      end
      nil
    end

    # This query, its values written in, with only the columns that select
    # was given.
    # @api private
    def written_sql__sql = Model.written_binds__sanitize(asked_sql__sql, binds)

    # `WITH name AS (...)` before the SELECT: a relation, `Arel.sql`, or an
    # Array of them for UNION ALL.
    def add_with__sql(queries, recursive)
      raise ArgumentError, "with takes names and their queries: with(recent: Post.recent)" if queries.empty?

      list = Array.new(0) { "" }
      queries.each do |key, value|
        name = Key.string_of(key)
        raise ArgumentError, "with: #{name.inspect} is not a table name" unless Ident.column?(name)

        parts = Array.new(0) { "" }
        case value
        when Array then value.each { |one| parts << Relation.query_text__sql(name, one) }
        else parts << Relation.query_text__sql(name, value)
        end
        list << "#{Relation.quote_ident(name)} AS (#{parts.join(" UNION ALL ")})"
      end
      before = @with__sql.delete_prefix("WITH ").delete_prefix("RECURSIVE ").strip
      list.unshift(before) unless before == ""
      recursive = true if @with__sql.start_with?("WITH RECURSIVE ")
      @with__sql = "WITH #{"RECURSIVE " if recursive}#{list.join(", ")} "
      nil
    end

    def self.query_text__sql(name, value)
      case value
      when Relation then value.written_sql__sql
      when SqlLiteral then value.text__literal
      else raise ArgumentError, "with: #{name} takes a relation, Arel.sql(\"SELECT ...\") or an Array of them"
      end
    end

    # --- create_with and references -------------------------------------------

    # What a record that the relation makes starts with, beside the
    # conditions; nil takes it all off.
    def set_created_with__sql(attrs)
      return @created_with = NO_VALUES if attrs.nil?

      given = Cast.empty_hash
      @created_with.each { |k, v| given[k] = v }
      PermittedParams.assignable(attrs).each { |k, v| given[Key.string_of(k)] = v }
      @created_with = given
      nil
    end

    # A condition, an order or `references` names an association or a table.
    def refer_to__rewrite(name)
      @referenced = @referenced + [name] unless @referenced.include?(name)
      join_referenced__rewrite
    end

    # Joins what `includes` and one of those both name, as eager_load does.
    def join_referenced__rewrite
      return nil if @included.empty? || @referenced.empty?

      names = Array.new(0) { "" }
      @included.each do |path|
        next if path.include?(".") || (@rows_joined && @eager_joined.include?(path))

        names << path if @referenced.include?(path) || @referenced.include?(association_table__where(path))
      end
      return nil if names.empty?

      @eager_joined = @eager_joined + names
      add_eager_joins__rewrite(names)
    end

    # Takes back the join that join_referenced__rewrite made of the
    # association `name`: the query joins it itself now, maybe as an INNER
    # JOIN. The records still come once each.
    def lift_referenced__rewrite(name)
      return nil unless @eager_joined.include?(name)

      table = association_table__where(name)
      at = @join_tables.index(table)
      return nil if at.nil? || at == 0 || !@eager_parts.include?(@joins[at - 1])

      fragment = @joins[at - 1]
      @joins = @joins.reject { |join| join == fragment }
      tables = Array.new(0) { "" }
      i = -1
      @join_tables.each do |one|
        i += 1
        tables << one unless i == at
      end
      @join_tables = tables
      @eager_parts = @eager_parts.reject { |part| part == fragment }
      nil
    end

    # The parts of this file that a merge, or the scope of an association,
    # brings along.
    def give_queries__rewrite(target, own)
      same = own == OWN
      target.take_groups__rewrite(@row_groups.gsub(OWN, own))
      target.take_queries__rewrite(@source__sql, @source_name, @with__sql, @created_with) if same
      @referenced.each { |name| target.refer_to__rewrite(name) } if same
      nil
    end

    def take_groups__rewrite(groups)
      unless groups == "" || groups == @row_groups
        @row_groups = @row_groups == "" ? groups : "#{@row_groups}, #{groups}"
      end
      settle_having__group
    end

    def take_queries__rewrite(source, name, with, created)
      unless source == ""
        @source__sql = source
        @source_name = name
      end
      @with__sql = with unless with == ""
      set_created_with__sql(created) unless created.empty?
      nil
    end

    # --- except and only ------------------------------------------------------

    # What except and only may name beside UNSCOPED_PARTS.
    MORE_PARTS = %w[distinct create_with references].freeze

    # Takes parts of the query off, for this relation alone: a merge into
    # another takes nothing off there, which unscope's does.
    def set_except__rewrite(names)
      kept = @unscoped_parts
      names.each do |given|
        name = Key.string_of(given)
        case name
        when "distinct" then @distinct = false
        when "create_with" then @created_with = NO_VALUES
        when "references" then @referenced = NO_TEXTS
        else
          unless UNSCOPED_PARTS.include?(name)
            raise ArgumentError, "except: #{name.inspect} is none of #{(UNSCOPED_PARTS + MORE_PARTS).join(", ")}"
          end

          unscope_part__rewrite(name)
        end
      end
      @unscoped_parts = kept
      nil
    end

    def set_only__rewrite(names)
      kept = names.map { |name| Key.string_of(name) }
      all = UNSCOPED_PARTS + MORE_PARTS
      kept.each do |name|
        raise ArgumentError, "only: #{name.inspect} is none of #{all.join(", ")}" unless all.include?(name)
      end
      kept << "left_outer_joins" if kept.include?("left_joins")
      kept << "left_joins" if kept.include?("left_outer_joins")
      set_except__rewrite(all.reject { |name| kept.include?(name) })
    end
  end

  # What `async_count` and its kin answer. The query has run by then: there
  # is no second thread for it, so `value` never waits.
  # @example
  #   @pending = Report.unresolved.async_count
  #   @pending.value  # => 3
  # @api public
  class AsyncValue
    def initialize(value)
      @value = value
    end

    # @return [Object] what the calculation without `async_` answers
    # @api public
    def value = @value
    # @return [Boolean]
    # @api public
    def pending? = false
    # @return [Cybertrain::AsyncValue] of what the block makes of the value
    # @api public
    def then(&blk) = AsyncValue.new(blk.call(@value))
  end

  class GroupedRelation
    def async_count(column = nil) = AsyncValue.new(count(column))
    def async_sum(column = nil) = AsyncValue.new(sum(column))
    def async_minimum(column) = AsyncValue.new(minimum(column))
    def async_maximum(column) = AsyncValue.new(maximum(column))
    def async_average(column) = AsyncValue.new(average(column))
  end

  # `find_each` without a block.
  # @api public
  class RecordWalk
    def initialize(relation, size, start, finish, order)
      @relation = relation
      @size = size
      @start = start
      @finish = finish
      @order = order
    end

    # Yields each record, a batch loaded at a time.
    # @api public
    def each(&blk) = @relation.find_each(batch_size: @size, start: @start, finish: @finish, order: @order, &blk)

    # {#each} with the number of the record, from `offset`.
    # @api public
    def with_index(offset = 0, &blk)
      at = offset
      each do |record|
        blk.call(record, at)
        at += 1
      end
      nil
    end

    # @api public
    def each_with_index(&blk) = with_index(0, &blk)

    # What the block answers for each record.
    # @return [Array]
    # @api public
    def map(&blk)
      out = Cast.empty_array
      each { |record| out << blk.call(record) }
      out
    end
  end

  # `find_in_batches` without a block: {RecordWalk}, a batch at a time.
  # @api public
  class BatchWalk
    def initialize(relation, size, start, finish, order)
      @relation = relation
      @size = size
      @start = start
      @finish = finish
      @order = order
    end

    # Yields each batch, an Array of records.
    # @api public
    def each(&blk) = @relation.find_in_batches(batch_size: @size, start: @start, finish: @finish, order: @order, &blk)

    # {#each} with the number of the batch, from `offset`.
    # @api public
    def with_index(offset = 0, &blk)
      at = offset
      each do |batch|
        blk.call(batch, at)
        at += 1
      end
      nil
    end

    # @api public
    def each_with_index(&blk) = with_index(0, &blk)

    # What the block answers for each batch.
    # @return [Array]
    # @api public
    def map(&blk)
      out = Cast.empty_array
      each { |batch| out << blk.call(batch) }
      out
    end
  end

  module TypedRelation
    # A new record with what the conditions say: {#build}.
    def new(attrs = {}, &blk) = build(attrs, &blk)

    # `group` where the chain reads records (Relation#add_row_groups__group).
    # @api private
    def group_rows__sql(*columns) = (rel = chained__copy; rel.add_row_groups__group(columns); rel)

    # `from("posts AS recent")`, `from(Post.ranked, :posts)`: SQL of your own,
    # or a relation under a name, in place of the table.
    def from(source, name = nil) = (rel = chained__copy; rel.set_source__sql(source, name); rel)

    # `with(recent: Post.where(...)).from("recent")`: queries that this one
    # may name.
    def with(**queries) = (rel = chained__copy; rel.add_with__sql(queries, false); rel)
    def with_recursive(**queries) = (rel = chained__copy; rel.add_with__sql(queries, true); rel)

    # `create_with(state: "new").find_or_create_by(name: name)`: what only a
    # record that is made has.
    def create_with(attrs) = (rel = chained__copy; rel.set_created_with__sql(attrs); rel)

    # Another select in place of the one there is.
    def reselect(*names)
      rel = chained__copy
      rel.unscope_part__rewrite("select")
      rel.set_select(names)
      rel
    end

    # The query without those of its parts, or with them alone.
    def except(*names) = (rel = chained__copy; rel.set_except__rewrite(names); rel)
    def only(*names) = (rel = chained__copy; rel.set_only__rewrite(names); rel)

    def async_count(column = nil) = AsyncValue.new(count(column))
    def async_sum(column = nil) = AsyncValue.new(sum(column))
    def async_minimum(column) = AsyncValue.new(minimum(column))
    def async_maximum(column) = AsyncValue.new(maximum(column))
    def async_average(column) = AsyncValue.new(average(column))
    def async_pluck(*columns) = AsyncValue.new(pluck(*columns))
    def async_pick(*columns) = AsyncValue.new(pick(*columns))
    def async_ids = AsyncValue.new(ids)
  end

  # The same for the model class.
  module RelationDelegation
    def from(...) = all.from(...)
    def with(...) = all.with(...)
    def with_recursive(...) = all.with_recursive(...)
    def create_with(...) = all.create_with(...)
    def reselect(...) = all.reselect(...)
    def except(...) = all.except(...)
    def only(...) = all.only(...)
    def group_rows__sql(...) = all.group_rows__sql(...)
    def async_count(...) = all.async_count(...)
    def async_sum(...) = all.async_sum(...)
    def async_minimum(...) = all.async_minimum(...)
    def async_maximum(...) = all.async_maximum(...)
    def async_average(...) = all.async_average(...)
    def async_pluck(...) = all.async_pluck(...)
    def async_pick(...) = all.async_pick(...)
    def async_ids(...) = all.async_ids(...)
  end
end
