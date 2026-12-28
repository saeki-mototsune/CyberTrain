# Cybertrain::Relation, continued: the relation of an association whose line
# has a scope (`has_many :latest, -> { order(id: :desc) }`). The scope is a
# method of the generated Relation of the model it leads to, called on a new
# relation; what that answers is then added to the keys of the owner, never
# run on them: an `or` or an `unscope` in it would let other owners' records
# in. Required at the end of cybertrain/relation.rb, as
# relation/aggregates.rb is.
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
