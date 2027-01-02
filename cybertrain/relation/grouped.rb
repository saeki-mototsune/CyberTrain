# Cybertrain::Relation, continued: group and what it answers, having's
# conditions, and the grouped SELECT. Required at the end of
# cybertrain/relation.rb, after relation/calculations.rb.
module Cybertrain
  # What {Relation#group} answers: a relation whose calculations are Hashes,
  # one value for each group.
  #
  #     Post.group(:kind).count                        # => {"news" => 3, nil => 1}
  #     Post.group(:kind, :draft).maximum(:views)      # => {["news", false] => 10}
  #     Comment.group(:post).count                     # => {#<Post ...> => 2}
  #     Post.group(:kind).having("COUNT(*) > ?", 1).order(count_all: :desc).limit(3).count
  #
  # A key is what the attribute's reader answers, for a belongs_to the
  # record. An order may go by the group's columns or by the value, which is
  # `count_all`, `sum_views`, `maximum_created_at`. `limit` and `offset` cut
  # the groups. A class of its own and not a Relation, so that `count` of a
  # relation stays an Integer; a scope of the model goes before `group`.
  # @api public
  class GroupedRelation
    # @api private
    def initialize(relation, columns)
      @relation = relation
      @columns = columns
    end

    # --- calculations ---------------------------------------------------------

    # How many rows each group has; of a column, how many values that are
    # not NULL.
    # @param column [Symbol, String, SqlLiteral, nil]
    # @return [Hash{Object => Integer}]
    # @api public
    def count(column = nil, &blk)
      GroupedRelation.refuse__calc("count with a block") unless blk.nil?

      @relation.grouped__calc("count", column, @columns)
    end

    # How many rows each group has, whatever select named.
    # @return [Hash{Object => Integer}]
    # @api public
    def size = count(:all)

    # The sum of `column` in each group ({Relation#sum}).
    # @param column [Symbol, String, SqlLiteral]
    # @return [Hash{Object => Object}]
    # @api public
    def sum(column = nil, &blk)
      GroupedRelation.refuse__calc("sum with a block") unless blk.nil?

      @relation.grouped__calc("sum", column, @columns)
    end

    # The smallest value of `column` in each group ({Relation#minimum}).
    # @param column [Symbol, String, SqlLiteral]
    # @return [Hash{Object => Object}]
    # @api public
    def minimum(column) = @relation.grouped__calc("minimum", column, @columns)

    # The largest value of `column` in each group ({Relation#maximum}).
    # @param column [Symbol, String, SqlLiteral]
    # @return [Hash{Object => Object}]
    # @api public
    def maximum(column) = @relation.grouped__calc("maximum", column, @columns)

    # The mean of `column` in each group, a Float.
    # @param column [Symbol, String, SqlLiteral]
    # @return [Hash{Object => Object}]
    # @api public
    def average(column) = @relation.grouped__calc("average", column, @columns)

    # The calculation of that name ({Relation#calculate}).
    # @param operation [Symbol, String]
    # @param column [Symbol, String, SqlLiteral, nil]
    # @return [Hash{Object => Object}]
    # @api public
    def calculate(operation, column = nil)
      @relation.grouped__calc(Relation.operation__calc(operation), column, @columns)
    end

    # --- chain methods ----------------------------------------------------------
    # Relation's, on a copy of the relation: each answers a new
    # GroupedRelation (docs/design.md D72).

    def where(cond = nil, *binds) = changed__calc { |rel| rel.add_conditions__where(cond, binds) }
    def not(cond, *binds) = changed__calc { |rel| rel.add_conditions_not__where(cond, binds) }
    def rewhere(cond, *binds) = changed__calc { |rel| rel.set_rewhere__rewrite(cond, binds) }
    def having(cond = nil, *binds) = changed__calc { |rel| rel.add_having__calc(cond, binds) }
    def order(*args) = changed__calc { |rel| rel.add_orders__order(args) }
    def reorder(*args) = changed__calc { |rel| rel.set_reorder__order(args) }
    def in_order_of(column, values, filter: true)
      changed__calc { |rel| rel.set_in_order_of__order(column, values, filter) }
    end
    def reverse_order = changed__calc { |rel| rel.set_reversed__order }
    def unscope(*args) = changed__calc { |rel| rel.set_unscope__rewrite(args) }
    def limit(count) = changed__calc { |rel| rel.set_limit(count) }
    def offset(count) = changed__calc { |rel| rel.set_offset(count) }
    def distinct = changed__calc { |rel| rel.set_distinct }
    def none = changed__calc { |rel| rel.set_none }
    def joins(*specs) = changed__calc { |rel| rel.add_join_specs(specs, " INNER JOIN ") }
    def left_outer_joins(*specs) = changed__calc { |rel| rel.add_join_specs(specs, " LEFT OUTER JOIN ") }
    def left_joins(*specs) = left_outer_joins(*specs)
    def merge(other) = GroupedRelation.new(@relation.merge(other), @columns)

    # Another column to group by.
    def group(*columns) = GroupedRelation.new(@relation, @relation.group_columns__calc(columns, @columns))

    # The change made on a copy.
    # @api private
    def changed__calc(&blk)
      rel = @relation.dup
      rel.drop_preloaded
      blk.call(rel)
      GroupedRelation.new(rel, @columns)
    end

    # --- what a group is not ------------------------------------------------------

    # @api private
    def self.refuse__calc(name)
      raise ArgumentError, "#{name} on a grouped relation is not supported here: its answers are count, sum, minimum, " \
                           "maximum and average, Hashes. For a record of each group, write the whole chain in one " \
                           "expression of a file under app/, where gen reads which of the two it is"
    end

    # A grouped relation given to where.
    # @api private
    def self.refuse_value__calc(name)
      raise ArgumentError, "where: #{name} takes no grouped relation; give it the values, group(...).minimum(:id).values"
    end

    def to_a = GroupedRelation.refuse__calc("to_a")
    def each(&_blk) = GroupedRelation.refuse__calc("each")
    def map(&_blk) = GroupedRelation.refuse__calc("map")
    def find_each(&_blk) = GroupedRelation.refuse__calc("find_each")
    def select(*_names, &_blk) = GroupedRelation.refuse__calc("select")
    def pluck(*_names) = GroupedRelation.refuse__calc("pluck")
    def ids = GroupedRelation.refuse__calc("ids")
    def first(_count = nil) = GroupedRelation.refuse__calc("first")
    def length = GroupedRelation.refuse__calc("length")
    def empty? = GroupedRelation.refuse__calc("empty?")
    def any? = GroupedRelation.refuse__calc("any?")
    def or(_other) = GroupedRelation.refuse__calc("or")
    def exists? = GroupedRelation.refuse__calc("exists?")
    def last(_count = nil) = GroupedRelation.refuse__calc("last")
    def find_by(_cond) = GroupedRelation.refuse__calc("find_by")
    def to_sql = GroupedRelation.refuse__calc("to_sql")
    def update_all(_values) = GroupedRelation.refuse__calc("update_all")
    def delete_all = GroupedRelation.refuse__calc("delete_all")
    def as_json(_options = nil, **_given) = GroupedRelation.refuse__calc("as_json")
    def to_json(_options = nil, **_given) = GroupedRelation.refuse__calc("to_json")

    # @api private
    def self.refuse_late__calc(name)
      raise ArgumentError, "#{name} on a grouped relation is not supported: put it before group"
    end

    def includes(*_names) = GroupedRelation.refuse_late__calc("includes")
    def preload(*_names) = GroupedRelation.refuse_late__calc("preload")
    def eager_load(*_names) = GroupedRelation.refuse_late__calc("eager_load")
  end

  class Relation
    # The rows in groups, one for each value of the columns, for a
    # calculation of each: see {GroupedRelation}. A column is named as in
    # {#pluck}; the name of a belongs_to, by itself, groups by its record.
    # @example
    #   Comment.where(approved: true).group(:article_id).count  # => {1 => 2, 4 => 1}
    # @param columns [Array<Symbol, String, Hash, SqlLiteral>]
    # @return [GroupedRelation]
    # @raise [ArgumentError] for a name that is no column of the relation's
    #   tables, a json or an encrypted column
    # @api public
    def group(*columns)
      rel = dup
      rel.drop_preloaded
      GroupedRelation.new(rel, group_columns__calc(columns, []))
    end

    # The columns that group is given after those of `before`, each once.
    def group_columns__calc(given, before)
      names = Relation.names__calc("group", given)
      out = [CalculatedColumn.new(self, "", "", :sql, "", "")]
      out.clear
      before.each { |column| out << column }
      names.each do |name|
        column = group_column__calc(name, before.size + names.size)
        column.check__calc("group")
        out << column unless out.any? { |other| other.sql__calc == column.sql__calc }
      end
      out
    end

    def group_column__calc(given, count)
      case given
      when Symbol, String
        name = Key.string_of(given)
        key = association_key__where(name)
        return column__calc("group", given) if key == ""
        unless association_type__where(name) == ""
          raise ArgumentError, "group: #{name} is polymorphic; group by its columns, " \
                               "group(:#{association_type__where(name)}, :#{key})"
        end
        if count > 1
          raise ArgumentError, "group: the association #{name} groups by itself; beside another column write :#{key}"
        end

        column = named_column__calc("group", key)
        CalculatedColumn.new(self, column.sql__calc, key, column.type__calc, key, association_table__where(name))
      else column__calc("group", given)
      end
    end

    # having: a condition as where takes it, about the groups. It counts for
    # the calculations of `group` and for the typed grouped readers.
    def add_having__calc(cond, binds)
      rel = dup
      rel.unscope_part__rewrite("where")
      rel.add_conditions__where(cond, binds)
      text = rel.condition_sql
      return nil if text == ""

      @having = @having == "" ? text : "#{@having} AND #{text}"
      @having_binds = Relation.joined_binds__copy(@having_binds, rel.condition_binds__where)
      settle_having__group
    end

    # An empty Hash of a value for each group, whatever the two are.
    def self.empty_groups__calc
      out = { nil => nil, 0 => 0, "" => "", 0.5 => 0.5, true => true, [nil] => Time.at(0) }
      out.clear
      out
    end

    # `operation` of each group, by its key.
    def grouped__calc(operation, given, keys)
      refuse_rows__group(operation)
      once = operation == "count" && (@distinct || counts_once__calc?(!Relation.every_row__calc?(given)))
      selected = operation == "count" && given.nil? ? counted_select__calc : ""
      given = selected unless selected == ""
      all = operation == "count" && Relation.every_row__calc?(given)
      column = all ? CalculatedColumn.new(self, "*", "", :sql, "all", "") : column__calc(operation, given)
      column.check__calc(operation) unless operation == "count"
      check_includes__calc(operation) if operation == "sum" || operation == "average"
      out = Relation.empty_groups__calc
      return out if no_rows__sql?

      name = Relation.alias__calc(operation, column.label__calc)
      found = Relation.select_rows(grouped_sql__calc(operation, column, name, keys, once), grouped_binds__calc,
                                   statement_name__sql(operation.capitalize))
      records = group_records__calc(keys[0], found)
      found.each do |row|
        value = column.result__calc(operation, row[name])
        if keys.size > 1
          key = Relation.empty_cells
          i = -1
          keys.each do |each|
            i += 1
            key << each.read__calc(row["cybertrain_k#{i}"])
          end
          out[key] = value
        elsif keys[0].records__calc == ""
          out[keys[0].read__calc(row["cybertrain_k0"])] = value
        else
          out[records[row["cybertrain_k0"].to_s]] = value
        end
      end
      out
    end

    # The name of a calculation's value in the SQL, as Rails gives it, for
    # an order or having to say: "count_all", "sum_reviews_stars".
    def self.alias__calc(operation, label)
      out = +"#{operation}"
      label.gsub("*", "all").split(/\W+/).each { |word| out << "_" << word.downcase unless word == "" }
      out
    end

    # The joins that repeat a record count it once (`once`); distinct is
    # COUNT's alone here, as in Rails.
    def grouped_sql__calc(operation, column, name, keys, once)
      check_key_names__calc(keys)
      cell = column.sql__calc
      cell = OWN + Relation.quote_ident(key_name__id) if once && cell == "*"
      quoted = Relation.quote_ident(name)
      sql = +"SELECT #{Relation.function__calc(operation)}(#{"DISTINCT " if once}#{cell}) AS #{quoted}"
      i = -1
      keys.each do |key|
        i += 1
        sql << ", #{key.sql__calc} AS cybertrain_k#{i}"
      end
      sql << from_sql__order << " GROUP BY " << keys.map { |key| key.sql__calc }.join(", ")
      sql << " HAVING " << @having unless @having == ""
      # The value's name, unless the table has a column of it.
      by = column_type(name) == :unknown ? quoted : "#{Relation.quote_ident(@table)}.#{quoted}"
      sql << " ORDER BY " << @order.gsub(OWN + quoted, by) unless @order == ""
      sql << Relation.window_sql__order(@limit, @offset)
      qualify(sql)
    end

    # Raises for an order or having that says Rails' name of a group,
    # "books_kind" or "date_seen_at".
    def check_key_names__calc(keys)
      return nil if @order == "" && @having == ""

      words = "#{@order} #{@having}".split(/\W+/)
      keys.each do |key|
        label = key.label__calc
        text = Ident.column?(label) ? "#{@table}.#{label}" : label
        named = text.split(/\W+/).reject { |word| word == "" }
        name = named.join("_").downcase
        next if named.size < 2 || !words.include?(name) || column_type(name) != :unknown

        raise ArgumentError, "group: #{name} is Rails' name of a group, which the SQL here does not have; write in " \
                             "order and having what group was given, #{label}"
      end
      nil
    end

    def grouped_binds__calc
      Relation.joined_binds__copy(Relation.joined_binds__copy(@binds, @having_binds), @order_binds)
    end

    # The records that the groups of a belongs_to stand for, by id as text.
    def group_records__calc(column, found)
      out = { "" => Relation.no_owners__assoc[0] }
      out.clear
      return out if column.records__calc == ""

      ids = Cast.empty_array
      found.each { |row| ids << row["cybertrain_k0"] unless row["cybertrain_k0"].nil? }
      return out if ids.empty?

      Relation.of_table__where(column.records__calc).add_records__calc(ids, out)
      out
    end

    # Puts the records with these ids into `out`, by id: TypedRelation's
    # does, which the relation of every model has. This one lets a program
    # whose models no table is known by compile (NOTES rule 139).
    def add_records__calc(_ids, _out) = nil

    # As add_records__calc: TypedRelation's merge, for a group's.
    def merge(_other) = self
  end
end
