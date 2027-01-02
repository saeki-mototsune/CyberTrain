require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# The values a `where` Hash, a condition String and a condition Array take,
# as Rails' (docs/design.md D43): records, Arrays with nil, Ranges of Time,
# Date, Float and String, subqueries, an association's name, named
# placeholders and expanded lists. On the checked-in gen/models files of two
# fixtures: gen_events's Event (an enum, a float, a date, a datetime, a json
# column and a belongs_to) and gen_poly's polymorphic Comment and Note.
# SQLite is FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
# cybertrain-test: bundle fixtures_b -- other tests define classes of the same names (D143)
require_relative "fixtures/gen_events/db/schema"
AGENT_TABLES = SchemaTables.create_sql(Cybertrain::Schema.current)
require_relative "fixtures/gen_poly/db/schema"
POLY_TABLES = SchemaTables.create_sql(Cybertrain::Schema.current)
require_relative "fixtures/gen_events/gen/models/badge"
require_relative "fixtures/gen_events/gen/models/event"
require_relative "fixtures/gen_events/gen/models/slot"
require_relative "fixtures/gen_events/gen/models/venue"
require_relative "fixtures/gen_events/app/models/badge"
require_relative "fixtures/gen_events/app/models/event"
require_relative "fixtures/gen_events/app/models/slot"
require_relative "fixtures/gen_events/app/models/venue"
require_relative "fixtures/gen_poly/gen/models/comment"
require_relative "fixtures/gen_poly/gen/models/note"
require_relative "fixtures/gen_poly/gen/models/photo"
require_relative "fixtures/gen_poly/gen/models/post"
require_relative "fixtures/gen_poly/app/models/comment"
require_relative "fixtures/gen_poly/app/models/note"
require_relative "fixtures/gen_poly/app/models/photo"
require_relative "fixtures/gen_poly/app/models/post"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  c.exec_script("PRAGMA foreign_keys = OFF;")
  # gen_poly's comments, not gen_events's.
  c.exec_script(AGENT_TABLES.sub("CREATE TABLE \"comments\"", "CREATE TABLE \"agent_comments\""))
  c.exec_script(POLY_TABLES)
end

NOON = Time.utc(2026, 10, 1, 12, 0, 0)
DAY = 86_400

def an_event(venue, name, state, score, held_on, doors_at)
  Event.create!(venue: venue, name: name, state: state, score: score, held_on: held_on, doors_at: doors_at, extras: {})
end

# Hall has events 1 and 2, Club event 3; a row with venue_id 0 stands for a
# key that points nowhere.
def seed_events
  Cybertrain::DB.with do |c|
    c.exec_script("DELETE FROM events; DELETE FROM venues; DELETE FROM slots; DELETE FROM sqlite_sequence;")
  end
  hall = Venue.create!(name: "Hall")
  club = Venue.create!(name: "Club")
  an_event(hall, "one", "draft", 1.5, Date.new(2026, 10, 1), NOON)
  an_event(hall, "two", "published", 2.5, Date.new(2026, 10, 2), NOON + DAY)
  an_event(club, "three", "draft", nil, nil, nil)
  Cybertrain::DB.with { |c| c.exec_script("INSERT INTO events (venue_id, name, extras) VALUES (0, 'lost', '{}');") }
  Slot.create!(event_id: 1, title: "a", minutes: 10)
  Slot.create!(event_id: 1, title: "b", minutes: 20)
  Slot.create!(event_id: 3, title: "c", minutes: 30)
  nil
end

def seed_poly
  Cybertrain::DB.with do |c|
    c.exec_script("DELETE FROM comments; DELETE FROM notes; DELETE FROM photos; DELETE FROM posts; " \
                  "DELETE FROM sqlite_sequence;")
  end
  post = Post.create!(title: "p1")
  Post.create!(title: "p2")
  photo = Photo.create!(url: "u1")
  Comment.create!(body: "on p1", commentable: post)
  Comment.create!(body: "on u1", commentable: photo)
  Comment.create!(body: "on p2", commentable: Post.find(2))
  Note.create!(body: "on p1", notable: post)
  Note.create!(body: "loose")
  nil
end

def names(rel) = rel.order(:id).to_a.map { |e| e.name }
def bodies(rel) = rel.order(:id).to_a.map { |c| c.body }

def refused(expected, &blk)
  assert_equal expected, assert_raises("ArgumentError", &blk)
end

# ---- records --------------------------------------------------------------

test "where(association: record) compares the key" do
  seed_events
  hall = Venue.find(1)
  rel = Event.where(venue: hall)
  assert_equal "SELECT * FROM `events` WHERE `venue_id` = ?", rel.bound_sql__sql
  assert_equal [1], rel.binds
  assert_equal ["one", "two"], names(rel)
  assert_equal ["three", "lost"], names(Event.where.not(venue: hall))
  assert_equal ["one", "two", "three"], names(Event.where(venue: [hall, Venue.find(2)]))
  assert_equal ["one", "two"], names(Event.where(venue: 1))
  assert_equal [], names(Event.where(venue: nil))
  assert_equal "one", Event.find_by!(venue: hall).name
  assert_nil Event.find_by(venue: nil)
  assert Event.exists?(venue: hall)
  refute Event.exists?(venue: hall, name: "three")
end

test "an unsaved record matches no row, not the rows without a key" do
  seed_events
  seed_poly
  assert_equal [], names(Event.where(venue: Venue.new(name: "x")))
  assert_equal [], names(Event.where(venue: [Venue.new, Venue.new]))
  assert_equal ["one", "two"], names(Event.where(venue: [Venue.new, Venue.find(1)]))
  assert_equal 4, Event.where.not(venue: Venue.new).count
  assert_equal [], bodies(Note.where(notable: Post.new))
  assert_equal [], bodies(Note.where(notable: [Post.new]))
  assert_equal ["on p1"], bodies(Note.where(notable: [Post.new, Post.find(1)]))
  assert_equal 2, Note.where.not(notable: Post.new).count
  refute Event.exists?(venue: Venue.new)
  assert_equal 0, Event.where("venue_id = ?", Venue.new).count
end

test "a record of another model, or a record under a column, is refused" do
  seed_events
  seed_poly
  refused("where: venue takes Venue (a record, an Array of them, a Relation or nil), not Slot") do
    Event.where(venue: Slot.find(1))
  end
  refused("where: venue takes Venue (a record, an Array of them, a Relation or nil), not Slot") do
    Event.where(venue: [Venue.find(1), Slot.find(1)])
  end
  refused("where: venue takes Venue (a record, an Array of them, a Relation or nil), not Slot") do
    Event.where(venue: Slot.where(minutes: 10))
  end
  refused("where: commentable takes Photo or Post (a record, an Array of them, a Relation or nil), not Note") do
    Comment.where(commentable: Note.find(1))
  end
  refused("where: id takes a value, not a Venue; write id: record.id, or the association's name") do
    Event.where(id: Venue.find(1))
  end
  refused("where: slots is no belongs_to of Event; write joins(:slots).where(slots: { ... })") do
    Event.where(slots: Slot.find(1))
  end
end

test "a list holds values: a Relation, an Array or a Hash in it is refused, and leaves nothing behind" do
  seed_events
  seed_poly
  list = "where: venue_id takes no Relation inside an Array; give it by itself"
  refused(list) { Event.where(venue: [Venue.where(name: "Hall")]) }
  refused(list) { Event.where.not(venue: [Venue.find(1), Venue.where(name: "Hall")]) }
  refused("where: notable_id takes no Relation inside an Array; give it by itself") { Note.where(notable: [Post.all]) }
  refused("where: id takes no Array inside an Array") { Event.where(id: [[1, 2]]) }
  refused("where: id takes no Array inside an Array") { Event.where.not(id: [[1, 2]]) }
  refused("where: id takes no Hash inside an Array") { Event.where.not(id: [1, { a: 1 }]) }
end

test "a condition that raises leaves the relation as it was" do
  seed_events
  rel = Event.where(state: "draft")
  before = [rel.bound_sql__sql, rel.binds.dup, rel.where_columns__where.dup, rel.where_bind_counts__where.dup]
  same = -> {
    assert_equal before, [rel.bound_sql__sql, rel.binds.dup, rel.where_columns__where.dup, rel.where_bind_counts__where.dup]
    assert_equal ["one", "three", "lost"], names(rel.dup)
    assert_equal "draft", Cybertrain::Cast.str(rel.create_with_attrs["state"])
    assert_equal 1, rel.create_with_attrs.size
  }
  assert_raises("ArgumentError") { rel.where(name: "x", state: "published", extras: "{}") }
  same.call
  assert_raises("ArgumentError") { rel.where.not(name: "one", extras: "{}") }
  same.call
  assert_raises("ArgumentError") { rel.where(state: ["draft", "nonsense"]) }
  same.call
  assert_raises("ArgumentError") { rel.where.not(id: [1, 2], state: ["draft", "nonsense"]) }
  same.call
  assert_raises("ArgumentError") { rel.where_between(:state, "draft", "nonsense") }
  same.call
  assert_raises("ArgumentError") { rel.where("id IN (?) AND name = ?", [1, 2]) }
  same.call
end

test "a record in a list under a plain column is its id, whatever its model, as in Rails" do
  seed_events
  assert_equal ["two"], names(Event.where(id: [Slot.find(2)]))
  assert_equal ["one"], names(Event.where(venue_id: [Slot.find(1), nil], name: "one"))
end

test "find_or_create_by, find_or_initialize_by and build set the association" do
  seed_events
  seed_poly
  club = Venue.find(2)
  assert_equal 3, Event.find_or_create_by(venue: club, name: "three").id
  made = Event.find_or_create_by(venue: club, name: "new")
  assert made.persisted?
  assert_equal 2, made.venue_id
  assert_equal 2, Event.find_or_initialize_by(venue: club, name: "later").venue_id
  assert_equal 2, Event.where(venue: club).build(name: "built").venue_id
  photo = Photo.find(1)
  assert_equal 2, Comment.find_or_create_by(commentable: photo, body: "on u1").id
  comment = Comment.find_or_create_by(commentable: photo, body: "again")
  assert comment.persisted?
  assert_equal ["Photo", 1], [comment.commentable_type, comment.commentable_id]
  built = Comment.where(commentable: Post.find(2)).build(body: "b")
  assert_equal ["Post", 2], [built.commentable_type, built.commentable_id]
end

test "a polymorphic association compares the type and the key" do
  seed_poly
  post = Post.find(1)
  photo = Photo.find(1)
  rel = Comment.where(commentable: post)
  assert_equal "SELECT * FROM `comments` WHERE `commentable_type` = ? AND `commentable_id` = ?", rel.bound_sql__sql
  assert_equal ["Post", 1], rel.binds
  assert_equal ["on p1"], bodies(rel)
  assert_equal ["on u1", "on p2"], bodies(Comment.where.not(commentable: post))
  assert_equal ["on p1", "on p2"], bodies(Comment.where(commentable: [post, Post.find(2)]))
  mixed = Comment.where(commentable: [post, photo, Post.find(2)]).where(body: ["on p1", "on u1"])
  assert_equal "SELECT * FROM `comments` WHERE ((`commentable_type` = ? AND `commentable_id` IN (?, ?)) OR " \
               "(`commentable_type` = ? AND `commentable_id` IN (?))) AND `body` IN (?, ?)", mixed.bound_sql__sql
  assert_equal ["Post", 1, 2, "Photo", 1, "on p1", "on u1"], mixed.binds
  assert_equal ["on p1", "on u1"], bodies(mixed)
  assert_equal ["on u1"], bodies(Comment.where(commentable: Photo.where(url: "u1")))
  assert_equal ["loose"], bodies(Note.where(notable: nil))
  assert_equal ["on p1", "loose"], bodies(Note.where(notable: [nil, post]))
  assert_equal [], bodies(Note.where(notable: []))
  assert_equal "on p1", Note.find_by!(notable: post).body
  assert Note.exists?(notable: post)
end

# ---- Ranges and Arrays ------------------------------------------------------

test "a Range of Time, Date, Float and String, closed, half-open and open" do
  seed_events
  assert_equal "SELECT * FROM `events` WHERE `doors_at` BETWEEN ? AND ?", Event.where(doors_at: NOON..(NOON + DAY)).bound_sql__sql
  assert_equal ["2026-10-01 12:00:00", "2026-10-02 12:00:00"], Event.where(doors_at: NOON..(NOON + DAY)).binds
  assert_equal ["one", "two"], names(Event.where(doors_at: NOON..(NOON + DAY)))
  assert_equal ["one"], names(Event.where(doors_at: NOON...(NOON + DAY)))
  assert_equal ["two"], names(Event.where(doors_at: (NOON + 1)..))
  assert_equal ["one"], names(Event.where(doors_at: ..NOON))
  assert_equal [], names(Event.where(doors_at: ...NOON))
  first = Date.new(2026, 10, 1)
  assert_equal ["one", "two"], names(Event.where(held_on: first..(first + 1)))
  assert_equal ["one"], names(Event.where(held_on: first...(first + 1)))
  assert_equal ["two"], names(Event.where(held_on: (first + 1)..))
  assert_equal ["two"], names(Event.where(score: 1.6..2.5))
  assert_equal ["one"], names(Event.where(score: ..2.4))
  assert_equal ["one", "two"], names(Event.where(score: 1..3))
  assert_equal ["one", "two"], names(Event.where(score: 1..Float::INFINITY))
  assert_equal ["three", "two"], names(Event.where(name: "o".."u").where.not(name: "one")).reverse
  assert_equal ["three", "two"], names(Event.where(name: "p"..)).reverse
  assert_equal ["two"], names(Event.where.not(doors_at: ..NOON))
  assert_equal "two", Event.find_by(doors_at: (NOON + 1)..).name
  assert Event.exists?(held_on: first..first)
  refute Event.exists?(score: 9.5..)
end

test "a Date end on a datetime column is its midnight, a Time end on a date column its day" do
  seed_events
  Event.where(name: "two").update_all(doors_at: Time.utc(2026, 10, 2))
  first = Date.new(2026, 10, 1)
  assert_equal ["2026-10-01 00:00:00", "2026-10-02 00:00:00"], Event.where(doors_at: first..(first + 1)).binds
  assert_equal ["one", "two"], names(Event.where(doors_at: first..(first + 1)))
  assert_equal ["one"], names(Event.where(doors_at: first...(first + 1)))
  assert_equal ["one"], names(Event.where(doors_at: "2026-10-01T00:00:00Z".."2026-10-01T23:59:59Z"))
  assert_equal ["one", "two"], names(Event.where(held_on: NOON..(NOON + DAY)))
end

test "a value of another time class is the column's: scalars, lists, where_between, a joined table's" do
  seed_events
  day = Date.new(2026, 10, 2)
  Event.find(2).update_columns(doors_at: Time.utc(2026, 10, 2))
  assert_equal ["two"], names(Event.where(doors_at: day..day))
  assert_equal ["2026-10-02 00:00:00"], Event.where(doors_at: day).binds
  assert_equal ["two"], names(Event.where(doors_at: day))
  assert_equal ["two"], names(Event.where(doors_at: [day, nil], name: "two"))
  assert_equal ["two"], names(Event.where_between(:doors_at, day, day))
  assert_equal ["one"], names(Event.where.not(doors_at: day))
  assert_equal "two", Event.find_by!(doors_at: day).name
  assert_equal ["Hall"], names(Venue.joins(:events).where(events: { doors_at: day }))
  assert_equal ["one"], names(Event.where(doors_at: "2026-10-01T12:00:00Z"))
  assert_equal Time.utc(2026, 10, 2), Event.where(doors_at: day).create_with_attrs["doors_at"]
  # A Time on a date column.
  late = Time.utc(2026, 10, 2, 23, 30, 0)
  assert_equal ["two"], names(Event.where(held_on: late))
  assert_equal ["one", "two"], names(Event.where(held_on: [NOON, late]))
  assert_equal ["two"], names(Event.where_between(:held_on, late, late))
  assert_equal ["one"], names(Event.where.not(held_on: late))
end

test "a DateTime keeps its time on a datetime column, and is its day on a date one" do
  seed_events
  noon = DateTime.new(2026, 10, 1, 12, 0, 0)
  assert_equal ["2026-10-01 12:00:00"], Event.where(doors_at: noon).binds
  assert_equal ["one"], names(Event.where(doors_at: noon))
  assert_equal ["one"], names(Event.where(doors_at: [noon]))
  assert_equal ["one", "two"], names(Event.where(doors_at: noon..))
  assert_equal ["two"], names(Event.where(doors_at: DateTime.new(2026, 10, 1, 12, 0, 1)..))
  assert_equal ["one"], names(Event.where_between(:doors_at, noon, noon))
  assert_equal ["one"], names(Event.where("doors_at = ?", noon))
  assert_equal ["one"], names(Event.where(held_on: noon))
end

test "an Array with nil adds IS NULL, one with a Range the range" do
  seed_events
  rel = Event.where(score: [1.5, nil], state: "draft")
  assert_equal "SELECT * FROM `events` WHERE (`score` IN (?) OR `score` IS NULL) AND `state` = ?", rel.bound_sql__sql
  assert_equal [1.5, "draft"], rel.binds
  assert_equal ["one", "three", "lost"], names(rel)
  assert_equal ["two"], names(Event.where.not(score: [1.5, nil]))
  assert_equal "SELECT * FROM `events` WHERE `score` IS NULL", Event.where(score: [nil]).bound_sql__sql
  assert_equal ["one", "two"], names(Event.where.not(score: [nil]))
  assert_equal ["one", "two"], names(Event.where(score: [1..2, 2.5..]))
  assert_equal ["one", "three", "lost"], names(Event.where(score: [1..2, nil]))
  assert_equal ["one", "two"], names(Event.where(id: [Event.find(1), Event.find(2)]))
end

test "enum and json columns keep their checks" do
  seed_events
  assert_equal ["one", "two", "three", "lost"], names(Event.where(state: [:draft, "published"]))
  assert_equal ["two"], names(Event.where("state = ?", "published"))
  refused("where on a json column (extras) is not supported") { Event.where(extras: ["{}", nil]) }
  refused("where on a json column (extras) is not supported") { Event.where(id: Event.select(:extras)) }
end

# ---- subqueries -------------------------------------------------------------

test "a Relation is a subquery of its selected column, else of id" do
  seed_events
  rel = Event.where(state: "draft").where(id: Slot.where(minutes: 15..).select(:event_id)).where(name: ["one", "three"])
  assert_equal "SELECT * FROM `events` WHERE `state` = ? AND `id` IN (SELECT `slots`.`event_id` FROM `slots` " \
               "WHERE `slots`.`minutes` >= ?) AND `name` IN (?, ?)", rel.bound_sql__sql
  assert_equal ["draft", 15, "one", "three"], rel.binds
  assert_equal ["one", "three"], names(rel)
  assert_equal ["two", "lost"], names(Event.where.not(id: Slot.select(:event_id)))
  assert_equal ["three"], names(Event.where(venue: Venue.where(name: "Club")))
  assert_equal ["three"], names(Event.where(venue_id: Venue.where(name: "Club")))
  assert_equal ["one", "two", "three"], names(Event.where(venue: Event.where(id: 1..3).select(:venue_id)))
  assert_equal ["one"], names(Event.where(id: Slot.order(:id).limit(2).select(:event_id)))
  assert_equal ["three"], names(Event.where(id: Slot.order(id: :desc).limit(1).select(:event_id)))
  assert_equal ["three"], names(Event.where(id: Event.joins(:slots).where(slots: { minutes: 30 })))
  assert_equal "one", Event.find_by(id: Slot.where(minutes: 10).select(:event_id)).name
  assert Event.exists?(id: Slot.select(:event_id))
  assert_equal ["one", "three"], names(Event.where("id IN (?)", Slot.select(:event_id)))
  refused("where: a subquery selects one column, not 2 (event_id, title)") do
    Event.where(id: Slot.select(:event_id, :title))
  end
  refused("where: a subquery selects one column, not 2 (id, event_id)") { Event.where(id: Slot.select(:id, :event_id)) }
end

test "an empty Array and a none relation match no row; negated, every row" do
  seed_events
  assert_equal 0, Event.where(id: []).count
  assert_equal 4, Event.where.not(id: []).count
  assert_equal 0, Event.where(id: Event.none).count
  assert_equal 4, Event.where.not(id: Event.none).count
  assert_equal 0, Event.where(venue: Venue.none).count
  assert_equal 4, Event.where.not(venue: Venue.none).count
  assert_equal 0, Event.where(score: Slot.none.select(:minutes)).count
  assert_equal 4, Event.where.not(score: Slot.none.select(:minutes)).count
end

test "binds stay in step around a subquery: or, joins, dup, update_all, delete_all" do
  seed_events
  slots = Slot.where(minutes: 10..20).select(:event_id)
  either = Event.where(name: "three").or(Event.where(id: slots, state: "draft")).where(id: 1..3)
  assert_equal ["three", 10, 20, "draft", 1, 3], either.binds
  assert_equal ["one", "three"], names(either)
  joined = Event.joins(:slots).where(slots: { minutes: [10, 30] }).where(venue: Venue.where(name: "Hall")).where(state: "draft")
  assert_equal [10, 30, "Hall", "draft"], joined.binds
  assert_equal ["one"], names(joined.dup)
  assert_equal 1, joined.count
  assert_equal 1, Event.where(id: slots).where(state: "draft").update_all(name: "uno")
  assert_equal "uno", Event.find(1).name
  assert_equal 2, Event.where(id: Event.where(name: ["uno", "two"])).delete_all
  assert_equal ["three", "lost"], names(Event.all)
end

# ---- an association's name ----------------------------------------------------

test "a Hash under an association's name is its table's conditions; a table's name still works" do
  seed_events
  by_name = Event.joins(:venue).where(venue: { name: "Hall" })
  assert_equal "SELECT `events`.* FROM `events` INNER JOIN `venues` ON `venues`.`id` = `events`.`venue_id` " \
               "WHERE `venues`.`name` = ?", by_name.bound_sql__sql
  assert_equal by_name.bound_sql__sql, Event.joins(:venue).where(venues: { name: "Hall" }).bound_sql__sql
  assert_equal ["one", "two"], names(by_name)
  assert_equal ["one", "two"], names(Event.joins(:venue).where.not(venue: { name: "Club" }))
  assert_equal "three", Event.joins(:venue).find_by(venue: { name: ["Club", nil] }).name
  spring = Venue.joins(:events).where(events: { doors_at: NOON...(NOON + DAY) })
  assert_equal ["Hall"], names(spring)
  assert_equal ["2026-10-01 12:00:00", "2026-10-02 12:00:00"], spring.binds
  assert_equal ["Hall"], names(Venue.joins(:events).where(events: { score: 2.5.. }))
  assert_equal ["Hall"], names(Venue.joins(:events).where(events: { held_on: ..Date.new(2026, 10, 1) }))
  assert_equal ["Club"], names(Venue.joins(:events).where(events: { id: Slot.where(minutes: 30).select(:event_id) }))
  assert_equal ["Hall"], names(Venue.joins(:events).where(events: { state: :published }))
  assert_equal ["one", "one"], names(Event.joins(:slots).where(slots: { event: Event.find(1) }))
  refused("where on a json column (extras) is not supported") { Venue.joins(:events).where(events: { extras: "{}" }) }
end

test "a key with the table's name in it is a condition on that table" do
  seed_events
  by_name = Event.joins(:venue).where("venues.name" => "Hall")
  sql = Event.joins(:venue).where(venues: { name: "Hall" }).bound_sql__sql
  assert_equal [sql, ["venues.name"]], [by_name.bound_sql__sql, by_name.where_columns__where]
  assert_equal ["one", "two"], names(by_name)
  assert_equal sql, Event.joins(:venue).where("venue.name" => "Hall").bound_sql__sql
  assert_equal ["one", "two"], names(Event.joins(:venue).where("venues.name": "Hall"))
  assert_equal ["three"], names(Event.joins(:venue).where.not("venues.name" => "Hall"))
  assert_equal ["three"], names(Event.joins(:venue).where("venues.name" => "Hall").rewhere("venues.name" => ["Club", nil]))
  assert_equal "three", Event.joins(:venue).find_by("venues.name" => "Club").name
  assert_equal 1, Event.joins(:venue).where("venues.name" => "Hall", "events.name" => "two", state: "published").count
  spring = Venue.joins(:events).where("events.doors_at" => NOON...(NOON + DAY))
  assert_equal [["Hall"], ["2026-10-01 12:00:00", "2026-10-02 12:00:00"]], [names(spring), spring.binds]
  # The table's own name is the column itself.
  own = Event.where("events.name" => "two")
  assert_equal [Event.where(name: "two").bound_sql__sql, "two"], [own.bound_sql__sql, own.build.name]
  assert_equal ["one"], names(own.rewhere(name: "one"))
  assert_equal ["one", "two"], names(Event.where("events.venue" => Venue.find(1)))
  refused("where on a json column (extras) is not supported") { Venue.joins(:events).where("events.extras" => "{}") }
  refused("where: \"a.b.c\" is not a column name or `table.column`") { Event.where("a.b.c" => 1) }
  refused("where: \"venues.\" is not a column name or `table.column`") { Event.where("venues." => 1) }
  refused("where: \"venues.na me\" is not a column name or `table.column`") { Event.where("venues.na me" => 1) }
  refused("where: venues.name takes a value, not a Hash") { Event.joins(:venue).where("venues.name" => { a: 1 }) }
end

test "a table two joins away keeps its columns' types too" do
  seed_events
  assert_equal ["Hall", "Hall"], names(Venue.joins(events: :slots).where(slots: { event: Event.find(1) }))
  assert_equal [], names(Venue.joins(events: :slots).where(slots: { event: Event.new }))
  refused("where: event takes Event (a record, an Array of them, a Relation or nil), not Venue") do
    Venue.joins(events: :slots).where(slots: { event: Venue.find(1) })
  end
  # A table that is no model's is compared as given.
  assert_equal ["x"], Event.where(elsewhere: { kind: "x" }).binds
end

test "an empty Hash of a joined table matches no row, negated every row, as in Rails" do
  seed_events
  assert_equal "SELECT `events`.* FROM `events` INNER JOIN `venues` ON `venues`.`id` = `events`.`venue_id` WHERE 1 = 0",
               Event.joins(:venue).where(venue: {}).bound_sql__sql
  assert_equal 0, Event.joins(:venue).where(venues: {}).count
  assert_equal 3, Event.joins(:venue).where.not(venue: {}).count
end

# ---- SQL text -----------------------------------------------------------------

test "named placeholders, in any order and more than once" do
  seed_events
  rel = Event.where("score > :min AND state IN (:states) AND score > :min", min: 1, states: ["draft", "published"])
  assert_equal "SELECT * FROM `events` WHERE (score > ? AND state IN (?, ?) AND score > ?)", rel.bound_sql__sql
  assert_equal [1, "draft", "published", 1], rel.binds
  assert_equal ["one", "two"], names(rel)
  assert_equal ["one"], names(Event.where(["name = :name", { name: "one" }]))
  assert_equal "two", Event.find_by("name = :name", name: "two").name
  assert_equal ["three", "two"], names(Event.where.not("name IN (:out)", out: ["one", "lost"])).reverse
  quoted = Event.where("name != ':no' AND name != 'it''s :no ?' AND id = :id -- :no ?\n", id: 1)
  assert_equal [1], quoted.binds
  assert_equal ["one"], names(quoted)
  binds = Cybertrain::Cast.empty_binds
  assert_equal "a::text = ?", Cybertrain::SqlBinds.expand("a::text = :a", [{ a: 5 }], binds)
  assert_equal [5], binds
end

test "a comment starts at any -- on SQLite, and SQLite's ?1 parameters are left as they are" do
  seed_events
  rel = Event.where("name = ?1 OR state = ?2 OR name = ?1", "two", "draft")
  assert_equal "SELECT * FROM `events` WHERE (name = ?1 OR state = ?2 OR name = ?1)", rel.bound_sql__sql
  assert_equal ["two", "draft"], rel.binds
  assert_equal 4, rel.count
  assert_equal ["one", "two"], names(Event.where("doors_at >= ?1", NOON))
  refused("where: a list is no value of a numbered parameter in \"id IN (?1)\"") { Event.where("id IN (?1)", [1, 2]) }
  assert_equal ["one"], names(Event.where("id = ? --:no ?\n", 1))
end

test "a ? takes a list, a Time, a record; an empty list is NULL" do
  seed_events
  assert_equal ["one", "three"], names(Event.where("id IN (?) AND state = ?", [1, 3], "draft"))
  assert_equal ["one", "three"], names(Event.where_sql("id IN (?)", [[1, 3]]))
  assert_equal "SELECT * FROM `events` WHERE (id IN (NULL))", Event.where("id IN (?)", []).bound_sql__sql
  assert_equal 0, Event.where("id IN (?)", []).count
  assert_equal ["one", "two"], names(Event.where("venue_id = ?", Venue.find(1)))
  assert_equal ["one", "two"], names(Event.where("venue_id IN (?)", [Venue.find(1)]))
  assert_equal ["one"], names(Event.where("doors_at = ?", NOON))
  assert_equal ["one"], names(Event.where(["name = ?", "one"]))
  assert_equal ["one"], names(Event.where(["name = 'one'"]))
  assert_equal "one", Event.find_by("name = ? AND id IN (?)", "one", [1, 2]).name
  assert_equal "one", Event.find_by!(["name = ?", "one"]).name
  assert_equal ["two", "three", "lost"], names(Event.where.not("name = ?", "one"))
  assert_equal ["two", "three", "lost"], names(Event.where.not(["name = ?", "one"]))
  assert Event.exists?(["name = ?", "one"])
  refute Event.exists?(["name IN (?)", ["x", "y"]])
  assert_equal 4, Event.where("").where([]).where({}).count
end

test "a missing or an unused value raises" do
  assert_equal "where.not takes a condition, not nil", assert_raises("ArgumentError") { Event.where.not(nil) }
  seed_events
  refused("where: 1 value for 2 placeholders in \"id = ? OR id = ?\"") { Event.where("id = ? OR id = ?", 1) }
  refused("where: 2 values for 1 placeholder in \"id = ?\"") { Event.where("id = ?", 1, 2) }
  refused("where: 0 values for 1 placeholder in \"id = ?\"") { Event.where("id = ?") }
  refused("where: 1 value for 0 placeholders in \"name = '?'\"") { Event.where("name = '?'", 1) }
  refused("where: no value for :max in \"id > :min AND id < :max\"") { Event.where("id > :min AND id < :max", min: 1) }
  refused("where: no value for :min in \"id > :min\"") { Event.where("id > :min") }
  refused("where: :max is not in \"id > :min\"") { Event.where("id > :min", min: 1, max: 2) }
  refused("where: both ? and :min in \"id > :min AND id < ?\"") { Event.where("id > :min AND id < ?", min: 1) }
  refused("where: a Range is no value of a placeholder; compare its two ends") { Event.where("id IN (?)", 1..3) }
  refused("where: 0 values for 1 placeholder in \"id = ?\"") { Event.exists?(["id = ?"]) }
  refused("where takes a Hash, a SQL String or an Array of a SQL String and its values") { Event.where(:name) }
  refused("where: an Array starts with its SQL String") { Event.where([1, 2]) }
end

test "delete_by deletes what where matches, without callbacks" do
  seed_events
  assert_equal 2, Event.delete_by(venue: Venue.find(1))
  assert_equal 1, Event.delete_by("name = ?", "three")
  assert_equal 0, Event.delete_by(id: [])
  assert_equal ["lost"], names(Event.all)
end

test "each condition keeps the column it is about and how many binds it owns" do
  seed_events
  seed_poly
  rel = Event.where(venue: Venue.find(1), score: [1.5, nil], id: Slot.where(minutes: 10..20).select(:event_id))
             .where("name = ? OR name = ?", "one", "x").where.not(state: "published").where.not(id: 9, name: "x")
             .where_between(:id, 1, 5).where_like(:name, "n")
  assert_equal ["venue_id", "score", "id", "", "state", "", "id", "id", "name"], rel.where_columns__where
  assert_equal [1, 1, 2, 2, 1, 2, 1, 1, 1], rel.where_bind_counts__where
  assert_equal rel.binds.size, rel.where_bind_counts__where.sum
  assert_equal ["one"], names(rel)
  copy = rel.dup.where(name: "one")
  assert_equal 9, rel.where_columns__where.size
  assert_equal rel.where_columns__where + ["name"], copy.where_columns__where
  assert_equal rel.where_bind_counts__where + [1], copy.where_bind_counts__where
  poly = Comment.where(commentable: Post.find(1))
  assert_equal ["commentable_type", "commentable_id"], poly.where_columns__where
  mixed = Comment.where(commentable: [Post.find(1), Photo.find(1)])
  assert_equal [[""], [4]], [mixed.where_columns__where, mixed.where_bind_counts__where]
  joined = Venue.joins(:events).where(events: { name: "one" })
  assert_equal ["events.name"], joined.where_columns__where
  either = Event.where(id: 1).or(Event.where(id: [2, 3]))
  assert_equal [["id"], [3]], [either.where_columns__where, either.where_bind_counts__where]
  mixed_or = Event.where(id: 1).or(Event.where(name: "x"))
  assert_equal [[""], [2]], [mixed_or.where_columns__where, mixed_or.where_bind_counts__where]
  assert_equal [], Event.where(id: 1).or(Event.all).where_columns__where
  paged = Event.where(id: 1..9)
  paged.keyset_page(per: 2)
  assert_equal paged.binds.size, paged.where_bind_counts__where.sum
end

Cybertrain::Test.run!
