require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# A chain method answers a new relation and leaves the one it is called on as
# it was (docs/design.md D72): every method of Cybertrain::TypedRelation, in a
# table that the module's own source is compared with, then associations,
# preloaded relations, pages and calls that raise. On the checked-in
# models of test/fixtures/gen_joins. SQLite is FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- it loads gen_joins, whose classes other tests define too (D143)
require_relative "fixtures/gen_joins/db/schema"
require_relative "fixtures/gen_joins/gen/models/casting"
require_relative "fixtures/gen_joins/gen/models/critic"
require_relative "fixtures/gen_joins/gen/models/critique"
require_relative "fixtures/gen_joins/gen/models/film"
require_relative "fixtures/gen_joins/gen/models/genre"
require_relative "fixtures/gen_joins/gen/models/poster"
require_relative "fixtures/gen_joins/gen/models/studio"
require_relative "fixtures/gen_joins/app/models/casting"
require_relative "fixtures/gen_joins/app/models/critic"
require_relative "fixtures/gen_joins/app/models/critique"
require_relative "fixtures/gen_joins/app/models/film"
require_relative "fixtures/gen_joins/app/models/genre"
require_relative "fixtures/gen_joins/app/models/poster"
require_relative "fixtures/gen_joins/app/models/studio"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# Films 1 Alpha (2001) and 2 Beta (2002) by Acme, 3 Gamma and 4 Delta (2002)
# by none. Alpha has critiques 1 (5 stars) and 2 (2 stars), Beta 3 (4 stars).
acme = Studio.create!(name: "Acme")
ann = Critic.create!(name: "Ann")
Film.create!(studio_id: acme.id, title: "Alpha", year: 2001)
Film.create!(studio_id: acme.id, title: "Beta", year: 2002)
Film.create!(title: "Gamma")
Film.create!(title: "Delta", year: 2002)
Critique.create!(film_id: 1, critic_id: ann.id, stars: 5, approved: true)
Critique.create!(film_id: 1, critic_id: ann.id, stars: 2)
Critique.create!(film_id: 2, critic_id: ann.id, stars: 4)
drama = Genre.create!(name: "drama")
Casting.create!(film_id: 1, genre_id: drama.id)

def statements = Cybertrain::DB.with { |c| c.statements_run }

def ids_of(rel) = rel.to_a.map { |record| record.id }

# All a relation holds: what a chain method may change.
def state_of(rel)
  parts = [rel.relation_shape, rel.condition_sql, rel.binds.map { |v| v.to_s }.join(","),
           rel.where_columns__where.join(","), rel.where_bind_counts__where.join(","), rel.where_joins__where.join(","),
           rel.join_fragments.join(";"), rel.join_table_names.join(","), rel.record_columns_sql,
           rel.includes_names.map { |name| name.to_s }.join(","), rel.nested_include_paths("critiques").join(","),
           rel.create_with_attrs.keys.join(","), rel.named_joins__rewrite.join(","), rel.repeats_records__order?.to_s,
           rel.records_preloaded?.to_s]
  # A SELECT of records is refused after having_sql, the last of the shape.
  parts << rel.to_sql if rel.relation_shape.end_with?("|")
  parts.join(" | ")
end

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

# What the module defines that is no chain method: it answers records, values
# or nil, or changes a copy for a method of the table.
OTHERS = %w[chained__copy take_part__rewrite whole_table__rewrite add_includes__copy add_eager_load__copy
            preload_nested preload_included preloaded to_a each first last find_by find_by! build create create! <<
            delete destroy_all destroy_dependent__assoc load_record load_one collection_size__rule size empty? exists?
            any? none? many?]

def base_film = Film.where(year: 2002).where("films.id > ?", 0).order(:id).includes(:studio)

test "the table has every method of TypedRelation" do
  source = File.read("cybertrain/relation/typed.rb")
  names = Array.new(0) { "" }
  # Not each_line: `next` in its block ends the test under Spinel.
  source[0, source.index("  module RelationDelegation").to_i].to_s.lines.each do |line|
    next unless line.start_with?("    def ")

    name = line[8, line.size].to_s.strip.split(/[\s(;]/)[0].to_s
    names << name unless names.include?(name)
  end
  assert_equal [], names.reject { |name| CHAINS.include?(name) || OTHERS.include?(name) }
  assert_equal [], (CHAINS + OTHERS).reject { |name| names.include?(name) }
end

test "a chain method leaves the relation it is called on as it was" do
  CHAINS.each do |name|
    rel = base_film
    before = state_of(rel)
    made = chained(rel, name)
    assert !made.equal?(rel), "#{name} answers its receiver"
    assert_equal "#{name}: #{before}", "#{name}: #{state_of(rel)}"
    assert name == "references" || name == "all" || name == "lock" || state_of(made) != before, "#{name} does nothing"
  end
  assert_equal [2, 4], ids_of(base_film)
end

# The relations `chained` makes of a relation with something of everything.
def full_film
  Film.where(year: 2002).or(Film.where(year: 2001)).joins(:studio).in_order_of(:title, ["Beta", "Alpha"]).select(:title)
      .includes(critiques: :critic).unscope(:offset).limit(5).lock
end

# Each joins critiques its own way, which one query refuses.
JOINING = %w[left_outer_joins left_joins missing associated eager_load]

test "a relation and what was chained from it share nothing that either changes" do
  CHAINS.each do |first|
    source = full_film
    made = chained(source, first)
    kept = state_of(made)
    before = state_of(source)
    CHAINS.each do |second|
      next if JOINING.include?(first) && JOINING.include?(second)
      next if first == "having_sql" && second == "or"

      chained(made, second)
      chained(source, second)
      assert_equal "#{first}, #{second}: #{kept}", "#{first}, #{second}: #{state_of(made)}"
      assert_equal "#{first}, #{second}: #{before}", "#{first}, #{second}: #{state_of(source)}"
    end
  end
end

test "several queries from one relation, and one kept in a variable step by step" do
  films = Film.where(year: 2002)
  newest = films.order(id: :desc)
  one = films.limit(1)
  assert_equal [2, 4], ids_of(films.order(:id))
  assert_equal [4, 2], ids_of(newest)
  assert_equal 1, one.count
  assert_equal 2, films.count
  films = films.where(title: "Beta") if films.count > 1
  assert_equal [2], ids_of(films)
  assert_equal [2, 4], films.or(Film.where(year: 2002)).ids
  all = Film.all
  all.where(id: 1)
  assert_equal 4, all.count
  assert_equal 4, all.or(all.where(id: 1)).count
  assert_equal [2, 4], ids_of(newest.merge(newest).reorder(:id))
end

test "many values and conditions: each relation has its own binds" do
  base = Film.where(id: [1, 2, 3])
  left = base.where(title: "Alpha")
  right = base.where(year: 2002)
  more = left.where("year = :y", y: 2001).excluding(4)
  assert_equal [1, 2, 3], base.binds
  assert_equal [1, 2, 3, "Alpha"], left.binds
  assert_equal [1, 2, 3, 2002], right.binds
  assert_equal [1, 2, 3, "Alpha", 2001, 4], more.binds
  assert_equal [1], base.rewhere(id: 1).binds
  assert_equal ["", 2002, "Alpha"], [base.build.title, right.build.year, left.build.title]
end

test "the readers that take a condition leave the relation as it was" do
  rel = base_film
  before = state_of(rel)
  assert_equal 2, rel.find_by(title: "Beta")&.id
  assert_equal 4, rel.find(4).id
  assert_equal [2, 4], rel.find(4, 2).map { |film| film.id }
  assert rel.exists?(title: "Beta")
  assert !rel.exists?(1)
  assert_equal 2, rel.take(5).size
  assert_equal 2, rel.find_sole_by(title: "Beta").id
  assert_equal 2, rel.find_or_create_by(title: "Beta").id
  assert_equal "New", rel.find_or_initialize_by(title: "New").title
  assert_equal 0, rel.delete_by(title: "none")
  assert_equal 0, rel.destroy_by(title: "none").size
  assert_equal before, state_of(rel)
  # Without its order, which the batches ignore with a line in the log.
  rel = rel.unscope(:order)
  before = state_of(rel)
  sizes = Array.new(0) { 0 }
  rel.in_batches(of: 1) { |batch| sizes << batch.count }
  years = Array.new(0) { 0 }
  rel.find_each { |film| years << film.year.to_i }
  assert_equal [[1, 1], [2002, 2002]], [sizes, years]
  assert_equal before, state_of(rel)
end

test "a chain from an association keeps its owner, and the association its conditions" do
  studio = Studio.find(1)
  films = studio.films
  recent = films.where(year: 2002).order(:id)
  assert_equal [2], ids_of(recent)
  assert_equal [1, 2], ids_of(films)
  assert_equal "films", recent.association_name
  assert_equal 1, recent.association_owner.id
  made = recent.where(title: "Made").unscope(:where).create(title: "Later")
  assert_equal [1, nil], [made.studio_id, made.year]
  assert_equal 3, films.count
  recent << Film.new(title: "Pushed")
  assert_equal [2002, 1], [Film.find_by!(title: "Pushed").year, Film.find_by!(title: "Pushed").studio_id]
  Film.where(title: ["Later", "Pushed"]).delete_all
  drama = Genre.create!(name: "noir")
  film = Film.find(3)
  film.genres.order(:id) << drama
  assert_equal ["noir"], film.genres.to_a.map { |genre| genre.name }
  film.genres.where(name: "noir").delete(drama)
  assert_equal 0, film.genres.count
end

test "a chain from a preloaded association queries, the association answers from memory" do
  film = Film.where(id: 1).includes(:critiques).first!
  before = statements
  critiques = film.critiques
  good = critiques.where(stars: 5)
  assert critiques.records_preloaded?
  assert !good.records_preloaded?
  assert_equal 0, statements - before
  assert_equal [1], ids_of(good)
  assert_equal 1, statements - before
  assert_equal [2, 1], ids_of(critiques.order(id: :desc))
  assert_equal [1], ids_of(critiques.limit(1))
  assert_equal [1, 2], ids_of(critiques.lock)
  assert_equal 4, statements - before
  assert_equal [2, [1, 2], 1], [critiques.size, ids_of(critiques), critiques.first!.id]
  # Without a condition there is nothing to ask the database.
  assert_equal [1, 2], ids_of(critiques.where(nil))
  assert_equal [1, 2], ids_of(critiques.where({}))
  assert_equal [1, 2], ids_of(critiques.all)
  assert_equal [1, 2], ids_of(critiques.dup)
  assert_equal 4, statements - before
  # What a caller does to the Array stays with the caller.
  critiques.dup.to_a.clear
  assert_equal 2, film.critiques.size
end

test "page and keyset_page narrow the relation itself, and nothing chained before" do
  films = Film.order(:id)
  bare = films.where("id > 0")
  assert films.page(1, per: 2).next?
  assert_equal [1, 2], ids_of(films)
  assert_equal [1, 2, 3, 4], ids_of(bare)
  assert_equal [2], ids_of(films.offset(1).limit(1))
  assert_equal [1, 2], ids_of(films)
  rows = Film.where("id > ?", 0).order(:id)
  other = rows.where("id > ?", 1)
  rows.keyset_page(per: 2)
  assert_equal [0, 1, 2], rows.binds
  assert_equal [0, 1], other.binds
  assert_equal [2, 1], ids_of(rows.reorder(id: :desc))
  assert_equal [1, 2], ids_of(rows)
  # A page of a page is refused, of a relation chained from it too.
  assert_raises("ArgumentError") { rows.where(id: 1).keyset_page(per: 2) }
  assert_equal [2, 3, 4], ids_of(other)
end

test "an order's values and a having stay with the relation they were given to" do
  sorted = Film.in_order_of(:title, ["Beta", "Alpha"])
  assert_equal ["Beta", "Alpha", "Beta", "Alpha"], sorted.binds
  assert_equal [1, 2], ids_of(sorted.reorder(:id))
  assert_equal [2, 1], ids_of(sorted)
  years = Film.having_sql("COUNT(*) > ?", [1])
  assert years.having_sql("COUNT(*) > ?", [5]).count_by(:year).empty?
  assert_equal({ "2002" => 2 }, years.count_by(:year))
end

test "a call that raises leaves the relation as it was" do
  rel = full_film
  before = state_of(rel)
  assert_raises("ArgumentError") { rel.where(year: 1, title: [[1]]) }
  assert_raises("ArgumentError") { rel.where.not(year: 1, title: [[1]]) }
  assert_raises("ArgumentError") { rel.where("title = ? AND year = ?", 1) }
  assert_raises("ArgumentError") { rel.rewhere(year: 1, title: [[1]]) }
  assert_raises("ArgumentError") { rel.order(:title, "a b c") }
  assert_raises("ArgumentError") { rel.order(studio: { name: :asc }, title: :up) }
  assert_raises("ArgumentError") { rel.reorder(:title, "a b c") }
  assert_raises("ArgumentError") { rel.in_order_of(:nope, [1]) }
  assert_raises("ArgumentError") { rel.joins(:genres, :nope) }
  assert_raises("ArgumentError") { rel.where.missing(:genres, :nope) }
  assert_raises("ArgumentError") { rel.includes(:genres, :nope) }
  assert_raises("ArgumentError") { rel.eager_load(:genres, :nope) }
  assert_raises("ArgumentError") { rel.select(:year, :nope) }
  assert_raises("ArgumentError") { rel.excluding(1, 2.5) }
  assert_raises("ArgumentError") { rel.unscope(:where, :nope) }
  assert_raises("ArgumentError") { rel.merge(where: { title: "x" }, nope: 1) }
  assert_raises("ArgumentError") { rel.merge(Critique.joins(:film)) }
  assert_raises("ArgumentError") { rel.or(Film.limit(1)) }
  assert_equal before, state_of(rel)
end

Cybertrain::Test.run!
