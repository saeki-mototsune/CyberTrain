require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"

# test/model_joins.rb on MySQL, against the server CYBERTRAIN_TEST_MYSQL_URL
# names (script/test-mysql runs this program): joins, left_outer_joins and
# where.missing / where.associated (docs/design.md D148) on the checked-in
# generated models of test/fixtures/gen_joins, with the original's tests
# and its snapshot (test/model_joins.rb.expected, copied). Where MySQL
# differs it is in the SQL the framework builds, not in what the tests
# see: update_all and delete_all over joins pick their rows through
# Dialect.relation_window_ids (a derived table, since MySQL refuses a
# subquery on the table it writes).
#
# What differs from the original: the database (the fixture schema's
# tables as hand-written MySQL DDL, dropped first, foreign keys as table
# constraints).
require_relative "../fixtures/gen_joins/db/schema"
require_relative "../fixtures/gen_joins/gen/models/casting"
require_relative "../fixtures/gen_joins/gen/models/critic"
require_relative "../fixtures/gen_joins/gen/models/critique"
require_relative "../fixtures/gen_joins/gen/models/film"
require_relative "../fixtures/gen_joins/gen/models/genre"
require_relative "../fixtures/gen_joins/gen/models/poster"
require_relative "../fixtures/gen_joins/gen/models/studio"
require_relative "../fixtures/gen_joins/app/models/casting"
require_relative "../fixtures/gen_joins/app/models/critic"
require_relative "../fixtures/gen_joins/app/models/critique"
require_relative "../fixtures/gen_joins/app/models/film"
require_relative "../fixtures/gen_joins/app/models/genre"
require_relative "../fixtures/gen_joins/app/models/poster"
require_relative "../fixtures/gen_joins/app/models/studio"

JOINS_FIXTURE = "test/fixtures/gen_joins"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

TABLE_OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
CREATE_TABLES_SQL =
  "CREATE TABLE studios (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE critics (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE films (id BIGINT AUTO_INCREMENT PRIMARY KEY, studio_id BIGINT, title VARCHAR(255) NOT NULL, " \
  "year BIGINT, FOREIGN KEY (studio_id) REFERENCES studios(id))#{TABLE_OPTIONS};" \
  "CREATE TABLE critiques (id BIGINT AUTO_INCREMENT PRIMARY KEY, film_id BIGINT NOT NULL, critic_id BIGINT NOT NULL, " \
  "stars BIGINT, approved BOOLEAN NOT NULL DEFAULT 0, FOREIGN KEY (film_id) REFERENCES films(id), " \
  "FOREIGN KEY (critic_id) REFERENCES critics(id))#{TABLE_OPTIONS};" \
  "CREATE TABLE genres (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE castings (id BIGINT AUTO_INCREMENT PRIMARY KEY, film_id BIGINT NOT NULL, genre_id BIGINT NOT NULL, " \
  "FOREIGN KEY (film_id) REFERENCES films(id), FOREIGN KEY (genre_id) REFERENCES genres(id))#{TABLE_OPTIONS};" \
  "CREATE TABLE posters (id BIGINT AUTO_INCREMENT PRIMARY KEY, url VARCHAR(255) NOT NULL, showable_id BIGINT NOT NULL, " \
  "showable_type VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};"
Cybertrain::DB.connect(URL, size: 1)
Cybertrain::DB.with do |c|
  MySQLTestTables.drop(c, ["posters", "castings", "genres", "critiques", "films", "critics", "studios"])
end
Cybertrain::DB.with { |c| c.exec_script(CREATE_TABLES_SQL) }

# Two studios, three films (Alpha and Beta by Acme, Gamma by none), two
# critics; Alpha has two critiques (one approved), Beta one, Gamma none;
# Alpha is a drama and a comedy, Beta a drama; Beta has a poster.
def seed_films
  acme = Studio.create!(name: "Acme")
  Studio.create!(name: "Empty")
  ann = Critic.create!(name: "Ann")
  bob = Critic.create!(name: "Bob")
  alpha = Film.create!(studio_id: acme.id, title: "Alpha", year: 2001)
  beta = Film.create!(studio_id: acme.id, title: "Beta", year: 2002)
  Film.create!(title: "Gamma", year: 2003)
  Critique.create!(film_id: alpha.id, critic_id: ann.id, stars: 5, approved: true)
  Critique.create!(film_id: alpha.id, critic_id: bob.id, stars: 2)
  Critique.create!(film_id: beta.id, critic_id: bob.id, stars: 4)
  drama = Genre.create!(name: "drama")
  comedy = Genre.create!(name: "comedy")
  Casting.create!(film_id: alpha.id, genre_id: drama.id)
  Casting.create!(film_id: alpha.id, genre_id: comedy.id)
  Casting.create!(film_id: beta.id, genre_id: drama.id)
  Poster.create!(url: "b.png", showable_id: beta.id, showable_type: "Film")
  Poster.create!(url: "x.png", showable_id: alpha.id, showable_type: "Other")
  nil
end

def titles(rel)
  rel.to_a.map { |f| f.title }
end

seed_films

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(JOINS_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{JOINS_FIXTURE}/#{path}"), source }
  assert_equal 7, outputs.size
end

test "joins a has_many with an INNER JOIN; its own columns are qualified, a plain relation's are not" do
  assert_equal "SELECT `films`.* FROM `films` INNER JOIN `critiques` ON `critiques`.`film_id` = `films`.`id` " \
               "WHERE `films`.`year` = ? ORDER BY `films`.`title` ASC",
               Film.where(year: 2001).joins(:critiques).order(title: :asc).bound_sql__sql
  assert_equal "SELECT * FROM `films` WHERE `year` = ? ORDER BY `title` ASC", Film.where(year: 2001).order(title: :asc).bound_sql__sql
  assert_equal ["Alpha", "Alpha", "Beta"], titles(Film.joins(:critiques).order(:title))
  assert_equal ["Alpha", "Beta"], titles(Film.joins(:critiques).distinct.order(:title))
  assert_equal 2, Film.joins(:critiques).distinct.count
end

test "conditions on the joined table: a Hash per table, or SQL" do
  assert_equal ["Alpha"], titles(Film.joins(:critiques).where(critiques: { approved: true }))
  assert_equal ["Alpha", "Beta"], titles(Film.joins(:critiques).where(critiques: { stars: [4, 5] }).order(:title))
  assert_equal ["Beta"], titles(Film.joins(:critiques).where_sql("critiques.stars = ?", [4]))
  assert_equal ["Alpha", "Beta"], titles(Film.joins(:studio).where(studios: { name: "Acme" }).order(:title))
end

test "nested, through and as: joins" do
  assert_equal ["Alpha"], titles(Film.joins(critiques: :critic).where(critics: { name: "Ann" }))
  assert_equal ["Alpha", "Beta"], titles(Film.joins(:genres).where(genres: { name: "drama" }).order(:title))
  assert_equal "SELECT `films`.* FROM `films` INNER JOIN `castings` ON /*Film#genres:castings*/ " \
               "`castings`.`film_id` = `films`.`id` INNER JOIN `genres` ON /*Film#genres*/ `genres`.`id` = `castings`.`genre_id`", Film.joins(:genres).bound_sql__sql
  assert_equal ["Beta"], titles(Film.joins(:posters))
  assert_equal ["Acme"], Studio.joins(films: [:critiques, :genres]).where(genres: { name: "comedy" }).distinct
                               .to_a.map { |s| s.name }
  assert_equal ["Acme"], Studio.joins(films: { critiques: :critic }).where(critics: { name: "Ann" }).to_a.map { |s| s.name }
  assert_equal 3, Film.joins(:critiques, :studio).count
end

test "left_outer_joins keeps rows without a match; where.missing and where.associated" do
  assert_equal 4, Film.left_outer_joins(:critiques).count
  assert_equal 4, Film.left_joins(:critiques).count
  assert Film.left_joins(:critiques).bound_sql__sql.include?(" LEFT OUTER JOIN `critiques` ON ")
  assert_equal ["Gamma"], titles(Film.where.missing(:critiques))
  assert_equal ["Gamma"], titles(Film.where.missing(:studio))
  assert_equal ["Alpha", "Beta"], titles(Film.where.associated(:studio).order(:title))
  assert_equal ["Empty"], Studio.where.missing(:films).to_a.map { |s| s.name }
end

test "the readers and writers work over joins" do
  assert Film.joins(:critiques).where(critiques: { stars: 4 }).exists?
  refute Film.joins(:critiques).where(critiques: { stars: 3 }).exists?
  assert_equal [2001, 2001, 2002], Film.joins(:critiques).order(:year).pluck_int(:year)
  assert_equal 1, Film.joins(:critiques).where(critiques: { stars: 4 }).ids.size
  paged = Film.joins(:critiques).distinct
  assert paged.page(1, per: 1).next?
  assert_equal 1, paged.to_a.size
  assert_equal 1, Film.joins(:critiques).where(critiques: { approved: true }).update_all(year: 1999)
  assert_equal 1999, Film.find_by(title: "Alpha").year
  assert_equal 1, Film.joins(:critiques).where(critiques: { approved: true }).update_all(year: 2001)
  seen = Array.new(0) { "" }
  Film.joins(:critiques).where(critiques: { stars: 2 }).find_each { |f| seen << f.title }
  assert_equal ["Alpha"], seen
  rel = Film.joins(:critiques).where(critiques: { stars: 5 })
  assert_equal rel.bound_sql__sql, rel.dup.bound_sql__sql
end

test "delete_all over joins deletes the matched rows only" do
  extra = Film.create!(title: "Delta", year: 2004)
  Poster.create!(url: "d.png", showable_id: extra.id, showable_type: "Film")
  assert_equal 1, Film.joins(:posters).where(posters: { url: "d.png" }).delete_all
  refute Film.where(id: extra.id).exists?
  assert Film.where(title: "Beta").exists?
end

test "a JOIN clause String is kept; an unknown, polymorphic or repeated table join raises" do
  assert_equal "SELECT `films`.* FROM `films` LEFT JOIN studios s ON s.id = films.studio_id",
               Film.joins("LEFT JOIN studios s ON s.id = films.studio_id").bound_sql__sql
  msg = assert_raises("ArgumentError") { Film.joins(:nope) }
  assert_equal "joins: unknown association nope for Film", msg
  msg = assert_raises("ArgumentError") { Film.joins(critiques: :nope) }
  assert_equal "joins: unknown association nope for Critique", msg
  msg = assert_raises("ArgumentError") { Poster.joins(:showable) }
  assert_equal "joins: showable is a polymorphic belongs_to of Poster (it cannot be joined)", msg
  msg = assert_raises("ArgumentError") { Studio.joins(films: :studio) }
  assert msg.start_with?("joins: studios is already in the query")
  assert_equal Film.joins(:critiques).bound_sql__sql, Film.joins(:critiques).joins(:critiques).bound_sql__sql
end

# MySQL's own: the subqueries it refuses unless they are wrapped in a
# derived table.
test "where takes records, associations' names and subqueries" do
  acme = Studio.find_by!(name: "Acme")
  assert_equal ["Alpha", "Beta"], titles(Film.where(studio: acme).order(:id))
  assert_equal ["Gamma"], titles(Film.where(studio: nil))
  assert_equal [], titles(Film.where(studio: Studio.new))
  assert_equal ["Alpha"], titles(Film.joins(:critiques).where(critiques: { stars: 5.. }))
  assert_equal ["Alpha"], titles(Film.joins(:studio).where(studio: { name: "Acme" }, title: "Alpha"))
  best = Critique.order(stars: :desc).limit(1).select(:film_id)
  assert_equal ["Alpha"], titles(Film.where(id: best))
  assert_equal ["Alpha", "Beta"], titles(Film.where(studio: Studio.order(:id).limit(1)).order(:id))
  assert_equal 1, Film.joins(:studio).where(studio: { name: "Acme" }, id: Film.where(year: 2001)).update_all(year: 1999)
  assert_equal [1999], Film.where(title: "Alpha").pluck_int(:year)
  assert_equal 1, Film.where(id: Film.where(title: "Gamma").select(:id)).delete_all
  dotted = Film.joins(:critiques).where("critiques.stars" => 4..)
  assert_equal Film.joins(:critiques).where(critiques: { stars: 4.. }).count, dotted.count
  assert_equal 1, Film.where("films.title" => "Alpha").count
  assert_equal Film.count, Film.eager_load(:critiques).count_by(:year).values.sum
  assert_equal 1, Film.eager_load(:critiques).order(critiques: { stars: :desc }).limit(1).count_by(:year).values.sum
end

# MySQL's own: NULLS FIRST and NULLS LAST are written as an IS NULL term,
# and a DELETE or UPDATE with a window keeps its order's binds in step.
test "order with NULLS, in_order_of, merge and eager_load" do
  Critique.delete_all
  Casting.delete_all
  Film.delete_all
  acme = Studio.find_by!(name: "Acme")
  ann = Critic.find_by!(name: "Ann")
  Film.create!(title: "b", year: 2002, studio_id: acme.id)
  Film.create!(title: "A", year: 2001)
  Film.create!(title: "c")
  assert_equal "SELECT * FROM `films` ORDER BY `year` IS NULL, `year` DESC", Film.order("year DESC NULLS LAST").bound_sql__sql
  assert_equal ["b", "A", "c"], titles(Film.order("year DESC NULLS LAST"))
  assert_equal ["c", "A", "b"], titles(Film.order("year ASC NULLS FIRST"))
  assert_equal ["c", "A", "b"], titles(Film.order("year DESC NULLS LAST").reverse_order)
  assert_equal "c", Film.order("year DESC NULLS LAST").last&.title
  assert_equal ["A", "b", "c"], titles(Film.order("LOWER(title)"))
  assert_equal ["c", "b", "A"], titles(Film.order(Arel.sql("FIELD(title, 'c', 'b')")).reverse_order.order(:id).reorder(title: :desc))

  assert_equal ["c", "A"], titles(Film.in_order_of(:title, ["c", "A"]))
  assert_equal ["c", "A", "b"], titles(Film.in_order_of(:year, [nil, 2001], filter: false))
  assert_equal 1, Film.where(year: [2001, 2002]).in_order_of(:title, ["b", "A"]).limit(1).update_all(year: 2010)
  assert_equal [2010], Film.where(title: "b").pluck_int(:year)
  assert_equal ["b"], titles(Film.where(id: Film.in_order_of(:title, ["b", "c"]).limit(1)).where(year: 2010))

  b = Film.find_by!(title: "b")
  a = Film.find_by!(title: "A")
  Critique.create!(film_id: b.id, critic_id: ann.id, stars: 1)
  Critique.create!(film_id: b.id, critic_id: ann.id, stars: 5)
  Critique.create!(film_id: a.id, critic_id: ann.id, stars: 4)
  assert_equal ["A"], titles(Film.joins(:critiques).merge(Critique.where(stars: 2..4)))
  assert_equal ["b", "A", "b"], titles(Film.joins(:critiques).merge(Critique.order(stars: :desc)))
  assert_equal ["b", "A"], titles(Film.eager_load(:critiques).where(critiques: { stars: 1.. }).order(critiques: { stars: :desc }))
  assert_equal 2, Film.eager_load(:critiques).where(critiques: { stars: 1.. }).count
  # In a window: MySQL orders DISTINCT rows by none of a joined table's columns.
  assert_equal ["b", "A"], titles(Film.eager_load(:studio).order(studio: { name: :desc }, year: :desc).limit(2))
  ranked = Film.eager_load(:critiques).order(critiques: { stars: :desc })
  assert_equal ["b", "A"], titles(ranked.dup.limit(2))
  assert_equal ["A"], titles(ranked.dup.limit(1).offset(1))
  assert_equal [b.id, a.id], ranked.dup.where(critiques: { stars: 1.. }).ids
  assert_equal "A", ranked.dup.limit(2).last&.title
  assert_equal ["A", "b"], titles(Film.where(id: ranked.dup.limit(2)).order(:title))
  assert_equal ["A", "b"], titles(Film.eager_load(:critiques).where(critiques: { stars: 1.. }).in_order_of(:title, ["A", "b"]).limit(5))
  assert_equal 2, ranked.dup.limit(2).update_all(year: 2020)
  page = ranked.dup
  assert page.page(1, per: 2).next?
  assert_equal ["b", "A"], titles(page)
  first = Film.eager_load(:critiques).order(title: :desc)
  position = first.keyset_page(per: 2)
  assert_equal ["c", "b"], titles(first)
  rest = Film.eager_load(:critiques).order(title: :desc)
  refute rest.keyset_page(after: position.next_cursor, per: 2).next?
  assert_equal ["A"], titles(rest)
  assert_equal ["c", "b", "A"], titles(Film.order(Arel.sql("title # it's, a\n, id -- b, c\n")).reverse_order)
  assert_equal ["A", "c"], titles(Film.excluding(b).order(title: :asc))
  assert_equal ["A", "c"], titles(Film.excluding(Film.order(:id).limit(1)).order(title: :asc))
  assert_equal 2, Film.excluding(Film.where(title: "c")).update_all(title: Arel.sql("UPPER(title)"))
  assert_equal ["A", "B", "c"], titles(Film.order(:title))
end

# What another process does: a row through a connection of its own.
def rival_film(title, year)
  conn = Cybertrain::DB::Connection.new(URL)
  conn.exec_script("INSERT INTO films (title, year) VALUES ('#{title}', #{year})")
  conn.close
end

test "an insert that loses to a unique index answers the winner's row, whatever the transaction has read" do
  Cybertrain::DB.with { |c| c.exec_script("CREATE UNIQUE INDEX films_title ON films (title)") }
  found = Film.find_or_create_by!(title: "Race") { |f| rival_film("Race", 1977) }
  assert_equal 1977, found.year
  count = Film.count
  Film.transaction do
    # From here on a plain read has the snapshot of this one.
    assert_equal count, Film.count
    Film.create!(title: "Mine")
    assert_equal 1978, Film.find_or_create_by(title: "Race2") { |f| rival_film("Race2", 1978) }.year
    assert_equal 1977, Film.create_or_find_by(title: "Race") { |f| Genre.create!(name: "undone") }.year
    Film.create!(title: "After")
  end
  assert_equal count + 3, Film.count
  # A locking read of one row sees what the snapshot does not.
  Film.transaction do
    Film.count
    rival_film("Seen", 1979)
    assert Film.where(title: "Seen").first.nil?
    assert_equal 1979, Film.where(title: "Seen").lock.first!.year
    assert_equal 1979, Film.where(title: "Seen").lock.limit(2).last!.year
  end
  assert_equal 1, Film.where(title: "After").count
  assert_equal 0, Genre.where(name: "undone").count
  assert_raises("Cybertrain::DB::UniqueViolation") { Film.where(year: 1).first_or_create(title: "Race") }
end

test "lock counts for every reader of rows" do
  ids = Film.order(:id).ids
  # A clause that the server refuses shows that it was sent.
  bad = Film.lock("FOR NOTHING")
  { "to_a" => -> { bad.to_a }, "pluck" => -> { bad.pluck(:id) }, "pluck_int" => -> { bad.pluck_int(:id) },
    "pluck_str" => -> { bad.pluck_str(:title) }, "pick" => -> { bad.pick(:id, :title) }, "ids" => -> { bad.ids },
    "exists?" => -> { bad.exists? }, "take" => -> { bad.take }, "first" => -> { bad.first },
    "find_each" => -> { bad.find_each { |film| film } }, "in_batches" => -> { bad.in_batches { |batch| batch } },
    "keyset_page" => -> { bad.dup.keyset_page(per: 2) } }.each do |name, call|
    assert_includes "#{name}: #{assert_raises("Cybertrain::DB::Error") { call.call }}", "FOR NOTHING"
  end
  # A row that another process holds is skipped.
  holder = Cybertrain::DB::Connection.new(URL)
  holder.exec_script("BEGIN")
  holder.execute("SELECT id FROM films WHERE id = ? FOR UPDATE", [ids[0]])
  free = Film.where(id: ids[0, 2]).order(:id).lock("FOR UPDATE SKIP LOCKED")
  Film.transaction do
    assert_equal [ids[1]], free.pluck(:id)
    assert_equal [ids[1]], free.ids
    assert_equal ids[1], free.limit(1).pick(:id)
    page = free.dup
    page.keyset_page(per: 1)
    assert_equal [ids[1]], page.map { |f| f.id }
  end
  holder.exec_script("ROLLBACK")
  holder.close
end

test "the finders and class-level writes of Rails" do
  ids = Film.order(:id).ids
  assert_equal [ids[1], ids[0]], Film.find(ids[1], ids[0]).map { |f| f.id }
  assert_raises("Cybertrain::RecordNotFound") { Film.find(ids[0], 0) }
  # MySQL would read "2abc" and " 2" as 2 by itself, and answer no record for them.
  assert_equal [ids[1], ids[0]], Film.find(["#{ids[1]}abc", " #{ids[0]}"]).map { |f| f.id }
  assert_equal ids[1], Film.find("#{ids[1]}abc").id
  assert_raises("Cybertrain::RecordNotFound") { Film.destroy(["abc"]) }
  assert_equal [ids[1], ids[2]], [Film.second.id, Film.third.id]
  assert_equal "Race", Film.find_sole_by(title: "Race").title
  assert_equal 1, Film.where(title: "Race").update_all(["year = year + ?, title = ?", 1, "it's \\"])
  assert_equal 1978, Film.where(Film.sanitize_sql_array(["title = ?", "it's \\"])).sole.year
  assert_equal 2, Film.order(:id).limit(2).update_all("year = 1950")
  assert_equal [1, 2], [Film.distinct.where(year: 1950).count(:year), Film.where(year: 1950).count(:year)]
  assert_equal 1, Film.order(year: :asc).limit(2).distinct.count(:year)
  assert_equal 1, Film.upsert({ title: "Up", year: 1 })
  assert_equal 1, Film.upsert({ title: "Up", year: 2 }, unique_by: :title)
  assert_equal 2, Film.find_by!(title: "Up").year
  assert_equal 1, Film.upsert({ id: Film.find_by!(title: "Up").id, title: "Up", year: 3 })
  assert_equal 3, Film.find_by!(title: "Up").year
  assert_equal [], Film.insert({ title: "Up" }, returning: [])
  made = Film.upsert_all([{ title: "Up2" }, { title: "Up3" }], returning: [:id, :title])
  assert_equal ["Up2", "Up3"], made.map { |row| Film.find(row["id"]).title }
  assert_raises("Cybertrain::DB::UniqueViolation") { Film.upsert({ title: "Up" }) }
  2.times { assert_equal 5000, Film.find_or_create_by(id: 5000) { |f| f.title = "Kept" }.id }
  Film.where(id: ids[0]).update_all(year: 41)
  Film.where(id: ids[2]).update_all(year: 41)
  Film.where(year: 41).in_batches(of: 5) do |films|
    Film.where(id: ids[1]).update_all(year: 41)
    assert_equal 2, films.update_all(year: 42)
  end
  assert_equal 41, Film.find(ids[1]).year
  total = Film.count
  seen = Array.new(0) { 0 }
  Film.find_each(batch_size: 2, order: :desc) { |f| seen << f.id }
  assert_equal Film.order(id: :desc).ids, seen
  assert_equal total, Film.in_batches(of: 2).update_all(year: 7)
  Critique.delete_all
  assert_equal 1, Film.destroy_by(title: "Up").size
  assert_equal total - 1, Film.in_batches(of: 2).delete_all
end

Cybertrain::Test.run!
