# The chain methods of Cybertrain::TypedRelation, for the tests of what they
# leave alone (test/relation_chain_copies.rb, test/cruby/relation_state.rb),
# on the models of test/fixtures/gen_joins.

# One call of the chain method `name`.
def chained(rel, name)
  case name
  when "where" then rel.where(title: "Beta")
  when "not" then rel.where.not(title: "Beta")
  when "where_sql" then rel.where_sql("films.id > ?", [1])
  when "where_like" then rel.where_like(:title, "a")
  when "where_between" then rel.where_between(:year, 2000, 2002)
  when "or" then rel.or(rel.where(title: "Beta"))
  when "rewhere" then rel.rewhere(year: 2001)
  when "invert_where" then rel.invert_where
  when "excluding" then rel.excluding(3)
  when "without" then rel.without(3)
  when "order" then rel.order(title: :desc)
  when "reorder" then rel.reorder(:title)
  when "reverse_order" then rel.reverse_order
  when "in_order_of" then rel.in_order_of(:title, ["Beta", "Alpha"])
  when "unscope" then rel.unscope(:where, :order, :includes)
  when "merge" then rel.merge(Film.where(title: "Beta").order(:title).limit(9).select(:title))
  when "order_sql" then rel.order_sql("lower(title)")
  when "limit" then rel.limit(3)
  when "offset" then rel.offset(1)
  when "distinct" then rel.distinct
  when "lock" then rel.lock
  when "joins" then rel.joins(:genres)
  when "left_outer_joins" then rel.left_outer_joins(:critiques)
  when "left_joins" then rel.left_joins(:critiques)
  when "missing" then rel.where.missing(:critiques)
  when "associated" then rel.where.associated(:critiques)
  when "none" then rel.none
  when "having_sql" then rel.having_sql("COUNT(*) > ?", [1])
  when "select" then rel.select(:title)
  when "includes" then rel.includes(critiques: :critic)
  when "preload" then rel.preload(:genres)
  when "eager_load" then rel.eager_load(:critiques)
  when "references" then rel.references(:films)
  when "all" then rel.all
  when "unscoped" then rel.unscoped
  else raise ArgumentError, "relation_chain_copies: no call of #{name}"
  end
end

CHAINS = %w[where not where_sql where_like where_between or rewhere invert_where excluding without order reorder
            reverse_order in_order_of unscope merge order_sql limit offset distinct lock joins left_outer_joins
            left_joins missing associated none having_sql select includes preload eager_load references all unscoped]

# Those that read rows, or find or make one by the relation's conditions.
READERS = %w[find first last take take! first! last! second second! third third! fourth fourth! fifth fifth!
             forty_two forty_two! second_to_last second_to_last! third_to_last third_to_last! include? sole
             find_sole_by find_or_initialize_by find_or_create_by find_or_create_by! create_or_find_by
             create_or_find_by! first_or_initialize first_or_create first_or_create! delete_by destroy_by find_each
             find_in_batches in_batches]

# What the module defines besides: it answers records, values or nil, or
# changes a copy for a method of the tables above.
OTHERS = %w[find_all__write find_beside__write nth__write found__write! build_given_id__write create_or_find__write
            save_built__write first_or_create__write walk_batches__batch batch_records__batch chained__copy
            take_part__rewrite whole_table__rewrite add_includes__copy add_eager_load__copy preload_nested
            preload_included preloaded to_a each nth_from_last__find first_records__find last_records__find
            in_order__find find_by find_by! build create create! << delete destroy_all destroy_dependent__assoc
            load_record load_one collection_size__rule size empty? exists? any? none? one? many? length member?
            exclude? blank? present? presence]
