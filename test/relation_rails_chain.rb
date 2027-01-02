require "stringio"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# What Rails' query methods do to an order, a condition or another chain
# (order's forms, Arel.sql, reorder, reverse_order, in_order_of, rewhere,
# unscope, invert_where, excluding, merge, eager_load, references), on the
# checked-in gen/models files of test/fixtures/gen_joins and gen_events's
# Event (an enum, a json column, a datetime). SQLite is FFI, so the snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: bundle fixtures_b -- other tests define classes of the same names (D143)
require_relative "fixtures/gen_joins/db/schema"
CHAIN_FILM_TABLES = SchemaTables.create_sql(Cybertrain::Schema.current)
require_relative "fixtures/gen_events/db/schema"
CHAIN_EVENT_TABLES = SchemaTables.create_sql(Cybertrain::Schema.current)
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
require_relative "fixtures/gen_events/gen/models/badge"
require_relative "fixtures/gen_events/gen/models/event"
require_relative "fixtures/gen_events/gen/models/slot"
require_relative "fixtures/gen_events/gen/models/venue"
require_relative "fixtures/gen_events/app/models/badge"
require_relative "fixtures/gen_events/app/models/event"
require_relative "fixtures/gen_events/app/models/slot"
require_relative "fixtures/gen_events/app/models/venue"

# find_each says that it leaves an order out.
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  c.exec_script("PRAGMA foreign_keys = OFF;")
  c.exec_script(CHAIN_FILM_TABLES)
  c.exec_script(CHAIN_EVENT_TABLES)
end

# Films 1 Alpha (2001) and 2 Beta (2002) by Acme, 3 Gamma (no year) by none
# and 4 alpha (2001) by Zed. Alpha has critiques 1 (Ann, 5 stars, approved)
# and 2 (Bob, 2 stars), Beta 3 (Bob, 4 stars).
acme = Studio.create!(name: "Acme")
zed = Studio.create!(name: "Zed")
ann = Critic.create!(name: "Ann")
bob = Critic.create!(name: "Bob")
Film.create!(studio_id: acme.id, title: "Alpha", year: 2001)
Film.create!(studio_id: acme.id, title: "Beta", year: 2002)
Film.create!(title: "Gamma")
Film.create!(studio_id: zed.id, title: "alpha", year: 2001)
Critique.create!(film_id: 1, critic_id: ann.id, stars: 5, approved: true)
Critique.create!(film_id: 1, critic_id: bob.id, stars: 2)
Critique.create!(film_id: 2, critic_id: bob.id, stars: 4)
drama = Genre.create!(name: "drama")
comedy = Genre.create!(name: "comedy")
Casting.create!(film_id: 1, genre_id: drama.id)
Casting.create!(film_id: 1, genre_id: comedy.id)
hall = Venue.create!(name: "Hall")
Event.create!(venue: hall, name: "one", state: "draft", seats: 5, extras: {}, doors_at: Time.utc(2026, 10, 1, 12, 0, 0))
Event.create!(venue: hall, name: "two", state: "published", seats: 7, extras: {})

def film_ids(rel) = rel.to_a.map { |f| f.id }

def sorted_ids(rel) = rel.reorder(:id).to_a.map { |f| f.id }

def order_of(rel)
  sql = rel.bound_sql__sql
  at = sql.index(" ORDER BY ")
  at.nil? ? "" : sql[at + 10, sql.size].to_s
end

def where_of(rel)
  sql = rel.bound_sql__sql
  at = sql.index(" WHERE ")
  at.nil? ? "" : sql[at + 7, sql.size].to_s
end

# What a refused call must leave as it was.
def chain_state(rel)
  [rel.bound_sql__sql, rel.binds.map { |b| b.to_s }.join(","), rel.where_columns__where.join(","),
   rel.where_bind_counts__where.join(","), rel.create_with_attrs.keys.join(","), rel.join_table_names.join(","),
   rel.includes_names.join(",")].join(" | ")
end

def refused(expected, &blk)
  assert_equal expected, assert_raises("ArgumentError", &blk)
end

# ---- order ----------------------------------------------------------------

test "order takes several columns, Hashes, Arrays and nil, and adds to the order there is" do
  assert_equal "`year`, `id` DESC", order_of(Film.order(:year, id: :desc))
  assert_equal "`year`, `title`", order_of(Film.order(:year, :title))
  assert_equal "`year`, `title` DESC, `id`", order_of(Film.order([:year, "title desc"], nil, "", "id"))
  assert_equal "`title`, `id` DESC", order_of(Film.order(:title).order(id: :desc))
  assert_equal "`title`, `id` DESC", order_of(Film.order({ title: "asc" }).order({ "id" => "DESC" })).sub(" ASC", "")
  assert_equal "`title`", order_of(Film.order(:title).order(nil))
  assert_equal [3, 1, 4, 2], film_ids(Film.order(:year, :title))
  assert_equal [2, 4, 1, 3], film_ids(Film.order(year: :desc).order(id: :desc))
  assert_equal [1, 2, 3, 4], film_ids(Film.order(:id).order(year: :desc))
end

test "an order String takes what Rails' takes: tables, functions, COLLATE, NULLS" do
  assert_equal "`title` DESC, `id`", order_of(Film.order("films.title DESC, id"))
  assert_equal "`title`", order_of(Film.order("`films`.`title`"))
  assert_equal "`title`", order_of(Film.order("\"title\""))
  assert_equal "LOWER(`title`), `id` DESC", order_of(Film.order("LOWER(title), id desc"))
  assert_equal "lower(trim(`title`)) DESC", order_of(Film.order("lower(trim(films.title)) DESC"))
  assert_equal "RANDOM()", order_of(Film.order("RANDOM()"))
  assert_equal "`title` COLLATE NOCASE DESC", order_of(Film.order("title collate NOCASE desc"))
  assert_equal "`year` DESC NULLS FIRST", order_of(Film.order("year DESC NULLS FIRST"))
  assert_equal [1, 4, 2, 3], film_ids(Film.order("year ASC NULLS LAST, id"))
  assert_equal [3, 2, 1, 4], film_ids(Film.order("year DESC nulls first, id"))
  assert_equal [1, 4, 2, 3], film_ids(Film.order("LOWER(title), id"))
end

test "anything else in an order String is refused, names Arel.sql and changes nothing" do
  refused("order: \"LOWER(title\" is not `column [ASC|DESC]` (mark raw SQL as such: order(Arel.sql(\"...\")))") do
    Film.order("LOWER(title, id)")
  end
  ["title; DROP TABLE films", "title DESCX", "title DESC id", "a.b.c", "films.", ".title", "title,", ",title", "1",
   "COALESCE(year, 1)", "sleep(10)", "LOWER(title", "LOWER title)", "f()g()", "title NULLS", "title NULLS MIDDLE",
   "title COLLATE", "title COLLATE a;b", "NULLS LAST x", "CASE WHEN 1 THEN 2 END", "title--", "(title)"].each do |bad|
    rel = Film.order(:id)
    message = assert_raises("ArgumentError") { rel.order(:year, bad) }
    assert message.include?("Arel.sql"), "#{bad}: #{message}"
    assert_equal "`id`", order_of(rel)
    assert_raises("ArgumentError") { rel.reorder(bad) }
    assert_equal "`id`", order_of(rel)
  end
  refused("order: \"title\" => \"up\" is not :asc or :desc") { Film.order(title: :up) }
  words = " is not a column name (mark raw SQL as such: order(Arel.sql(\"... DESC\")))"
  refused("order: \"a b\"" + words) { Film.order("a b" => :asc) }
  refused("order: \"LOWER(title)\"" + words) { Film.order("LOWER(title)" => :desc) }
  assert_raises("ArgumentError") { Film.order(1) }
  assert_raises("ArgumentError") { Film.order }
end

test "order of a joined table, by its association or its name" do
  by_stars = Film.joins(:critiques).order(critiques: { stars: :desc })
  assert_equal "`critiques`.`stars` DESC", order_of(by_stars)
  assert_equal [1, 2, 1], film_ids(by_stars)
  assert_equal [2, 1, 1], film_ids(Film.joins(:critiques).order("critiques.film_id DESC", critiques: { stars: :asc }))
  assert_equal "`studios`.`name` ASC, `films`.`id` DESC",
               order_of(Film.joins(:studio).order(studio: { name: :asc }, films: { id: :desc }))
  assert_equal [4, 1, 2], film_ids(Film.joins(:studio).order("studios.name DESC, films.id"))
  refused("order: \"no name\" is not a table name") { Film.order("no name" => { id: :asc }) }
end

test "Arel.sql is SQL as given in order, where, update_all and pluck" do
  shouting = Arel.sql("title = UPPER(title) DESC, id")
  assert_equal "`year`, title = UPPER(title) DESC, id", order_of(Film.order(:year, shouting))
  assert_equal [2, 4], sorted_ids(Film.where(Arel.sql("id % 2 = 0")))
  assert_equal [1, 3], sorted_ids(Film.where.not(Arel.sql("id % ? = 0"), 2))
  assert_equal ["ALPHA", "BETA"], Film.where(id: [1, 2]).order(:id).pluck_str(Arel.sql("UPPER(title)"))
  assert_equal [[1, 5], [2, 4]], Film.where(id: [1, 2]).order(:id).pluck(:id, Arel.sql("LENGTH(title)"))
  assert_equal 1, Film.where(id: 2).update_all(year: Arel.sql("year + 1"), title: "Beta2")
  assert_equal 2003, Film.find(2).year
  assert_equal "Beta2", Film.find(2).title
  Film.where(id: 2).update_all(year: 2002, title: "Beta")
  refused("where: title takes a value, not Arel.sql; write where(Arel.sql(\"...\"))") do
    Film.where(title: Arel.sql("'x'"))
  end
  assert_raises("ArgumentError") { Film.where(id: [1, Arel.sql("2")]) }
  assert_raises("ArgumentError") { Film.where("id = ?", Arel.sql("2")) }
end

test "reorder replaces the order, nil clears it; order_sql adds as order does" do
  assert_equal "`id` DESC", order_of(Film.order(:title).reorder(id: :desc))
  assert_equal "`id` DESC, `year`", order_of(Film.order(:title).reorder(id: :desc).order(:year))
  assert_equal "", order_of(Film.order(:title).reorder(nil))
  assert_equal "", order_of(Film.in_order_of(:id, [2, 1], filter: false).reorder(nil))
  assert_equal [], Film.in_order_of(:id, [2, 1], filter: false).reorder(:id).binds
  assert_equal "`title`, id % 2", order_of(Film.order(:title).order_sql("id % 2"))
  assert_raises("ArgumentError") { Film.reorder }
end

test "reverse_order and last turn every term around, functions and NULLS too" do
  assert_equal "`id` DESC", order_of(Film.all.reverse_order)
  assert_equal "`title` ASC, `id` DESC", order_of(Film.order("title DESC, id").reverse_order)
  assert_equal "`title` ASC, `year`", order_of(Film.order(title: :desc).reverse_order.order(:year))
  raw = Film.order_sql("COALESCE(year, 0) desc, instr('a,b (', title), \"title\" NULLS LAST, `id` DESC  nulls first")
  assert_equal "COALESCE(year, 0) ASC, instr('a,b (', title) DESC, \"title\" DESC NULLS FIRST, `id` ASC NULLS LAST",
               order_of(raw.reverse_order)
  assert_equal 4, Film.order(Arel.sql("COALESCE(year, 9999) DESC, id")).last.id
  assert_equal 3, Film.order("year NULLS LAST").last.id
  assert_equal 1, Film.order("year NULLS LAST").first.id
  assert_equal 2, Film.order("year DESC NULLS LAST, id").first.id
  assert_equal 3, Film.order("year DESC NULLS LAST, id").last.id
  # A comment is no part of a term, whatever it holds.
  noted = Film.order_sql("title /* a, b */ DESC, id")
  assert_equal "title ASC, id DESC", order_of(noted.reverse_order)
  assert_equal [1, 2, 3, 4], film_ids(Film.order_sql("id /* it's, (one */ DESC").reverse_order)
  assert_equal "id DESC, title ASC", order_of(Film.order_sql("id -- first, it's\n, title DESC -- last\n").reverse_order).gsub(/\s+/, " ").sub(" ,", ",")
  assert_equal [3, 2, 4, 1], film_ids(Film.order("LOWER(title), id").reverse_order)
end

test "find_each reads by id whatever the order, and keyset_page only the table's own columns" do
  seen = Array.new(0) { 0 }
  Film.in_order_of(:id, [4, 1, 2]).order(title: :desc).find_each(batch: 2) { |f| seen << f.id }
  assert_equal [1, 2, 4], seen
  rel = Film.order(:year).order(title: :desc)
  rel.keyset_page(per: 2)
  assert_equal [3, 4], film_ids(rel)
  ["studios.name", "LOWER(title)", "year NULLS LAST"].each do |order|
    assert_raises("ArgumentError") { Film.joins(:studio).order(order).keyset_page(per: 2) }
  end
end

# ---- in_order_of ----------------------------------------------------------

test "in_order_of sorts by the place among the values, which are bound" do
  rel = Film.where(year: 2001..2003).in_order_of(:id, [4, 2, 1])
  assert_equal "SELECT * FROM `films` WHERE `year` BETWEEN ? AND ? AND `id` IN (?, ?, ?) ORDER BY " \
               "CASE WHEN `id` = ? THEN 1 WHEN `id` = ? THEN 2 WHEN `id` = ? THEN 3 END ASC", rel.bound_sql__sql
  assert_equal [2001, 2003, 4, 2, 1, 4, 2, 1], rel.binds
  assert_equal [4, 2, 1], film_ids(rel)
  assert_equal [4, 2, 1], rel.ids
  assert_equal 3, rel.count
  assert rel.exists?
  assert_equal 4, rel.first.id
  assert_equal 1, rel.last.id
  assert_equal ["alpha", "Beta", "Alpha"], rel.pluck_str(:title)
  assert_equal [[4, 2001], [2, 2002], [1, 2001]], rel.pluck(:id, :year)
  assert_equal [2, 4, 3, 1], film_ids(Film.in_order_of(:id, [2], filter: false).order(id: :desc))
  assert_equal [3, 1, 4], film_ids(Film.in_order_of(:year, [nil, 2001]).order(:id))
  assert_equal [], film_ids(Film.in_order_of(:id, []))
end

test "in_order_of's binds stay behind the conditions' in windows, subqueries, writes and copies" do
  two = Film.in_order_of(:id, [4, 2, 1]).limit(2).where(year: 2001..2002)
  assert_equal [4, 2], film_ids(two)
  assert_equal 2, two.count
  assert_equal 2, two.last.id
  assert_equal 4003, two.sum_int(:year)
  assert_equal({ "2001" => 1, "2002" => 1 }, two.count_by(:year))
  assert_equal [2, 4], sorted_ids(Film.where(id: two))
  assert_equal [2], sorted_ids(Film.where("id IN (?) AND id < ?", two, 4))
  assert_equal [4, 2], film_ids(two.dup)
  assert_equal 2, two.update_all(studio_id: 1)
  assert_equal 1, Film.find(4).studio_id
  assert_equal 1, Film.where(id: 4).update_all(studio_id: 2)
  # Without a window the order, and its binds, are not in the subquery.
  assert_equal [1, 2, 4], sorted_ids(Film.where(id: Film.in_order_of(:id, [4, 2, 1])))
  assert_equal 0, Film.in_order_of(:id, [99]).where(year: 1).delete_all
  either = Film.in_order_of(:id, [4, 1], filter: false).where(id: 1).or(Film.in_order_of(:id, [4, 1], filter: false).where(id: 4))
  assert_equal [4, 1], film_ids(either)
  assert_raises("ArgumentError") { Film.in_order_of(:id, [4, 1]).or(Film.in_order_of(:id, [1, 4])) }
end

test "in_order_of casts by the column and refuses what where refuses" do
  assert_equal ["two", "one"], Event.in_order_of(:state, [:published, :draft]).to_a.map { |e| e.name }
  assert_equal ["one"], Event.in_order_of(:doors_at, ["2026-10-01T12:00:00Z"]).to_a.map { |e| e.name }
  rel = Event.where(name: "one")
  before = chain_state(rel)
  assert_raises("ArgumentError") { rel.in_order_of(:extras, ["{}"]) }
  assert_raises("ArgumentError") { rel.in_order_of(:nope, [1]) }
  assert_raises("ArgumentError") { rel.in_order_of(:state, ["draft", "nonsense"]) }
  assert_raises("ArgumentError") { rel.in_order_of(:id, [1, [2]], filter: false) }
  assert_equal before, chain_state(rel)
end

# ---- conditions taken back ------------------------------------------------

test "rewhere replaces the conditions on the same columns only" do
  rel = Film.where(title: "x", year: 2001).where("id > ?", 0).rewhere(title: "Alpha")
  assert_equal "`year` = ? AND (id > ?) AND `title` = ?", where_of(rel)
  assert_equal [2001, 0, "Alpha"], rel.binds
  assert_equal [1], film_ids(rel)
  assert_equal "Alpha", rel.build.title
  assert_equal 2001, rel.build.year
  listed = Film.where(title: "x", year: 2001).rewhere(title: ["Alpha", nil])
  assert_equal [1], film_ids(listed)
  assert_equal "", listed.build.title
  assert_equal [1, 4], sorted_ids(Film.where(year: 2002).where.not(year: 2001).rewhere(year: 2001))
  assert_equal [1, 2, 4], sorted_ids(Film.where(studio: nil).rewhere(studio: Studio.all))
  assert_equal "(`id` = ?) OR (`id` = ?)", where_of(Film.where(id: 1).or(Film.where(id: 2)))[1..-2]
  assert_equal [3], film_ids(Film.where(id: 1).or(Film.where(id: 2)).rewhere(id: 3))
  assert_equal [], film_ids(Film.where(id: 1).or(Film.where(year: 2002)).rewhere(id: 3))
  assert_equal "", where_of(Film.where(id: 1).where("id > 0").rewhere(nil))
  joined = Film.joins(:critiques).where(critiques: { approved: true }).rewhere(critiques: { approved: false })
  assert_equal [1, 2], sorted_ids(joined)
end

test "unscope takes off the parts named, and where: only the conditions on that column" do
  rel = Film.where(title: "Alpha", year: 1999).where("id < ?", 9).order(:id).limit(1).offset(0)
  rel = rel.unscope(where: :year)
  assert_equal "SELECT * FROM `films` WHERE `title` = ? AND (id < ?) ORDER BY `id` LIMIT 1", rel.bound_sql__sql
  assert_equal ["Alpha", 9], rel.binds
  assert_equal 0, rel.build.year.to_i
  assert_equal "Alpha", rel.build.title
  rel = rel.unscope(:order, :limit, where: [:title, :year])
  assert_equal "SELECT * FROM `films` WHERE (id < ?)", rel.bound_sql__sql
  assert_equal [9], rel.binds
  assert_equal "SELECT * FROM `films`", rel.unscope(:where).bound_sql__sql
  assert_equal [], rel.unscope(:where).binds
  assert_equal "SELECT * FROM `films`",
               Film.select(:title).joins(:studio).left_joins(:critiques).offset(2).lock.includes(:studio)
                   .unscope(:select, :joins, :left_outer_joins, :offset, :lock, :includes).bound_sql__sql
  left = Film.joins(:studio).joins("JOIN castings ON castings.film_id = films.id").left_joins(:critiques).unscope(:joins)
  assert_equal "SELECT `films`.* FROM `films` LEFT OUTER JOIN `critiques` ON `critiques`.`film_id` = `films`.`id`", left.bound_sql__sql
  assert_equal 4, left.joins(:studio).unscope(:left_joins).unscope(:joins).count
  both = Film.joins(:critiques).where(critiques: { stars: 5 }, id: 1)
  assert_equal [1], both.dup.unscope(where: :stars).binds
  assert_equal [1], both.dup.unscope(where: "critiques.stars").binds
  assert_equal [5], both.dup.unscope(where: "films.id").binds
end

test "unscope refuses other names before it changes anything" do
  rel = Film.where(title: "Alpha").order(:id)
  before = chain_state(rel)
  assert_raises("ArgumentError") { rel.unscope(:order, :title) }
  assert_raises("ArgumentError") { rel.unscope(:order, order: :id) }
  assert_raises("ArgumentError") { rel.unscope(:order, 1) }
  assert_raises("ArgumentError") { rel.unscope(where: { title: 1 }) }
  assert_raises("ArgumentError") { rel.unscope }
  assert_equal before, chain_state(rel)
end

test "unscoped is the whole table" do
  assert_equal "SELECT * FROM `films`", Film.unscoped.bound_sql__sql
  scoped = Film.where(id: 1).order(:id).limit(1)
  assert_equal "SELECT * FROM `films`", scoped.unscoped.bound_sql__sql
  assert_equal [1], film_ids(scoped)
  assert_raises("ArgumentError") { Film.unscoped { 1 } }
end

test "invert_where negates every condition as one" do
  rel = Film.where(year: 2001).where("id < ?", 4).invert_where
  assert_equal "NOT (`year` = ? AND (id < ?))", where_of(rel)
  assert_equal [2, 4], sorted_ids(rel)
  assert_equal [2, 1], film_ids(Film.where.not(id: [2, 1]).invert_where.order(id: :desc))
  assert_equal 0, Film.where(year: 2001).invert_where.build.year.to_i
  assert_equal 4, Film.all.invert_where.count
end

test "excluding and without leave out records, ids, lists and relations" do
  assert_equal [2, 3, 4], sorted_ids(Film.excluding(Film.find(1)))
  assert_equal [3, 4], sorted_ids(Film.without(Film.find(1), Film.find(2)))
  assert_equal [3, 4], sorted_ids(Film.excluding([Film.find(1), nil, Film.new, 2]))
  assert_equal [2, 3], sorted_ids(Film.where("id < ?", 4).excluding(1).where(id: 1..3))
  mixed = Film.where(id: 1..4).excluding(Film.where(year: 2002), Film.find(3)).where(year: 2001)
  assert_equal [1, 4, 2002, 3, 2001], mixed.binds
  assert_equal [1, 4], sorted_ids(mixed)
  assert_equal [2, 3, 4], sorted_ids(Film.excluding(Film.select(:title).order(:id).limit(1)))
  assert_equal 4, Film.excluding(Film.none).count
  assert_equal 4, Film.excluding(Film.new).count
  assert_equal 4, Film.excluding([]).count
  rel = Film.where(id: 1)
  before = chain_state(rel)
  assert_raises("ArgumentError") { rel.excluding(Film.find(2), Studio.find(1)) }
  assert_raises("ArgumentError") { rel.excluding(Film.all, Studio.all) }
  assert_raises("ArgumentError") { rel.excluding(1.5) }
  assert_equal before, chain_state(rel)
  assert_equal 0, Film.excluding(Film.all).delete_all
  # Several relations are one change.
  rel = Film.where(year: 2001)
  before = chain_state(rel)
  assert_raises("ArgumentError") { rel.excluding(Film.where(id: 1), Film.having_sql("COUNT(*) > 1")) }
  assert_equal before, chain_state(rel)
end

test "select adds to the list, as Rails" do
  assert_equal "SELECT `id`, `title`, `year` FROM `films`", Film.select(:title).select(:year, :title).bound_sql__sql
  film = Film.select(:title).select(:year).first
  assert_equal 2001, film.year
  assert_raises(Cybertrain::MissingAttributeError) { film.studio_id }
end

# ---- merge ----------------------------------------------------------------

test "merge of the same model: conditions on a column replace, SQL text stays" do
  one = Film.where(title: "x", year: 2002).where("id > ?", 0)
  rel = one.merge(Film.where(title: ["Alpha", "alpha"]).where("id < ?", 9).where(year: 2001))
  assert_equal "(id > ?) AND `title` IN (?, ?) AND (id < ?) AND `year` = ?", where_of(rel)
  assert_equal [0, "Alpha", "alpha", 9, 2001], rel.binds
  assert_equal [1, 4], sorted_ids(rel)
  assert_equal 2001, rel.build.year
  assert_equal "", rel.build.title
  assert_equal [1], film_ids(Film.where(year: 2001).merge(where: { title: "Alpha" }))
  assert_equal 2001, Film.where(title: "x").merge(Film.where(year: 2001)).build.year
end

test "merge of the same model: order adds, reorder replaces, limit wins, the rest joins in" do
  assert_equal "`year`, `id` DESC", order_of(Film.order(:year).merge(Film.order(id: :desc)))
  assert_equal "`id` DESC", order_of(Film.order(:year).merge(Film.reorder(id: :desc)))
  assert_equal "", order_of(Film.order(:year).merge(Film.reorder(nil)))
  assert_equal "", order_of(Film.order(:year).merge(Film.unscope(:order)))
  assert_equal [1, 4], sorted_ids(Film.where(id: 2).merge(Film.unscope(where: :id).where(year: 2001)))
  windowed = Film.order(:id).limit(3).offset(1).merge(Film.limit(1))
  assert_equal [2], film_ids(windowed)
  assert_equal [1, 2, 3], film_ids(Film.order(:id).limit(3).offset(1).merge(Film.offset(0)))
  assert_equal [2, 3, 4], film_ids(Film.order(:id).limit(3).offset(1).merge(Film.all))
  assert_equal [1, 2, 3], film_ids(Film.order(:id).limit(3).offset(1).merge(Film.offset(0).dup))
  second = Film.order(:id)
  second.page(2, per: 2)
  assert_equal [3, 4], film_ids(Film.all.merge(second))
  first = Film.order(:id)
  first.page(1, per: 2)
  assert_equal [1, 2], film_ids(Film.offset(1).merge(first))
  keyset = Film.order(:id)
  keyset.keyset_page(per: 2)
  assert_equal [1, 2], film_ids(Film.offset(1).merge(keyset))
  assert_equal "SELECT `id`, `title`, `year` FROM `films`", Film.select(:title).merge(Film.select(:year)).bound_sql__sql
  assert_equal [], film_ids(Film.all.merge(Film.none))
  assert_equal "SELECT DISTINCT * FROM `films`", Film.all.merge(Film.distinct).bound_sql__sql
  assert_equal({ "2001" => 2 }, Film.where.not(year: nil).merge(Film.having_sql("COUNT(*) > ?", [1])).count_by(:year))
  joined = Film.joins(:critiques).merge(Film.joins(:critiques, :studio).where(studio: { name: "Acme" }).distinct)
  assert_equal [1, 2], sorted_ids(joined)
  ranked = Film.where(id: 1..4).merge(Film.in_order_of(:id, [4, 2])).where(year: 2001..2002)
  assert_equal [4, 2, 2001, 2002, 4, 2], ranked.binds
  assert_equal [4, 2], film_ids(ranked)
  films = Film.all.merge(Film.includes(:critiques)).order(:id).to_a
  assert_equal 2, films[0].critiques.size
  twice = Film.where(id: 1).order(:id)
  assert_equal [1], film_ids(twice.merge(twice))
  assert_equal [1], twice.binds
end

test "merge takes off what the argument unscoped before it adds the argument's own" do
  acme = Film.unscope(:joins).joins(:studio).where(studio: { name: "Acme" })
  assert_equal [1, 2], sorted_ids(Film.all.merge(acme))
  assert_equal [1, 2], sorted_ids(Film.joins(:critiques).merge(acme))
  # A join that goes is no conflict; one that stays still is, and changes nothing.
  assert_equal [1, 2], sorted_ids(Film.joins(:critiques).merge(Film.unscope(:joins).left_joins(:critiques).where(id: 1..2)).distinct)
  rel = Film.left_joins(:studio).where(id: 1).order(:id).limit(2)
  before = chain_state(rel)
  assert_raises("ArgumentError") { rel.merge(Film.unscope(:joins, :order, :limit, where: :id).joins(:studio)) }
  assert_equal before, chain_state(rel)
end

test "merge of a Hash takes the parts of a query, not columns" do
  rel = Film.where(year: 2002).merge(where: { year: 2001 }, order: { id: :desc }, limit: 1)
  assert_equal "SELECT * FROM `films` WHERE `year` = ? ORDER BY `id` DESC LIMIT 1", rel.bound_sql__sql
  assert_equal [2001], rel.binds
  assert_equal [4], film_ids(rel)
  assert_equal [2, 3], film_ids(Film.offset(3).merge({ "order" => :id, "limit" => 2, "offset" => 1 }))
  assert_equal "`year`, `id` DESC", order_of(Film.order(:year).merge(order: ["id DESC"]))
  assert_equal [1], film_ids(Film.merge(where: ["title = ? AND year = ?", "Alpha", 2001]))
  assert_equal [2], film_ids(Film.all.merge(where: "title = 'Beta'"))
  joined = Film.merge(joins: [:studio, :critiques], where: { studio: { name: "Acme" } }, select: [:title], distinct: true)
  assert_equal "SELECT DISTINCT `films`.`title` FROM `films`", joined.to_sql[0, 44]
  assert_equal ["Alpha", "Beta"], joined.map { |film| film.title }.sort
  assert_equal [1, 2, 3, 4], sorted_ids(Film.merge(left_outer_joins: :studio))
  assert_equal "SELECT * FROM `films`", Film.order(:id).merge(unscope: :order).bound_sql__sql
  films = Film.merge(includes: [:critiques, :studio], eager_load: :castings).order(:id).to_a
  assert_equal [1, 2, 3, 4], films.map { |f| f.id }
  assert films[0].critiques.records_preloaded?
  assert films[0].castings.records_preloaded?
  rel = Film.where(id: 1)
  before = chain_state(rel)
  message = assert_raises("ArgumentError") { rel.merge(where: { id: 2 }, title: "x") }
  assert message.start_with?("merge: \"title\" is no part of a query"), message
  assert message.end_with?("for conditions write merge(where: { ... })"), message
  assert_raises("ArgumentError") { rel.merge(limit: "2") }
  assert_raises("ArgumentError") { rel.merge(distinct: false) }
  assert_raises("ArgumentError") { rel.merge(includes: :nope) }
  assert_equal before, chain_state(rel)
end

test "merge of another model brings its conditions, joins and order under its table's name" do
  good = Critique.where(stars: 4..5).where("critiques.id > ?", 0).order(stars: :desc)
  rel = Film.joins(:critiques).where(title: ["Alpha", "Beta"]).merge(good).where(year: 2001..2002)
  assert_equal "SELECT `films`.* FROM `films` INNER JOIN `critiques` ON `critiques`.`film_id` = `films`.`id` " \
               "WHERE `films`.`title` IN (?, ?) AND `critiques`.`stars` BETWEEN ? AND ? AND (critiques.id > ?) " \
               "AND `films`.`year` BETWEEN ? AND ? ORDER BY `critiques`.`stars` DESC", rel.bound_sql__sql
  assert_equal ["Alpha", "Beta", 4, 5, 0, 2001, 2002], rel.binds
  assert_equal [1, 2], film_ids(rel)
  # A column named alike in both tables keeps its own condition.
  ids = Film.joins(:critiques).where(id: 1).merge(Critique.where(id: 2))
  assert_equal [1, 2], ids.binds
  assert_equal [1], film_ids(ids)
  assert_equal 1, Film.joins(:critiques).where(critiques: { stars: 1 }).merge(Critique.where(stars: 5)).count
  assert_equal [2], film_ids(Film.joins(:critiques).merge(Critique.joins(:critic).where(stars: 4, critic: { name: "Bob" })))
  assert_equal [1, 2], sorted_ids(Film.joins(:studio).merge(Studio.where(name: "Acme")))
  back = Film.joins(:critiques).where(id: 2).merge(Critique.where(films: { id: 1 }))
  assert_equal [1], back.binds
end

test "merge refuses what it cannot bring, and leaves the relation as it was" do
  rel = Film.joins(:critiques).where(id: 1).order(:id)
  before = chain_state(rel)
  assert_raises("ArgumentError") { rel.merge(Critique.select(:stars)) }
  assert_raises("ArgumentError") { rel.merge(Critique.includes(:critic)) }
  assert_raises("ArgumentError") { rel.merge(Critique.joins(:film)) }
  assert_raises("ArgumentError") { rel.merge(Film.left_joins(:critiques).where(id: 2)) }
  assert_raises("ArgumentError") { rel.merge(nil) }
  assert_raises("ArgumentError") { rel.merge(id: 2, studio: Critic.find(1)) }
  assert_raises("ArgumentError") { rel.joins(:studio, :nope) }
  assert_raises("ArgumentError") { rel.missing(:studio, :nope) }
  assert_equal before, chain_state(rel)
end

test "binds stay in step through a subquery, or, a merge and what takes conditions back" do
  inner = Critique.where(stars: 2..5).select(:film_id)
  rel = Film.where(year: 2002).where(id: inner).where(title: "x").where("id < ?", 100)
  rel = rel.rewhere(year: 2001).unscope(where: :title)
  assert_equal [2, 5, 100, 2001], rel.binds
  assert_equal [2, 1, 1], rel.where_bind_counts__where
  assert_equal [1], film_ids(rel)
  rel = rel.or(Film.where(id: [3, 4]).where(title: "Gamma")).merge(Film.where(studio_id: [1, nil], id: 1..3))
  assert_equal [2, 5, 100, 2001, 3, 4, "Gamma", 1, 1, 3], rel.binds
  assert_equal [7, 1, 2], rel.where_bind_counts__where
  assert_equal [1, 3], sorted_ids(rel)
  # A joined table's conditions with a subquery between them.
  joined = Film.joins(:critiques).where(critiques: { stars: 1 }).where(id: inner).where(critiques: { approved: true })
  joined = joined.rewhere(critiques: { stars: 5 })
  assert_equal [2, 5, 1, 5], joined.binds
  assert_equal [1], film_ids(joined)
end

# ---- eager_load, references ------------------------------------------------

test "eager_load preloads and joins, and still reads each record once" do
  rel = Film.eager_load(:critiques).where(critiques: { stars: 2..5 })
  assert_equal "SELECT DISTINCT `films`.* FROM `films` LEFT OUTER JOIN `critiques` ON " \
               "`critiques`.`film_id` = `films`.`id` WHERE `critiques`.`stars` BETWEEN ? AND ?", rel.bound_sql__sql
  films = rel.dup.order(:id).to_a
  assert_equal [1, 2], films.map { |f| f.id }
  assert films[0].critiques.records_preloaded?
  assert_equal 2, films[0].critiques.size
  assert_equal 2, rel.count
  assert_equal [1, 2], rel.ids.sort
  assert_equal [1, 2], film_ids(Film.eager_load(:critiques).order(:id).limit(2))
  seen = Array.new(0) { 0 }
  Film.eager_load(:critiques).find_each(batch: 1) { |f| seen << f.id }
  assert_equal [1, 2, 3, 4], seen
  page = Film.eager_load(:critiques).order(:id)
  page.page(1, per: 4)
  assert_equal [1, 2, 3, 4], film_ids(page)
  assert_equal [1], film_ids(Film.joins(:studio, :critiques).eager_load(:studio, critiques: :critic).where(critiques: { stars: 5 }))
  assert_equal 5, Film.left_joins(:critiques).count
  # The grouped count counts records too.
  by_year = { "" => 1, "2001" => 2, "2002" => 1 }
  assert_equal by_year, Film.eager_load(:critiques).count_by(:year)
  assert_equal by_year, Film.eager_load(:critiques).order(id: :asc).limit(9).count_by(:year)
  assert_equal({ "2001" => 1, "2002" => 1 }, Film.eager_load(:critiques).order(critiques: { stars: :desc }).limit(2).count_by(:year))
  assert_equal by_year, Film.eager_load(:studio).count_by(:year)
  assert_equal({ "2001" => 2 }, Film.eager_load(:critiques).having_sql("COUNT(DISTINCT films.id) > ?", [1]).count_by(:year))
  assert_equal 3, Film.left_joins(:critiques).count_by(:year)["2001"]
  # Joins that find one row repeat nothing.
  one = Film.eager_load(:studio).order(studio: { name: :desc }).limit(2)
  refute one.bound_sql__sql.include?("DISTINCT")
  assert_equal [4, 1], film_ids(one.order(:id))
  assert_equal 4, Film.eager_load(:studio).count
  # Ones that find several: the record is at its first row, in a window too.
  ranked = Film.eager_load(:critiques).order(critiques: { stars: :desc })
  assert_equal [1, 2], film_ids(ranked.dup.limit(2))
  assert_equal [2, 1], film_ids(Film.eager_load(:critiques).where(critiques: { stars: 3.. }).order(critiques: { stars: :asc }).limit(5))
  assert_equal [2], film_ids(ranked.dup.limit(1).offset(1))
  assert_equal 2, ranked.dup.limit(2).last&.id
  assert_equal [1, 2], ranked.dup.limit(2).ids
  assert_equal [1, 2], sorted_ids(Film.where(id: ranked.dup.limit(2)))
  bound = Film.eager_load(:critiques).where(critiques: { stars: 1..9 }).in_order_of(:id, [2, 1]).order("critiques.stars").limit(3)
  assert_equal [1, 9, 2, 1, 2, 1], bound.binds
  assert_equal [2, 1], film_ids(bound)
  paged = ranked.dup.where(critiques: { stars: 1.. })
  assert_equal false, paged.page(1, per: 2).next?
  assert_equal [1, 2], film_ids(paged)
  # keyset_page fills its page too.
  first = Film.eager_load(:critiques).order(:id)
  position = first.keyset_page(per: 2)
  assert_equal [1, 2], film_ids(first)
  assert position.next?
  rest = Film.eager_load(:critiques).order(:id)
  refute rest.keyset_page(after: position.next_cursor, per: 2).next?
  assert_equal [3, 4], film_ids(rest)
  # By a joined table's column: each record at its first row.
  starred = Film.eager_load(:critiques).where(critiques: { stars: 1.. }).order(critiques: { stars: :desc })
  refute starred.bound_sql__sql.include?("DISTINCT")
  assert_equal [1, 2], film_ids(starred)
  assert_equal 1, starred.first&.id
  assert_equal 2, starred.count
  back = Film.includes(:castings).left_joins(:studio).eager_load(:critiques, :castings).unscope(:eager_load)
  assert_equal "SELECT `films`.* FROM `films` LEFT OUTER JOIN `studios` ON `studios`.`id` = `films`.`studio_id`", back.bound_sql__sql
  assert_equal ["castings"], back.includes_names.map { |name| name.to_s }
  assert_equal "SELECT * FROM `films`", Film.eager_load(critiques: :critic).merge(Film.unscope(:eager_load)).bound_sql__sql
  assert_equal 4, Film.eager_load(critiques: :critic).unscope(:left_outer_joins).where(critiques: { stars: nil }).or(
    Film.eager_load(critiques: :critic).unscope(:left_outer_joins).where(critiques: { stars: 1.. })).count
  before = chain_state(page)
  assert_raises("ArgumentError") { page.eager_load(:studio, :nope) }
  assert_raises("ArgumentError") { page.eager_load }
  assert_equal before, chain_state(page)
end

test "references joins what includes names" do
  assert_equal Film.eager_load(:critiques).bound_sql__sql, Film.includes(:critiques).references(:critiques).bound_sql__sql
  assert_equal "SELECT * FROM `films`", Film.includes(:critiques).references(:studio).bound_sql__sql
  assert_raises("ArgumentError") { Film.references }
end

test "the class answers each of them" do
  assert_equal [1], film_ids(Film.rewhere(id: 1))
  assert_equal [1, 4], film_ids(Film.merge(Film.where(year: 2001)).order(:id))
  assert_equal 4, Film.invert_where.count
  assert_equal [2, 1], film_ids(Film.in_order_of(:id, [2, 1]))
  assert_equal 4, Film.unscope(:where).count
end

Cybertrain::Test.run!
