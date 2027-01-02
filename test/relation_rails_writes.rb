require "stringio"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# Rails' finders and class-level writes: find with several ids, take, sole,
# second, find_or_create_by! and create_or_find_by where the insert really
# loses to a unique index, first_or_create, destroy_by, touch_all, the forms
# of update_all and upsert, batches and sanitize_sql, on the checked-in
# gen/models files of test/fixtures/gen_joins and gen_events (an enum, a json
# column, a datetime, timestamps). SQLite is FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- it loads the models of two fixtures, whose classes other tests define too (D143)
require_relative "fixtures/gen_joins/db/schema"
WRITE_FILM_TABLES = SchemaTables.create_sql(Cybertrain::Schema.current)
require_relative "fixtures/gen_events/db/schema"
WRITE_EVENT_TABLES = SchemaTables.create_sql(Cybertrain::Schema.current)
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
require_relative "fixtures/gen_events/gen/models/article"
require_relative "fixtures/gen_events/gen/models/comment"
require_relative "fixtures/gen_events/app/models/badge"
require_relative "fixtures/gen_events/app/models/event"
require_relative "fixtures/gen_events/app/models/slot"
require_relative "fixtures/gen_events/app/models/venue"
require_relative "fixtures/gen_events/app/models/article"
require_relative "fixtures/gen_events/app/models/comment"

# The warnings about an order that a walk in batches leaves out.
LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

# A file, so that a second connection can write what the pool's has not seen.
DB_PATH = "/tmp/cybertrain_relation_rails_writes_#{Process.pid}.sqlite3"
Cybertrain::DB.connect(DB_PATH, size: 1)
Cybertrain::DB.with do |c|
  c.exec_script("PRAGMA foreign_keys = OFF;")
  c.exec_script(WRITE_FILM_TABLES)
  c.exec_script(WRITE_EVENT_TABLES)
  c.exec_script("CREATE UNIQUE INDEX films_title ON films (title);")
  c.exec_script("CREATE UNIQUE INDEX articles_title ON articles (title);")
end

# Films 1 Alpha (2001) and 2 Beta (2002) by Acme, 3 Gamma (no year) by none,
# 4 Delta (2001) by Zed. Studios 1 Acme, 2 Zed; critic 1 Ann.
def reset!
  Cybertrain::DB.with do |c|
    %w[films studios critics critiques castings genres articles comments events slots venues].each do |table|
      c.exec_script("DELETE FROM #{table}; DELETE FROM sqlite_sequence WHERE name = '#{table}';")
    end
  end
  Studio.create!(name: "Acme")
  Studio.create!(name: "Zed")
  Critic.create!(name: "Ann")
  Film.create!(studio_id: 1, title: "Alpha", year: 2001)
  Film.create!(studio_id: 1, title: "Beta", year: 2002)
  Film.create!(title: "Gamma")
  Film.create!(studio_id: 2, title: "Delta", year: 2001)
end

# What another process does: a row through a connection of its own.
def rival(sql)
  conn = Cybertrain::DB::Connection.new(DB_PATH)
  conn.exec_script(sql)
  conn.close
end

# SQL a rival commits as soon as the next film is built, that is after
# find_or_create_by found none and before its transaction begins.
BEFORE_BEGIN = Array.new(0) { "" }

class FilmRelation
  def build_record(attrs)
    rival(BEFORE_BEGIN.shift.to_s) unless BEFORE_BEGIN.empty?
    Film.new(attrs)
  end
end

# SQL a rival tries between the validations of an article and its INSERT,
# without waiting for a lock, and what became of it.
BEFORE_INSERT = Array.new(0) { "" }
RIVALS = Array.new(0) { "" }

def rival_now(sql)
  conn = Cybertrain::DB::Connection.new(DB_PATH)
  conn.exec_script("PRAGMA busy_timeout = 0")
  begin
    conn.exec_script(sql)
    RIVALS << "committed"
  rescue Cybertrain::DB::Error => e
    RIVALS << (e.message.include?("locked") ? "locked" : e.message)
  end
  conn.close
end

class Article
  before_save { |_article| rival_now(BEFORE_INSERT.shift.to_s) unless BEFORE_INSERT.empty? }
end

def film_ids(films) = films.map { |f| f.id }

def refused(expected, &blk)
  assert_equal expected, assert_raises("ArgumentError", &blk)
end

def lost(expected, &blk)
  assert_equal expected, assert_raises("Cybertrain::RecordNotFound", &blk)
end

def event(name, more = {})
  Event.create!({ venue_id: 1, name: name, extras: { "k" => 1 } }.merge(more))
end

# ---- find, take, sole ------------------------------------------------------

test "find, destroy and delete cast an id, one or several alike" do
  reset!
  assert_equal [1, 1, 1, 2], [Film.find("01").id, Film.find("1-alpha").id, Film.find(1.0).id, Film.find(" 2").id]
  assert_equal [1], film_ids(Film.find(["01"]))
  assert_equal [2, 1], film_ids(Film.find([" 2", "1.0"]))
  assert_equal [1, 2], film_ids(Film.find([1.0, 2.0]))
  assert_equal [2, 1], film_ids(Film.find("2abc", "1"))
  assert_equal [1], film_ids(Film.find(["1", "01", 1]))
  lost("Couldn't find Film with id=abc") { Film.find("abc") }
  lost("Couldn't find all Films with 'id': (1, 0) (found 1 results, but was looking for 2). " \
       "Couldn't find Film with id 0.") { Film.find(["1", "abc"]) }
  lost("Couldn't find Film without an ID") { Film.find(nil) }
  lost("Couldn't find Film without an ID") { Film.destroy(nil) }
  refused("find: [1] is no id") { Film.find([[1]]) }
  assert_equal [1], film_ids(Film.destroy(["01"]))
  lost("Couldn't find all Films with 'id': (2, 1) (found 1 results, but was looking for 2). " \
       "Couldn't find Film with id 1.") { Film.destroy(["2", "01"]) }
  assert_equal [2, 3, 4], Film.order(:id).ids
  assert_equal [1, 1, 0], [Film.delete(["02"]), Film.delete("3x"), Film.delete(nil)]
  assert_equal [4], Film.ids
end

test "an id outside 64 bits is one no row has" do
  reset!
  ["9223372036854775808", "99999999999999999999", "-99999999999999999999", " 0099999999999999999999x"].each do |id|
    lost("Couldn't find Film with id=#{id}") { Film.find(id) }
    lost("Couldn't find Film with id=#{id}") { Film.destroy(id) }
    lost("Couldn't find all Films with 'id': (1, #{id}) (found 1 results, but was looking for 2). " \
         "Couldn't find Film with id #{id}.") { Film.find([1, id]) }
    lost("Couldn't find all Films with 'id': (#{id}, 98, 2) (found 1 results, but was looking for 3). " \
         "Couldn't find Films with ids #{id}, 98.") { Film.destroy([id, 98, 2, id]) }
    assert_equal [0, false, 0], [Film.delete(id), Film.exists?(id), Film.where(id: id).count]
    refused("a new Film cannot have the id it is asked for by: it is no id") { Film.find_or_create_by(id: id) }
    refused("a new Film cannot have the id it is asked for by: it is no id") { Film.where(id: id).first_or_create }
    refused("find_each: start: takes an id, got #{id.inspect}") { Film.find_each(start: id) { |f| f } }
  end
  [0.0 / 0.0, 1.0 / 0.0, 1e30, -1e30].each do |id|
    assert_raises("Cybertrain::RecordNotFound") { Film.find(id) }
    assert_raises("Cybertrain::RecordNotFound") { Film.find([1, id]) }
    assert_equal 0, Film.delete([id])
  end
  lost("Couldn't find Film with id=9223372036854775807") { Film.find("9223372036854775807") }
  lost("Couldn't find Film with id=-9223372036854775807") { Film.find("-9223372036854775807") }
  assert_equal 1, Film.find("00000000000000000000001").id
  assert_equal 1, Film.delete(["1", "99999999999999999999"])
  assert_equal [2, 3, 4], Film.order(:id).ids
end

test "find of several ids answers the records in the order of the ids, or the relation's" do
  reset!
  assert_equal "Alpha", Film.find(1).title
  assert_equal [3, 1], film_ids(Film.find(3, 1))
  assert_equal [3, 1], film_ids(Film.find([3, 1]))
  assert_equal [1], film_ids(Film.find([1]))
  assert_equal [3, 1], film_ids(Film.find([3, "1", 3, nil]))
  assert_equal [], Film.find([])
  assert_equal [1, 3], film_ids(Film.order(:id).find([3, 1]))
  assert_equal [2], film_ids(Film.offset(1).limit(1).find([1, 2, 3]))
  assert_equal [2], film_ids(Film.order(:id).offset(1).limit(1).find([1, 2, 3]))
  assert_equal [2, 1], film_ids(Studio.find(1).films.find([2, 1]))
end

test "find names the ids it did not find, as Rails" do
  lost("Couldn't find Film with id=99") { Film.find(99) }
  lost("Couldn't find all Films with 'id': (1, 99) (found 1 results, but was looking for 2). " \
       "Couldn't find Film with id 99.") { Film.find(1, 99) }
  lost("Couldn't find all Films with 'id': (98, 1, 99) (found 1 results, but was looking for 3). " \
       "Couldn't find Films with ids 98, 99.") { Film.find([98, 1, 99]) }
  lost("Couldn't find all Films with 'id': (1, 4) (found 1 results, but was looking for 2). " \
       "Couldn't find Film with id 4.") { Studio.find(1).films.find(1, 4) }
  lost("Couldn't find Film without an ID") { Film.find([nil]) }
end

test "take, take!, first!, last!, second and third" do
  assert_equal 4, Film.where(year: 2001).where(studio_id: 2).take.id
  assert_equal 2, Film.order(id: :desc).offset(2).take.id
  assert_equal [4, 3], film_ids(Film.order(id: :desc).take(2))
  assert_equal [], Film.take(0)
  assert Film.none.take.nil?
  assert Film.limit(0).take.nil?
  assert_equal [], Film.where(id: 99).take(2)
  refused("take: the count must not be negative") { Film.take(-1) }
  assert_equal [2, 3], [Film.second.id, Film.third.id]
  assert_equal [3, 2], [Film.order(id: :desc).second.id, Film.order(id: :desc).third.id]
  assert_equal 3, Film.offset(1).second.id
  assert Film.limit(1).second.nil?
  assert Film.where(id: 1).second.nil?
  assert_equal [1, 4, 1], [Film.first!.id, Film.last!.id, Film.where(id: 1).take!.id]
  lost("Couldn't find Film") { Film.where(id: 99).first! }
  lost("Couldn't find Film") { Film.none.last! }
  lost("Couldn't find Film") { Film.where(id: 99).take! }
  kept = Film.where(year: 2001)
  kept.take(1)
  kept.second
  assert_equal [1, 4], film_ids(kept.order(:id).to_a)
end

test "take, second, third and sole read a preloaded association" do
  studio = Studio.includes(:films).order(:id).first
  assert_equal [1, 2], [studio.films.take.id, studio.films.second.id]
  assert studio.films.third.nil?
  assert_equal [1], film_ids(studio.films.take(1))
  assert_raises("Cybertrain::SoleRecordExceeded") { studio.films.sole }
end

test "sole and find_sole_by want one record" do
  assert_equal 2, Film.where(year: 2002).sole.id
  assert_equal 2, Film.find_sole_by(year: 2002).id
  assert_equal 2, Film.find_sole_by("year > ?", 2001).id
  assert_equal 1, Film.where(year: 2001).order(:id).limit(1).sole.id
  lost("Couldn't find Film") { Film.where(year: 1999).sole }
  assert_equal "Wanted only one Film",
               assert_raises("Cybertrain::SoleRecordExceeded") { Film.find_sole_by(year: 2001) }
end

# ---- find or create --------------------------------------------------------

test "find_or_create_by finds, or creates with the relation's own conditions, a block before the save" do
  reset!
  assert_equal 1, Film.find_or_create_by(title: "Alpha") { |f| f.year = 1 }.id
  made = Film.where(year: 1990).find_or_create_by(title: "New") { |f| f.studio_id = 2 }
  assert_equal [5, 1990, 2, false], [made.id, made.year, made.studio_id, made.new_record?]
  assert_equal [1990, 2], [Film.find(5).year, Film.find(5).studio_id]
  assert_equal 5, Film.find_or_create_by!(title: "New").id
  built = Film.where(year: 1980).find_or_initialize_by(title: "Never") { |f| f.studio_id = 1 }
  assert_equal [true, 1980, 1], [built.new_record?, built.year, built.studio_id]
  owned = Studio.find(2).films.find_or_create_by!(title: "Owned")
  assert_equal 2, Film.find(owned.id).studio_id
  # The conditions given stay out of the receiver.
  rel = Film.where(year: 1990)
  rel.find_or_create_by(title: "New")
  assert_equal 1, rel.count
end

test "find_or_create_by answers an invalid record unsaved; the bang raises" do
  reset!
  bad = Event.find_or_create_by(venue_id: 1, name: "")
  assert_equal [true, true], [bad.new_record?, bad.errors.any?]
  assert_equal [true, true], [Event.create_or_find_by(venue_id: 1, name: "").new_record?, Event.none?]
  assert_raises("Cybertrain::RecordInvalid") { Event.find_or_create_by!(venue_id: 1, name: "") }
  assert_raises("Cybertrain::RecordInvalid") { Event.create_or_find_by!(venue_id: 1, name: "") }
  assert_raises("Cybertrain::RecordInvalid") { Event.where(venue_id: 1).first_or_create!(name: "") }
  assert Event.where(venue_id: 1).first_or_create(name: "").new_record?
  assert_equal 0, Event.count
end

test "create_or_find_by answers the row that a unique index protects" do
  reset!
  assert_equal [1, 2001], [Film.create_or_find_by(title: "Alpha").id, Film.create_or_find_by!(title: "Alpha").year]
  assert_equal 4, Film.count
  made = Film.create_or_find_by(title: "Fresh") { |f| f.year = 1970 }
  assert_equal [1970, 5], [Film.find(made.id).year, Film.count]
  # The row is another one's under these conditions.
  lost("Couldn't find Film") { Film.where(year: 1).create_or_find_by(title: "Alpha") }
end

test "create_or_find_by inside a transaction loses its insert alone" do
  reset!
  Film.transaction do
    Film.create!(title: "Before")
    assert_equal 1, Film.create_or_find_by(title: "Alpha").id
    assert_equal 2, Film.create_or_find_by!(title: "Beta") { |f| Studio.create!(name: "Undone") }.id
    Film.create!(title: "After")
  end
  assert_equal ["Alpha", "Beta", "Gamma", "Delta", "Before", "After"], Film.order(:id).pluck_str(:title)
  assert_equal 2, Studio.count
end

test "find_or_create_by that loses a race answers the winner's row" do
  reset!
  BEFORE_BEGIN << "INSERT INTO films (title, year) VALUES ('Race', 1977)"
  found = Film.find_or_create_by(title: "Race") { |f| f.year = 1 }
  assert_equal [1977, false], [found.year, found.new_record?]
  BEFORE_BEGIN << "INSERT INTO films (title, year) VALUES ('Race2', 1978)"
  assert_equal 1978, Film.find_or_create_by!(title: "Race2").year
  assert_equal [6, 0], [Film.count, BEFORE_BEGIN.size]
end

test "a write of another process waits for one with a uniqueness validation, instead of locking it out" do
  reset!
  RIVALS.clear
  studio = "INSERT INTO studios (name) VALUES ('Rival')"
  body = "long enough to be valid"
  BEFORE_INSERT << studio
  assert_equal false, Article.find_or_create_by(title: "One") { |a| a.body = body }.new_record?
  BEFORE_INSERT << studio
  assert_equal false, Article.find_or_create_by!(title: "Two") { |a| a.body = body }.new_record?
  BEFORE_INSERT << studio
  assert_equal false, Article.create_or_find_by(title: "Three", body: body).new_record?
  BEFORE_INSERT << studio
  assert_equal false, Article.create_or_find_by!(title: "Four", body: body).new_record?
  assert_equal ["locked", "locked", "locked", "locked"], RIVALS
  assert_equal [4, 2], [Article.count, Studio.count]
  # The validation sees the row there is, as in Rails.
  assert_equal [true, true], [Article.create_or_find_by(title: "One", body: body).new_record?, Article.count == 4]
  assert_raises("Cybertrain::RecordInvalid") { Article.create_or_find_by!(title: "One", body: body) }
end

test "what finds or creates takes a Hash, whether the row is there or not" do
  reset!
  refused("find_or_create_by takes a Hash of attributes") { Film.find_or_create_by("title = 'Alpha'") }
  refused("find_or_create_by takes a Hash of attributes") { Film.find_or_create_by("title = 'Nope'") }
  refused("find_or_create_by! takes a Hash of attributes") { Film.find_or_create_by!(["title = ?", "Alpha"]) }
  refused("find_or_initialize_by takes a Hash of attributes") { Film.find_or_initialize_by("title = 'Alpha'") }
  refused("create_or_find_by takes a Hash of attributes") { Film.create_or_find_by("title = 'Alpha'") }
  refused("create_or_find_by! takes a Hash of attributes") { Film.create_or_find_by!(nil) }
  assert_equal 4, Film.count
end

test "first_or_create, first_or_create! and first_or_initialize" do
  reset!
  assert_equal 2, Film.where(year: 2002).first_or_create(title: "Other").id
  made = Film.where(year: 1960).first_or_create(title: "Sixty") { |f| f.studio_id = 2 }
  assert_equal [1960, "Sixty", 2], [Film.find(made.id).year, made.title, made.studio_id]
  assert_equal "Fifty", Film.where(year: 1950).first_or_create!(title: "Fifty").title
  built = Film.where(year: 1940).first_or_initialize(title: "Forty") { |f| f.studio_id = 1 }
  assert_equal [true, 1940, 1], [built.new_record?, built.year, built.studio_id]
  assert Film.where(year: 1930).first_or_initialize.new_record?
  # A unique index is not looked for, as in Rails.
  assert_raises("Cybertrain::DB::UniqueViolation") { Film.where(year: 1).first_or_create(title: "Alpha") }
end

test "a record made for an id keeps it, so the next call finds it" do
  reset!
  2.times { assert_equal [77, "x"], [Film.find_or_create_by(id: 77) { |f| f.title = "x" }.id, Film.find(77).title] }
  2.times { assert_equal 9, Film.where(id: 9).first_or_create(title: "nine").id }
  2.times { assert_equal 12, Film.where(id: 12).first_or_create!(title: "twelve").id }
  2.times { assert_equal 13, Film.create_or_find_by(id: "13").id }
  assert_equal [1, 2, 3, 4, 9, 12, 13, 77], Film.order(:id).ids
  built = Film.find_or_initialize_by(id: 80)
  assert_equal [80, true, false], [built.id, built.new_record?, Film.exists?(80)]
  built.title = "eighty"
  assert built.save
  assert_equal ["eighty", false], [Film.find(80).title, built.changed?]
  built.update!(title: "80")
  assert_equal ["80", 80], [Film.find(80).title, built.id]
  # The next one gets its id from the database again.
  assert_equal 81, Film.create!(title: "next").id
  refused("a new Film cannot have the id it is asked for by: it is no id") { Film.find_or_create_by(id: "abc") }
  refused("a new Film cannot have the id it is asked for by: it is no id") { Film.where(id: "abc").first_or_create }
  assert_equal 10, Film.count
end

test "what a new record starts with follows the relation" do
  reset!
  assert_equal 5, Film.where(year: 5).dup.build.year
  assert_equal 7, Film.where(year: 5).merge(Film.where(year: 7)).build.year
  either = Film.where(year: 5, studio_id: 1).or(Film.where(year: 5, studio_id: 2)).build
  assert_equal [5, nil], [either.year, either.studio_id]
  films = Studio.find(2).films
  assert_equal 2, films.invert_where.build(title: "x").studio_id
  assert_equal 2, Studio.find(2).films.unscope(:where).build(title: "x").studio_id
  assert_equal 2, Studio.find(2).films.where(studio_id: 1).first_or_create!(title: "Kept").studio_id
  assert_equal 2, Studio.find(2).films.where(year: 3).dup.build.studio_id
end

# ---- writes ----------------------------------------------------------------

test "destroy_by runs the callbacks, delete_by none; destroy, delete and update by id" do
  reset!
  3.times { |i| Article.create!(title: "a#{i}", body: "long enough") }
  Article.find(1).comments.create!(commenter: "c", body: "long enough")
  assert_equal ["a0"], Article.destroy_by(title: "a0").map { |a| a.title }
  assert_equal 1, Article.delete_by("title = ?", "a1")
  assert_equal [], Article.destroy_by(title: "none").map { |a| a.title }
  assert_equal 1, Film.destroy(1).id
  assert_equal [2, 3], film_ids(Film.destroy([2, 3]))
  lost("Couldn't find Film with id=1") { Film.destroy(1) }
  assert_equal [1, 0], [Film.delete(4), Film.delete(4)]
  reset!
  assert_equal 2, Film.delete([1, 2, 99])
  changed = Film.update(3, title: "Gamma!", year: "1999")
  assert_equal ["Gamma!", 1999], [Film.find(3).title, changed.year]
  event("e")
  assert_equal true, Event.update(1, name: "").errors.any?
  assert_equal "e", Event.find(1).name
  refused("update takes one id; for several records write find(ids).each { |record| record.update(...) }") do
    Film.update([3, 4], year: 1)
  end
end

test "touch_all writes the timestamp and the columns named" do
  reset!
  2.times { |i| Article.create!(title: "a#{i}", body: "long enough") }
  at = Time.utc(2030, 1, 2, 3, 4, 5)
  assert_equal 2, Article.touch_all(time: at)
  assert_equal [at.to_i, at.to_i], Article.order(:id).to_a.map { |a| a.updated_at.to_i }
  assert_equal 1, Article.where(id: 1).touch_all(:created_at, time: at)
  assert_equal at.to_i, Article.find(1).created_at.to_i
  assert_equal 1, Article.where(id: 1).touch_all
  assert Article.find(1).updated_at.to_i < at.to_i
  event("e")
  assert_equal 1, Event.touch_all(:doors_at, time: at)
  assert_equal at.to_i, Event.find(1).doors_at.to_i
  refused("touch_all: events has no updated_at; name the columns to touch") { Event.touch_all }
  refused("touch_all: \"nope\" is not a column of articles") { Article.touch_all(:nope) }
  assert_equal 0, Article.none.touch_all
end

test "update_all takes SQL, SQL with values and Arel.sql beside a Hash" do
  reset!
  assert_equal 2, Film.where(studio_id: 1).update_all("year = year + 1")
  assert_equal [2002, 2003], Film.where(studio_id: 1).order(:id).pluck_int(:year)
  assert_equal 1, Film.where(id: 1).update_all(["year = year + ?, title = ?", 8, "it's"])
  assert_equal [2010, "it's"], [Film.find(1).year, Film.find(1).title]
  assert_equal 1, Film.where(id: 1).update_all(["year = :y", { y: 5 }])
  assert_equal 1, Film.where(id: 1).update_all(year: Arel.sql("year * 2"))
  assert_equal 10, Film.find(1).year
  assert_equal 1, Film.where(id: 1).update_all(Arel.sql("year = 11"))
  assert_equal 1, Film.order(id: :desc).limit(1).update_all("year = 12")
  assert_equal [11, 12], [Film.find(1).year, Film.find(4).year]
  refused("update_all: 1 value for 2 placeholders in \"year = ?, title = ?\"") do
    Film.update_all(["year = ?, title = ?", 1])
  end
  refused("update_all: an Array starts with its SQL String") { Film.update_all([1, 2]) }
  refused("update_all takes a Hash of columns, SQL, or an Array of SQL and its values") { Film.update_all(1) }
end

test "count of a column leaves the NULLs out" do
  reset!
  assert_equal [4, 3, 2], [Film.count, Film.count(:year), Film.distinct.count(:year)]
  assert_equal [4, 4, 0], [Film.count(:all), Film.count("*"), Film.none.count(:year)]
  assert_equal 1, Film.order(id: :desc).limit(2).count(:year)
  assert_equal 2, Film.distinct.limit(3).count(:year)
  assert_equal 1, Film.count(Arel.sql("CASE WHEN year = 2002 THEN 1 END"))
  Critique.create!(film_id: 1, critic_id: 1, stars: 5)
  Critique.create!(film_id: 1, critic_id: 1)
  assert_equal [1, 2], [Film.joins(:critiques).count("critiques.stars"), Film.joins(:critiques).count(:year)]
  assert_equal 1, Film.joins(:critiques).distinct.count("films.id")
  refused("count: \"year; x\" is not a column name (mark raw SQL as such: count(Arel.sql(\"...\")))") do
    Film.count("year; x")
  end
end

test "insert and upsert write one row" do
  reset!
  assert_equal [5], Film.insert({ title: "In", year: "1" }).map { |row| row["id"] }
  assert_equal [], Film.insert({ title: "In" })
  assert_raises("Cybertrain::DB::UniqueViolation") { Film.insert!({ title: "In" }) }
  assert_equal 1, Film.upsert({ title: "Up", year: "1" })
  up = Film.find_by!(title: "Up").id
  assert_equal 1, Film.upsert({ title: "Up", year: 2 }, unique_by: :title)
  assert_equal 1, Film.upsert({ id: up, title: "Up2" })
  assert_equal ["Up2", 2], [Film.find(up).title, Film.find(up).year]
  assert_equal 1, Film.upsert({ title: "Up2", year: 3, studio_id: 2 }, unique_by: [:title], update_only: :studio_id)
  assert_equal [2, 2], [Film.find(up).year, Film.find(up).studio_id]
  assert_equal 0, Film.upsert({ title: "Up2", year: 3 }, conflict: [:title])
  Article.upsert({ title: "t", body: "one" })
  first = Article.first!
  assert_equal [false, false], [first.created_at.nil?, first.updated_at.nil?]
  Article.where(id: first.id).touch_all(:created_at, time: Time.utc(2000, 1, 1))
  Article.upsert({ title: "t", body: "two" }, unique_by: :title)
  again = Article.sole
  assert_equal ["two", 2000], [again.body, again.created_at.year]
  assert again.updated_at.year > 2000
  assert_equal 1, Event.upsert({ venue_id: 1, name: "e", state: "published", extras: { "a" => [1] } })
  assert_equal ["published", 1], [Event.last!.state, Event.last!.extras["a"][0]]
  refused("upsert: update: goes with conflict:") { Film.upsert({ title: "x" }, update: { year: "1" }) }
  refused("upsert: conflict: goes with update:, not with unique_by:, update_only:, on_duplicate: or returning:") do
    Film.upsert({ title: "x" }, conflict: [:title], unique_by: :title)
  end
  refused("upsert: nope is not a column of this table") { Film.upsert({ nope: 1 }) }
end

test "a Date goes into a datetime column as its midnight, a Time into a date one as its day" do
  reset!
  rec = event("e", { doors_at: Date.new(2026, 5, 6), held_on: Time.utc(2026, 7, 8, 23, 59) })
  found = Event.find(rec.id)
  assert_equal [Time.utc(2026, 5, 6).to_i, "2026-07-08"], [found.doors_at.to_i, found.held_on.to_s]
  found.update!(doors_at: DateTime.new(2026, 5, 6, 7, 8, 9), held_on: DateTime.new(2026, 1, 2, 3))
  assert_equal [Time.utc(2026, 5, 6, 7, 8, 9).to_i, "2026-01-02"], [found.doors_at.to_i, found.held_on.to_s]
end

test "a date and a datetime writer cast at once, and the same value again is no change" do
  reset!
  rec = event("e")
  rec.held_on = Time.utc(2026, 7, 8, 23, 59)
  rec.doors_at = Date.new(2026, 5, 6)
  assert_equal ["2026-07-08", Time.utc(2026, 5, 6).to_i], [rec.held_on.to_s, rec.doors_at.to_i]
  rec.save!
  found = Event.find(rec.id)
  assert_equal ["2026-07-08", Time.utc(2026, 5, 6).to_i], [found.held_on.to_s, found.doors_at.to_i]
  assert_equal 1, Event.where(held_on: Date.new(2026, 7, 8)).count
  rec.held_on = Time.utc(2026, 7, 8, 1)
  rec.doors_at = Date.new(2026, 5, 6)
  found.held_on = "2026-07-08"
  found.doors_at = "2026-05-06"
  assert_equal [false, false], [rec.changed?, found.changed?]
  found.held_on = nil
  found.doors_at = nil
  found.save!
  assert_equal [nil, nil], [Event.find(rec.id).held_on, Event.find(rec.id).doors_at]
  found.update!(held_on: "2026-05-06 10:00:00")
  assert_equal "2026-05-06", Event.find(rec.id).held_on.to_s
  found.held_on = "2026-05-07T10:00"
  assert_equal ["2026-05-07", true], [found.held_on.to_s, found.valid?]
  found.held_on = "no day"
  assert_equal [nil, false], [found.held_on, found.valid?]
end

# ---- batches ---------------------------------------------------------------

test "find_each and find_in_batches walk by id, either way, between start and finish" do
  reset!
  seen = Array.new(0) { 0 }
  Film.order(title: :desc).find_each(batch_size: 3) { |f| seen << f.id }
  assert_equal [1, 2, 3, 4], seen
  seen.clear
  Film.find_each(batch: 2, order: :desc) { |f| seen << f.id }
  assert_equal [4, 3, 2, 1], seen
  seen.clear
  Film.find_each(start: 2, finish: "3") { |f| seen << f.id }
  Film.find_each(start: 3, finish: 2, order: :desc, batch_size: 1) { |f| seen << f.id }
  assert_equal [2, 3, 3, 2], seen
  seen.clear
  Film.offset(1).limit(2).find_each(batch_size: 1) { |f| seen << f.id }
  assert_equal [2, 3], seen
  sizes = Array.new(0) { 0 }
  Film.includes(:studio).find_in_batches(batch_size: 3) { |films| sizes << films.size }
  assert_equal [3, 1], sizes
  Film.find_in_batches(batch_size: 2) { |films| sizes << films.size }
  assert_equal [3, 1, 2, 2], sizes
  refused("find_each: batch must be at least 1 (got 0)") { Film.find_each(batch_size: 0) { |f| f } }
  refused("find_each: order: is :asc or :desc, got :up") { Film.find_each(order: :up) { |f| f } }
  numbered = Array.new(0) { "" }
  Film.find_each(batch_size: 3).with_index(1) { |f, n| numbered << "#{n}:#{f.id}" }
  Film.where(id: 2..).find_in_batches(batch_size: 2).each_with_index { |films, n| numbered << "#{n}=#{films.size}" }
  assert_equal ["1:1", "2:2", "3:3", "4:4", "0=2", "1=1"], numbered
  assert_equal [1, 2, 3, 4], Film.find_each.map { |f| f.id }
end

test "in_batches yields relations, and writes without a block" do
  reset!
  seen = Array.new(0) { "" }
  Film.where(year: 2001).in_batches(of: 1) { |films| seen << films.pluck_str(:title).join(",") }
  Film.in_batches(of: 3, order: :desc) { |films| seen << films.order(:id).ids.join(",") }
  assert_equal ["Alpha", "Delta", "2,3,4", "1"], seen
  assert_equal 4, Film.in_batches(of: 3).update_all(year: 1)
  assert_equal 4, Film.in_batches(of: 3).update_all("year = year + 1")
  assert_equal [2, 2, 2, 2], Film.pluck_int(:year)
  # The rows leave the condition as they are written.
  assert_equal 4, Film.where(year: 2).in_batches(of: 1).update_all(year: 3)
  Film.where(year: 3).in_batches(of: 1) { |films| films.update_all(year: 4) }
  assert_equal 4, Film.where(year: 4).count
  assert_equal 2, Film.where("id > ?", 2).in_batches(of: 1).delete_all
  assert_equal 1, Film.limit(1).in_batches(of: 5).destroy_all
  assert_equal [2], Film.ids
  Article.create!(title: "a", body: "long enough")
  assert_equal 1, Article.in_batches.touch_all(time: Time.utc(2031, 1, 1))
  assert_equal 2031, Article.first!.updated_at.year
  names = Array.new(0) { "" }
  Film.in_batches(of: 1).each_record { |f| names << f.title.to_s }
  Film.in_batches(of: 1).each { |films| names << films.count.to_s }
  assert_equal ["Beta", "1"], names
  refused("in_batches: batch must be at least 1 (got 0)") { Film.in_batches(of: 0) }
end

test "in_batches counts a row once for each row that a join finds, as Rails" do
  reset!
  [1, 1, 1, 2, 3].each { |id| Critique.create!(film_id: id, critic_id: 1) }
  seen = Array.new(0) { "" }
  Film.joins(:critiques).in_batches(of: 2) { |films| seen << films.order(:id).ids.join(",") }
  Film.joins(:critiques).distinct.in_batches(of: 2) { |films| seen << films.order(:id).ids.join(",") }
  assert_equal ["1,1,1", "2,3", "1,2", "3"], seen
  assert_equal 3, Film.joins(:critiques).in_batches(of: 2).update_all(year: 7)
end

test "a batch holds the rows it read and no other that comes to match" do
  reset!
  Film.where(year: 2001).in_batches(of: 2) do |films|
    Film.where(id: 2).update_all(year: 2001)
    assert_equal 2, films.update_all(year: 9)
  end
  assert_equal [9, 2001, nil, 9], Film.order(:id).to_a.map { |f| f.year }
  Film.offset(1).limit(2).in_batches(of: 5) { |films| assert_equal [2, 3], films.order(:id).ids }
  Film.joins(:studio).in_batches(of: 5) do |films|
    Film.where(id: 3).update_all(studio_id: 1)
    assert_equal [1, 2, 4], films.order(:id).ids
  end
  # The bare table goes by the range of ids, as in Rails.
  Film.in_batches(of: 5) { |films| assert films.bound_sql__sql.include?("BETWEEN") }
  Film.where(year: 9).in_batches(of: 5) { |films| refute films.bound_sql__sql.include?("BETWEEN") }
end

test "in_batches.each_record goes by id, down with order: :desc" do
  reset!
  seen = Array.new(0) { 0 }
  Film.in_batches(of: 2, order: :desc).each_record { |f| seen << f.id }
  assert_equal [4, 3, 2, 1], seen
  seen.clear
  Film.order(title: :desc).in_batches(of: 3).each_record { |f| seen << f.id }
  assert_equal [1, 2, 3, 4], seen
end

test "in_batches.each_with_index and map" do
  reset!
  seen = Array.new(0) { "" }
  Film.in_batches(of: 3).each_with_index { |films, at| seen << "#{at}: #{films.order(:id).ids.join(",")}" }
  assert_equal ["0: 1,2,3", "1: 4"], seen
  assert_equal [3, 1], Film.in_batches(of: 3).map { |films| films.count }
  refused("in_batches.map takes a block") { Film.in_batches.map }
end

def order_warnings = LOG.string.scan("Scoped order is ignored: ").size

test "a walk in batches says once that it leaves the order out" do
  reset!
  before = order_warnings
  Film.find_each(batch_size: 1) { |f| f }
  Film.in_batches(of: 1) { |films| films }
  assert_equal before, order_warnings
  Film.order(:title).find_each(batch_size: 1) { |f| f }
  assert_equal before + 1, order_warnings
  assert LOG.string.include?("WARN Scoped order is ignored: find_each goes by id (order: :asc or :desc)")
  Film.order(:title).limit(2).find_in_batches(batch_size: 1) { |films| films }
  assert_equal before + 2, order_warnings
  Film.order(:title).in_batches(of: 1).update_all(year: 1)
  assert_equal before + 3, order_warnings
end

# ---- sanitize --------------------------------------------------------------

test "sanitize_sql_like, sanitize_sql_array and sanitize_sql" do
  reset!
  assert_equal "50\\%\\_\\\\", Film.sanitize_sql_like("50%_\\")
  assert_equal "50!%!!\\", Film.sanitize_sql_like("50%!\\", "!")
  assert_equal "title = 'it''s ?' AND id IN (1, 2) AND x IS NULL AND '?' = 1.5",
               Film.sanitize_sql_array(["title = ? AND id IN (?) AND x IS ? AND '?' = ?", "it's ?", [1, 2], nil, 1.5])
  assert_equal "a = 1 AND b = '2026-01-02 03:04:05'",
               Film.sanitize_sql(["a = :a AND b = :b", { a: true, b: Time.utc(2026, 1, 2, 3, 4, 5) }])
  assert_equal ["year = 1", ""], [Film.sanitize_sql("year = 1"), Film.sanitize_sql(nil)]
  assert_equal ["Alpha"], Film.where(Film.sanitize_sql_array(["title = ?", "Alpha"])).pluck_str(:title)
  refused("sanitize_sql_array: 0 values for 1 placeholder in \"a = ?\"") { Film.sanitize_sql_array(["a = ?"]) }
  refused("sanitize_sql_array: a String with a NUL character") { Film.sanitize_sql_array(["a = ?", "x\0y"]) }
  refused("sanitize_sql_array: NaN is not a number SQL can hold") { Film.sanitize_sql_array(["a = ?", 0.0 / 0.0]) }
end

Cybertrain::Test.run!
Cybertrain::DB.disconnect
["", "-wal", "-shm"].each { |tail| File.delete(DB_PATH + tail) if File.exist?(DB_PATH + tail) }
