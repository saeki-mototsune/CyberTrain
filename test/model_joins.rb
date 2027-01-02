require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# joins, left_outer_joins and where.missing / where.associated
# (docs/design.md D148), on the checked-in gen/models files of
# test/fixtures/gen_joins. SQLite is FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: bundle fixtures_c -- other tests define classes of the same names (D143)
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

JOINS_FIXTURE = "test/fixtures/gen_joins"
JOINS_SCHEMA = Cybertrain::Schema.current

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(JOINS_SCHEMA)) }

# The other fixture that test/relation_rails_*.rb load: its schema alone.
EVENTS_FIXTURE = "test/fixtures/gen_events"
require_relative "fixtures/gen_events/db/schema"
EVENTS_SCHEMA = Cybertrain::Schema.current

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

# Asserts that the fixture's gen/models are what gen writes, count files.
def assert_fresh_models(fixture, schema, count)
  infos = Cybertrain::Gen::ModelScan.scan_dir(fixture + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(schema, infos)
  outputs.each { |path, source| assert_equal File.read("#{fixture}/#{path}"), source }
  assert_equal count, outputs.size
  nil
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  assert_fresh_models(JOINS_FIXTURE, JOINS_SCHEMA, 7)
  assert_fresh_models(EVENTS_FIXTURE, EVENTS_SCHEMA, 6)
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

Cybertrain::Test.run!
