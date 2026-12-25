require "json"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/agent"

# What a program sends, checked against the tool's fields before the action
# runs (Cybertrain::Agent::Arguments): every type, nested and unknown names,
# null, and the same check on the wrapped body and on arguments side by side.
# cybertrain/agent links SQLite through FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).

Field = Cybertrain::Agent::Field
Arguments = Cybertrain::Agent::Arguments

def event_fields
  [
    Field.scalar_field("name", :string, false, nil),
    Field.scalar_field("note", :string, true, nil),
    Field.scalar_field("state", :string, false, nil, ["draft", "published"]),
    Field.scalar_field("seats", :integer, false, nil),
    Field.scalar_field("rows", :integer, true, nil),
    Field.scalar_field("score", :number, true, nil),
    Field.scalar_field("open", :boolean, false, nil),
    Field.scalar_field("held_on", :date, true, nil),
    Field.scalar_field("starts_on", :date, false, nil),
    Field.scalar_field("doors_at", :datetime, true, nil),
    Field.list_field("slot_ids", :integer),
    Field.nested_field("slots_attributes", :object_list, ["Slot"], [
      Field.scalar_field("id", :integer, false, nil),
      Field.scalar_field("title", :string, true, nil)
    ]),
    Field.nested_field("badge_attributes", :object, ["Badge"], [
      Field.scalar_field("color", :string, true, nil)
    ])
  ]
end

UPDATE = Cybertrain::Agent::Tool.new("events_update", :update, "PATCH", "/venues/:venue_id/events/:id", "event", "event",
                                     ["Event"], event_fields, Field.no_words, "")
BARE = Cybertrain::Agent::Tool.new("profile_update", :update, "PATCH", "/profile", "", "profile", Field.no_words,
                                   [Field.scalar_field("nickname", :string, false, nil)], Field.no_words, "")
LIST = Cybertrain::Agent::Tool.new("events_list", :list, "GET", "/events", "", "event", Field.no_words,
                                   Field.no_fields, ["from", "page"], "")

def members(text) = Cybertrain::Cast.hash(JSON.parse(text))

def lines(errors)
  out = Array.new(0) { "" }
  errors.each_key { |name| out << "#{name}: #{errors[name].join(", ")}" }
  out.join("\n")
end

# The problems of the event `text`, under the tool's key.
def problems(text) = lines(Arguments.check_body(UPDATE, members("{\"event\":#{text}}")))

test "a value of every type passes" do
  text = '{"name":"Fair","note":"n","state":"draft","seats":3,"rows":0,"score":2.5,"open":false,"held_on":"2026-12-25",' \
         '"starts_on":"2026-12-25","doors_at":"2026-12-25T10:00:00Z","slot_ids":[1,2],' \
         '"slots_attributes":[{"id":1,"title":"a"},{}],"badge_attributes":{"color":"red"}}'
  assert_equal "", problems(text)
  assert_equal "", problems('{"score":3,"slot_ids":[],"slots_attributes":[]}')
  assert_equal "", problems("{}")
end

test "an empty string clears what may be null, and only that" do
  assert_equal "", problems('{"rows":"","score":"","held_on":"","doors_at":"","note":"","name":""}')
  assert_equal "seats: must be an integer", problems('{"seats":""}')
  assert_equal "open: must be true or false", problems('{"open":""}')
  assert_equal "starts_on: must be a date (YYYY-MM-DD)", problems('{"starts_on":""}')
  assert_equal "state: must be one of draft, published", problems('{"state":""}')
end

test "a value of another type is refused, not converted" do
  assert_equal "name: must be a string", problems('{"name":1}')
  assert_equal "name: must be a string", problems('{"name":["a"]}')
  assert_equal "name: must be a string", problems('{"name":{"a":"b"}}')
  assert_equal "seats: must be an integer", problems('{"seats":"abc"}')
  assert_equal "seats: must be an integer", problems('{"seats":"12"}')
  assert_equal "seats: must be an integer", problems('{"seats":1.5}')
  assert_equal "seats: must be an integer", problems('{"seats":true}')
  assert_equal "score: must be a number", problems('{"score":"2.5"}')
  assert_equal "open: must be true or false", problems('{"open":1}')
  assert_equal "open: must be true or false", problems('{"open":"true"}')
  assert_equal "held_on: must be a date (YYYY-MM-DD)", problems('{"held_on":"2026-02-30"}')
  assert_equal "held_on: must be a date (YYYY-MM-DD)", problems('{"held_on":"soon"}')
  assert_equal "doors_at: must be a date and time (YYYY-MM-DDTHH:MM:SSZ)", problems('{"doors_at":"soon"}')
  assert_equal "state: must be one of draft, published", problems('{"state":"gone"}')
end

test "a number no column can hold is refused" do
  assert_equal "score: is out of range", problems('{"score":1e400}')
  assert_equal "score: is out of range", problems('{"score":-1e400}')
end

test "an unknown name is told in short" do
  long = "n" * 5000
  short = "#{"n" * 64}...: is not an argument of this tool"
  assert_equal short, problems("{\"#{long}\":1}")
  assert_equal short, lines(Arguments.check_flat(LIST, members("{\"#{long}\":1}")))
  assert_equal short, lines(Arguments.check_query(LIST, "#{long}=1"))
  assert_equal short, lines(Arguments.check_body(BARE, members("{\"#{long}\":1}")))
  assert_equal "#{short}\nevent: is required", lines(Arguments.check_body(UPDATE, members("{\"#{long}\":1}")))
end

test "null is refused, and says what clears the value" do
  assert_equal "rows: must not be null; an empty string clears it", problems('{"rows":null}')
  assert_equal "seats: must not be null", problems('{"seats":null}')
  assert_equal "slot_ids: must not be null", problems('{"slot_ids":null}')
  assert_equal "slot_ids[1]: must be an integer", problems('{"slot_ids":[1,null]}')
end

test "nested values are checked at every level, under their full name" do
  assert_equal "slot_ids: must be an array", problems('{"slot_ids":1}')
  assert_equal "slot_ids[1]: must be an integer", problems('{"slot_ids":[1,"x"]}')
  assert_equal "slots_attributes: must be an array", problems('{"slots_attributes":{"0":{"title":"a"}}}')
  assert_equal "slots_attributes[1]: must be an object", problems('{"slots_attributes":[{},3]}')
  assert_equal "slots_attributes[0].id: must be an integer", problems('{"slots_attributes":[{"id":"1"}]}')
  assert_equal "badge_attributes: must be an object", problems('{"badge_attributes":["red"]}')
  assert_equal "badge_attributes.colour: is not an argument of this tool", problems('{"badge_attributes":{"colour":"x"}}')
end

test "a name the tool does not have is refused, _destroy among them" do
  assert_equal "nmae: is not an argument of this tool", problems('{"nmae":"Fair"}')
  assert_equal "slots_attributes[0]._destroy: is not an argument of this tool",
               problems('{"slots_attributes":[{"id":1,"_destroy":true}]}')
end

test "an update of the one nested record names it by its id" do
  fields = [Field.nested_field("badge_attributes", :object, ["Badge"], [
    Field.needed_id, Field.scalar_field("color", :string, true, nil)
  ])]
  update = Cybertrain::Agent::Tool.new("events_update", :update, "PATCH", "/events/:id", "event", "event", ["Event"],
                                       fields, Field.no_words, "")
  check = ->(badge) { lines(Arguments.check_body(update, members("{\"event\":{\"badge_attributes\":#{badge}}}"))) }
  assert_equal "", check.call('{"id":3,"color":"red"}')
  assert_equal "badge_attributes.id: is required", check.call('{"color":"red"}')
  assert_equal "badge_attributes.id: is required", check.call('{"id":0,"color":"red"}')
  assert_equal "badge_attributes.id: must be an integer", check.call('{"id":"","color":"red"}')
  assert_equal "badge_attributes.id: must not be null", check.call('{"id":null}')
  assert_equal "badge_attributes.id: is required",
               lines(Arguments.check_flat(update, members('{"id":"1","badge_attributes":{"color":"red"}}')))
  assert_equal "", lines(Arguments.check_body(update, members('{"event":{}}')))
end

test "a json column takes its text" do
  tool = Cybertrain::Agent::Tool.new("t", :update, "PATCH", "/t", "", "t", Field.no_words,
                                     [Field.scalar_field("extras", :json, true, nil)], Field.no_words, "")
  assert_equal "", lines(Arguments.check_body(tool, members('{"extras":"{\\"a\\":1}"}')))
  assert_equal "", lines(Arguments.check_body(tool, members('{"extras":""}')))
  assert_equal "extras: must be a string", lines(Arguments.check_body(tool, members('{"extras":{"a":1}}')))
end

test "every problem is told at once, up to a limit" do
  assert_equal "name: must be a string\nx: is not an argument of this tool", problems('{"name":1,"x":2}')
  many = Array.new(0) { "" }
  50.times { |i| many << "\"x#{i}\":1" }
  errors = Arguments.check_body(UPDATE, members("{\"event\":{#{many.join(",")}}}"))
  assert_equal 20, errors.size
end

test "the body has the tool's key and nothing beside it" do
  assert_equal "event: is required", lines(Arguments.check_body(UPDATE, members("{}")))
  assert_equal "event: must be an object", lines(Arguments.check_body(UPDATE, members('{"event":"x"}')))
  assert_equal "event: must be an object", lines(Arguments.check_body(UPDATE, members('{"event":null}')))
  assert_equal "name: is not an argument of this tool\nevent: is required",
               lines(Arguments.check_body(UPDATE, members('{"name":"x"}')))
  assert_equal "", lines(Arguments.check_body(BARE, members('{"nickname":"x"}')))
  assert_equal "profile: is not an argument of this tool", lines(Arguments.check_body(BARE, members('{"profile":{}}')))
end

test "side by side, the path's arguments are there too, as text or a number" do
  assert_equal "", lines(Arguments.check_flat(UPDATE, members('{"venue_id":3,"id":"4","name":"Fair"}')))
  assert_equal "venue_id: must be a string\nid: must not be empty",
               lines(Arguments.check_flat(UPDATE, members('{"venue_id":true,"id":""}')))
  assert_equal "id: is required\nseats: must be an integer",
               lines(Arguments.check_flat(UPDATE, members('{"venue_id":3,"seats":"x"}')))
  assert_equal "", lines(Arguments.check_flat(LIST, members('{"from":"a","page":2}')))
  assert_equal "page: must be a string\nsort: is not an argument of this tool",
               lines(Arguments.check_flat(LIST, members('{"page":null,"sort":"x"}')))
end

test "a query string has only the names the action reads, each one value" do
  assert_equal "", lines(Arguments.check_query(LIST, "from=a&page=2&&page=3"))
  assert_equal "sort: is not an argument of this tool", lines(Arguments.check_query(LIST, "sort=x"))
  assert_equal "page: must be a string", lines(Arguments.check_query(LIST, "page%5B%5D=1"))
  assert_raises(Cybertrain::QueryMalformed) { Arguments.check_query(LIST, "%zz=1") }
  assert_raises(Cybertrain::QueryMalformed) { Arguments.check_query(LIST, "from=\xFF") }
end

test "the action gets a list of records keyed by its indexes, as from a form" do
  sent = members('{"event":{"slots_attributes":[{"title":"a"},{"id":2}],"badge_attributes":{"color":"red"},"slot_ids":[1]}}')
  assert_equal '{"event":{"slot_ids":[1],"slots_attributes":{"0":{"title":"a"},"1":{"id":2}},' \
               '"badge_attributes":{"color":"red"}}}', JSON.generate(Arguments.action_body(UPDATE, sent))
  assert_equal '{"nickname":"x"}', JSON.generate(Arguments.action_body(BARE, members('{"nickname":"x"}')))
end

test "an empty list of records is left out at every level; an empty list of values is not" do
  assert_equal '{"event":{"name":"x","slot_ids":[]}}',
               JSON.generate(Arguments.action_body(UPDATE, members('{"event":{"name":"x","slot_ids":[],"slots_attributes":[]}}')))
  parts = Field.nested_field("parts_attributes", :object_list, ["Part"], [Field.scalar_field("name", :string, false, nil)])
  lines_field = Field.nested_field("lines_attributes", :object_list, ["Line"], [Field.scalar_field("text", :string, true, nil), parts])
  tool = Cybertrain::Agent::Tool.new("t", :update, "PATCH", "/t", "", "t", Field.no_words, [lines_field], Field.no_words, "")
  assert_equal '{"lines_attributes":{"0":{"text":"a"}}}',
               JSON.generate(Arguments.action_body(tool, members('{"lines_attributes":[{"text":"a","parts_attributes":[]}]}')))
end

test "the audit log gets the names the tool has, no other" do
  assert_equal "name,rows", Arguments.body_names(UPDATE, members('{"event":{"rows":"s3cret","name":"x","s3cret":1}}')).join(",")
  assert_equal "", Arguments.body_names(UPDATE, members('{"event":"s3cret"}')).join(",")
  assert_equal "page", Arguments.query_names(LIST, "page=2&s3cret=1").join(",")
end

Cybertrain::Test.run!
