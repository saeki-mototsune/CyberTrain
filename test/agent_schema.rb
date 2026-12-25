require "json"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/agent"
require_relative "fixtures/gen_agent/gen/models/article"
require_relative "fixtures/gen_agent/gen/models/memo"
require_relative "fixtures/gen_agent/gen/models/parcel"
require_relative "fixtures/gen_agent/gen/models/receipt"
require_relative "fixtures/gen_agent/gen/models/tag"
require_relative "fixtures/gen_agent/gen/models/tagging"
require_relative "fixtures/gen_agent/gen/models/ticket"
require_relative "fixtures/gen_agent/gen/models/badge"
require_relative "fixtures/gen_agent/gen/models/comment"
require_relative "fixtures/gen_agent/gen/models/event"
require_relative "fixtures/gen_agent/gen/models/slot"
require_relative "fixtures/gen_agent/gen/models/venue"
require_relative "fixtures/gen_agent/gen/models/visit"
require_relative "fixtures/gen_agent/app/models/article"
require_relative "fixtures/gen_agent/app/models/memo"
require_relative "fixtures/gen_agent/app/models/parcel"
require_relative "fixtures/gen_agent/app/models/receipt"
require_relative "fixtures/gen_agent/app/models/tag"
require_relative "fixtures/gen_agent/app/models/tagging"
require_relative "fixtures/gen_agent/app/models/ticket"
require_relative "fixtures/gen_agent/app/models/badge"
require_relative "fixtures/gen_agent/app/models/comment"
require_relative "fixtures/gen_agent/app/models/event"
require_relative "fixtures/gen_agent/app/models/slot"
require_relative "fixtures/gen_agent/app/models/venue"
require_relative "fixtures/gen_agent/app/models/visit"
require_relative "fixtures/gen_agent/app/models/agent_event"
require_relative "fixtures/gen_agent/app/models/agent_token"
require_relative "fixtures/gen_agent/gen/agent"

# The tools gen/agent.rb registers and the JSON Schemas of their arguments:
# the checked-in gen/agent.rb of test/fixtures/gen_agent (test/gen_agent.rb
# compares it with the emitter), then every rule of `validates` on models of
# this file. Model links SQLite through FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).

# The uniqueness rules read the tables.
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  c.execute("CREATE TABLE articles (id INTEGER PRIMARY KEY, title TEXT, body TEXT, created_at TEXT, updated_at TEXT)")
  c.execute("CREATE TABLE tickets (id INTEGER PRIMARY KEY, status TEXT, code TEXT, note TEXT, stage TEXT, mood TEXT, " \
            "channel INTEGER, level INTEGER, priority INTEGER, seat INTEGER, rank INTEGER, amount REAL, urgent INTEGER, " \
            "payload TEXT, extras TEXT, due_on TEXT, opened_on TEXT, closed_on TEXT, account INTEGER, " \
            "starts_at TEXT NOT NULL, ends_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP, source TEXT NOT NULL)")
  c.execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, came_at TEXT NOT NULL, created_at TEXT NOT NULL, " \
            "updated_at TEXT NOT NULL)")
end

Field = Cybertrain::Agent::Field

def tool(name)
  found = Cybertrain::Agent.tool_named(name)
  raise "no tool #{name}" if found.nil?

  found
end

def input(name) = JSON.generate(tool(name).tool_input_schema)
def body(name) = JSON.generate(tool(name).tool_body_schema)

# The property `field` makes on a tool of `model`, and "required" after it
# when the tool requires it.
def rules(model, field, kind = :create)
  made = Cybertrain::Agent::Tool.new("t", kind, "POST", "/t", "t", "t", [model], [field], Field.no_words, "")
  schema = made.tool_input_schema
  text = JSON.generate(schema["properties"])
  schema.key?("required") ? "#{text} required" : text
end

def text_field(name, nullable = false)
  Field.scalar_field(name, :string, nullable, "")
end

test "the tools are in the routes' order, an update once and as PATCH" do
  lines = Cybertrain::Agent.tools.map { |t| "#{t.tool_name} #{t.tool_kind} #{t.tool_verb} #{t.tool_pattern}" }
  assert_equal ["comments_create create POST /articles/:article_id/comments",
                "articles_list list GET /articles",
                "articles_create create POST /articles",
                "articles_get get GET /articles/:id",
                "articles_update update PATCH /articles/:id",
                "events_create create POST /events",
                "events_update update PATCH /events/:id",
                "events_delete delete DELETE /events/:id",
                "profile_get get GET /profile",
                "profile_update update PATCH /profile",
                "admin_articles_list list GET /admin/articles",
                "tickets_create create POST /tickets",
                "tickets_update update PATCH /tickets/:id",
                "memos_create create POST /memos",
                "memos_update update PATCH /memos/:id",
                "visits_create create POST /visits",
                "visits_update update PATCH /visits/:id"], lines
end

test "a tool's readers" do
  create = tool("comments_create")
  assert_equal ["article_id"], create.tool_path_names
  assert_equal "comment", create.tool_key
  assert_equal "Comment", create.tool_model
  assert_equal ["commenter", "body"], create.tool_fields.map { |f| f.field_name }
  assert create.tool_body?
  list = tool("articles_list")
  assert_equal ["from", "page"], list.tool_query_names
  assert_equal "", list.tool_key
  assert_equal "", list.tool_model
  assert_equal "article", list.tool_record_name
  assert !list.tool_body?
  assert_equal "List articles (admin).", tool("admin_articles_list").tool_description
  assert Cybertrain::Agent.tool_named("articles_delete").nil?
end

test "the blog's Article: create requires title and body, update only the id" do
  assert_equal '{"type":"object","properties":{' \
               '"title":{"type":"string","minLength":1,"description":"Must be unique."},' \
               '"body":{"type":"string","minLength":10}},' \
               '"required":["title","body"],"additionalProperties":false}', input("articles_create")
  assert_equal '{"type":"object","properties":{"id":{"type":"string"},' \
               '"title":{"type":"string","minLength":1,"description":"Must be unique."},' \
               '"body":{"type":"string","minLength":10}},' \
               '"required":["id"],"additionalProperties":false}', input("articles_update")
end

test "the REST body has the arguments under the key, without the path's" do
  assert_equal '{"type":"object","properties":{"article":{"type":"object","properties":{' \
               '"title":{"type":"string","minLength":1,"description":"Must be unique."},' \
               '"body":{"type":"string","minLength":10}},"additionalProperties":false}},' \
               '"required":["article"],"additionalProperties":false}', body("articles_update")
  assert_equal '{"type":"object","properties":{"nickname":{"type":"string"}},"additionalProperties":false}',
               body("profile_update")
  assert_equal "{}", body("articles_list")
end

test "the arguments of a read, a delete and a nested resource" do
  assert_equal '{"type":"object","properties":{"from":{"type":"string"},"page":{"type":"string"}},' \
               '"additionalProperties":false}', input("articles_list")
  assert_equal '{"type":"object","properties":{"id":{"type":"string"}},"required":["id"],' \
               '"additionalProperties":false}', input("events_delete")
  assert_equal '{"type":"object","properties":{},"additionalProperties":false}', input("profile_get")
  assert_equal '{"type":"object","properties":{"article_id":{"type":"string"},' \
               '"commenter":{"type":"string","minLength":1},"body":{"type":"string","minLength":1}},' \
               '"required":["article_id","commenter","body"],"additionalProperties":false}', input("comments_create")
end

test "a create's columns of every type, and its nested records" do
  assert_equal '{"type":"object","properties":{"name":{"type":"string","minLength":1,"maxLength":40},' \
               '"venue_id":{"type":"integer"},"state":{"type":"string","enum":["draft","published"]},' \
               '"seats":{"type":"integer"},"rows":{"type":"integer"},"score":{"type":"number"},' \
               '"price":{"type":"number"},"open_to_all":{"type":"boolean"},' \
               '"held_on":{"type":"string","format":"date"},"doors_at":{"type":"string","format":"date-time"},' \
               '"extras":{"type":"string","description":"JSON as text."},"notify":{"type":"boolean"},"nickname":{"type":"string"},' \
               '"slot_ids":{"type":"array","items":{"type":"integer"}},' \
               '"labels":{"type":"array","items":{"type":"string"}},' \
               '"slots_attributes":{"type":"array","items":{"type":"object","properties":{' \
               '"title":{"type":"string","minLength":1},"minutes":{"type":"integer","exclusiveMinimum":0}},' \
               '"required":["title"],"additionalProperties":false}},' \
               '"badge_attributes":{"type":"object","properties":{"color":{"type":"string"}},' \
               '"additionalProperties":false},"meta":{"type":"object","properties":{"source":{"type":"string"}},' \
               '"additionalProperties":false}},"required":["name","venue_id"],"additionalProperties":false}',
               input("events_create")
end

test "an update says what an empty string clears, and requires nothing of a nested record" do
  text = input("events_update")
  clears = '{"const":""}],"description":"An empty string clears it."}'
  assert_includes text, "\"rows\":{\"anyOf\":[{\"type\":\"integer\"},#{clears}"
  assert_includes text, "\"held_on\":{\"anyOf\":[{\"type\":\"string\",\"format\":\"date\"},#{clears}"
  assert_includes text, "\"minutes\":{\"anyOf\":[{\"type\":\"integer\",\"exclusiveMinimum\":0},#{clears}"
  assert_includes text, '"title":{"type":"string","minLength":1,"description":"Needed for a new record."}'
  assert_includes text, '"seats":{"type":"integer"}'
  assert_includes text, '"_destroy":{"type":"boolean"}},"additionalProperties":false}}'
  assert text.end_with?('"required":["id"],"additionalProperties":false}')
end

test "a schema is built once" do
  create = tool("articles_create")
  assert create.tool_input_schema.equal?(create.tool_input_schema)
  assert create.tool_body_schema.equal?(create.tool_body_schema)
end

class AgentSchemaText < Cybertrain::Model
  KINDS = ["memo", "letter"]

  validates :given, presence: true, allow_nil: true
  validates :blankable, presence: true, allow_blank: true
  validates :short, length: { maximum: 5 }
  validates :exact, length: { is: 8 }
  validates :ranged, length: { in: 2..4 }
  validates :loose, length: { minimum: 3 }, allow_blank: true
  validates :kind_of, inclusion: { in: KINDS }
  validates :kind_or_blank, inclusion: { in: KINDS }, allow_blank: true
  validates :slug, format: { with: /\A[a-z]+\z/ }, exclusion: { in: ["new", "edit"] }
  validates :digits, numericality: { only_integer: true, greater_than: 0 }
  validates :login, uniqueness: { scope: :account_id }
  validates :secret, confirmation: true
  validates :terms, acceptance: true
  validates :gone, absence: true
  validates :ends, comparison: { greater_than: :starts, less_than: 9 }
  validates :body, presence: true, length: { minimum: 10 }, if: :published?
  validates :note, presence: true, unless: :draft?
end

class AgentSchemaNumber < Cybertrain::Model
  validates :size, inclusion: { in: [1, 2, 3] }
  validates :step, inclusion: { in: [1, 2, 3] }
  validates :step, inclusion: { in: [2, 3, 4] }
  validates :rank, inclusion: { in: 1..10 }
  validates :rate, inclusion: { in: 0...5 }
  validates :words, inclusion: { in: ["one"] }
  validates :age, numericality: { greater_than_or_equal_to: 18, less_than: 99.5 }
  validates :age, numericality: { greater_than_or_equal_to: 21 }
  validates :four, numericality: { equal_to: 4 }
  validates :odd, numericality: { other_than: 3, less_than_or_equal_to: 7 }
  validates :whole, numericality: { only_integer: true }
end

class AgentSchemaContext < Cybertrain::Model
  validates :made, presence: true, on: :create
  validates :changed, presence: true, on: :update
  validates :both, presence: true, on: [:create, :update]
  validates :setup, presence: true, on: :account_setup
end

test "presence" do
  assert_equal '{"other":{"type":"string"}}', rules("AgentSchemaText", text_field("other"))
  assert_equal '{"given":{"type":"string","minLength":1}} required', rules("AgentSchemaText", text_field("given"))
  assert_equal '{"given":{"type":"string","minLength":1}}',
               rules("AgentSchemaText", Field.scalar_field("given", :string, true, nil))
  assert_equal '{"blankable":{"type":"string"}}', rules("AgentSchemaText", text_field("blankable"))
  assert_equal '{"made":{"type":"string","format":"date"}} required',
               rules("AgentSchemaContext", Field.scalar_field("made", :date, true, nil))
  # A new record has the column's default, or 0, which is not blank.
  assert_equal '{"made":{"type":"string","minLength":1}}',
               rules("AgentSchemaContext", Field.scalar_field("made", :string, false, "x"))
  assert_equal '{"made":{"type":"integer"}}',
               rules("AgentSchemaContext", Field.scalar_field("made", :integer, false, 0))
end

test "length" do
  assert_equal '{"short":{"type":"string","maxLength":5}}', rules("AgentSchemaText", text_field("short"))
  assert_equal '{"exact":{"type":"string","minLength":8,"maxLength":8}} required', rules("AgentSchemaText", text_field("exact"))
  assert_equal '{"ranged":{"type":"string","minLength":2,"maxLength":4}} required', rules("AgentSchemaText", text_field("ranged"))
  assert_equal '{"loose":{"type":"string","description":"Must have at least 3 characters, or blank."}}',
               rules("AgentSchemaText", text_field("loose"))
  assert_equal '{"short":{"type":"integer","description":"Must have at most 5 characters."}}',
               rules("AgentSchemaText", Field.scalar_field("short", :integer, false, 0))
end

test "inclusion" do
  assert_equal '{"kind_of":{"type":"string","enum":["memo","letter"]}} required', rules("AgentSchemaText", text_field("kind_of"))
  assert_equal '{"kind_or_blank":{"type":"string","enum":["memo","letter",""]}}',
               rules("AgentSchemaText", text_field("kind_or_blank"))
  labels = Field.scalar_field("kind_of", :string, false, "", ["fax", "letter"])
  assert_equal '{"kind_of":{"type":"string","enum":["letter"]}} required', rules("AgentSchemaText", labels)
  assert_equal '{"size":{"type":"integer","enum":[1,2,3]}} required',
               rules("AgentSchemaNumber", Field.scalar_field("size", :integer, false, 0))
  assert_equal '{"rank":{"type":"integer","minimum":1,"maximum":10}} required',
               rules("AgentSchemaNumber", Field.scalar_field("rank", :integer, false, 0))
  assert_equal '{"rate":{"type":"number","minimum":0,"exclusiveMaximum":5}}',
               rules("AgentSchemaNumber", Field.scalar_field("rate", :number, false, 0.0))
  assert_equal '{"words":{"type":"integer","description":"Must be one of one."}} required',
               rules("AgentSchemaNumber", Field.scalar_field("words", :integer, false, 0))
end

test "two lists of an attribute leave what both have" do
  assert_equal '{"step":{"type":"integer","enum":[2,3]}} required',
               rules("AgentSchemaNumber", Field.scalar_field("step", :integer, false, 0))
end

test "numericality, the tighter of two limits" do
  assert_equal '{"age":{"type":"number","minimum":21,"exclusiveMaximum":99.5}} required',
               rules("AgentSchemaNumber", Field.scalar_field("age", :number, false, 0.0))
  assert_equal '{"four":{"type":"integer","minimum":4,"maximum":4}} required',
               rules("AgentSchemaNumber", Field.scalar_field("four", :integer, false, 0))
  assert_equal '{"odd":{"type":"integer","maximum":7,"description":' \
               '"Must be a number, less than or equal to 7, other than 3."}}',
               rules("AgentSchemaNumber", Field.scalar_field("odd", :integer, false, 0))
  assert_equal '{"whole":{"type":"integer"}}',
               rules("AgentSchemaNumber", Field.scalar_field("whole", :integer, false, 0))
  assert_equal '{"digits":{"type":"string","description":"Must be a whole number, greater than 0."}} required',
               rules("AgentSchemaText", text_field("digits"))
end

test "the other rules are sentences" do
  assert_equal '{"slug":{"type":"string","description":"Must match /\\\\A[a-z]+\\\\z/. Must not be one of new, edit."}} required',
               rules("AgentSchemaText", text_field("slug"))
  assert_equal '{"login":{"type":"string","description":"Must be unique within its scope."}}',
               rules("AgentSchemaText", text_field("login"))
  assert_equal '{"secret":{"type":"string"}}', rules("AgentSchemaText", text_field("secret"))
  assert_equal '{"terms":{"type":"string","description":"Must be one of 1, true."}}',
               rules("AgentSchemaText", Field.scalar_field("terms", :string, false, nil))
  assert_equal '{"gone":{"type":"string","description":"Must be blank."}}', rules("AgentSchemaText", text_field("gone"))
  assert_equal '{"ends":{"type":"integer","description":"Must be greater than another value of the record, less than 9."}}',
               rules("AgentSchemaText", Field.scalar_field("ends", :integer, false, 0))
end

test "a sentence names another attribute only where the program may send it" do
  fields = [text_field("login"), text_field("account_id"), text_field("secret"), text_field("secret_confirmation")]
  made = Cybertrain::Agent::Tool.new("t", :create, "POST", "/t", "t", "t", ["AgentSchemaText"], fields, Field.no_words, "")
  text = JSON.generate(made.tool_input_schema)
  assert_includes text, "Must be unique for each account_id."
  assert_includes text, "Must equal secret_confirmation when that is given."
end

test "a rule with if: or unless: is a sentence and requires nothing" do
  assert_equal '{"body":{"type":"string","description":"Must not be blank (if published?). ' \
               'Must have at least 10 characters (if published?)."}}', rules("AgentSchemaText", text_field("body"))
  assert_equal '{"note":{"type":"string","description":"Must not be blank (unless draft?)."}}',
               rules("AgentSchemaText", text_field("note"))
end

test "a rule with on: counts where it runs" do
  plain = '":{"type":"string"}}'
  present = '":{"type":"string","minLength":1}}'
  assert_equal "{\"made#{present} required", rules("AgentSchemaContext", text_field("made"))
  assert_equal "{\"made#{plain}", rules("AgentSchemaContext", text_field("made"), :update)
  assert_equal "{\"changed#{plain}", rules("AgentSchemaContext", text_field("changed"))
  assert_equal "{\"changed#{present}", rules("AgentSchemaContext", text_field("changed"), :update)
  assert_equal "{\"both#{present} required", rules("AgentSchemaContext", text_field("both"))
  assert_equal "{\"setup#{plain}", rules("AgentSchemaContext", text_field("setup"))
  # Under an updated record a nested one may be new or not.
  nested = Field.nested_field("items", :object, ["AgentSchemaContext"],
                              [text_field("made"), text_field("changed"), text_field("both"), text_field("setup")])
  assert_equal '{"items":{"type":"object","properties":{' \
               '"made":{"type":"string","description":"Must not be blank (when created)."},' \
               '"changed":{"type":"string","description":"Must not be blank (when updated)."},' \
               '"both":{"type":"string","minLength":1,"description":"Needed for a new record."},"setup":{"type":"string"}},"additionalProperties":false}}',
               rules("", nested, :update)
end

# A value the schema of one property takes, sent as JSON would be.
def sample(name, property)
  # No keyword holds a pattern.
  return "ABC" if name == "code"
  return Cybertrain::Cast.array(property["enum"])[0] if property.key?("enum")

  case property["type"]
  when "integer", "number" then 1
  when "boolean" then true
  when "string"
    return "2026-12-25" if property["format"] == "date"
    return "2026-12-25T10:00:00Z" if property["format"] == "date-time"
    return "1" if name == "terms"

    "x" * [Cybertrain::Cast.int(property["minLength"]), 1].max
  else ""
  end
end

# What the tool's schema requires, less `left_out`.
def least_input(name, left_out = "")
  schema = tool(name).tool_body_schema
  level = Cybertrain::Cast.hash(Cybertrain::Cast.hash(schema["properties"])[tool(name).tool_key])
  properties = Cybertrain::Cast.hash(level["properties"])
  out = Cybertrain::Cast.empty_hash
  Cybertrain::Cast.array(level["required"]).each do |item|
    key = Cybertrain::Cast.str(item)
    out[key] = sample(key, Cybertrain::Cast.hash(properties[key])) unless key == left_out
  end
  out
end

# What no rule of Ticket asks for, and the table does.
SAVED_ALONE = ["starts_at", "ends_at"]

def required_names(name) = least_input(name).keys

# The attributes with an error, of a record made of `values`.
def refused_names(name, values, context = :create)
  out = Array.new(0) { "" }
  case name
  when "articles"
    record = Article.new(values)
    record.valid?(context)
    record.errors.each { |attr, _message| out << attr.to_s }
  when "comments"
    # article_id comes from the path.
    record = Comment.new(values)
    record.article_id = 1
    record.valid?(context)
    record.errors.each { |attr, _message| out << attr.to_s }
  when "events"
    record = Event.new(values)
    record.valid?(context)
    record.errors.each { |attr, _message| out << attr.to_s }
  when "memos"
    record = Memo.new(values)
    record.valid?(context)
    record.errors.each { |attr, _message| out << attr.to_s }
  else
    record = Ticket.new(values)
    record.valid?(context)
    record.errors.each { |attr, _message| out << attr.to_s }
  end
  out
end

test "what a create requires is enough for the model, and nothing of it is spare" do
  assert_equal ["status", "code", "note", "stage", "level", "seat", "due_on", "opened_on", "terms",
                "starts_at", "ends_at"],
               required_names("tickets_create")
  assert_equal ["title", "body"], required_names("articles_create")
  assert_equal ["commenter", "body"], required_names("comments_create")
  assert_equal ["name", "venue_id"], required_names("events_create")
  assert_equal Field.no_words, required_names("memos_create")
  ["articles", "comments", "events", "memos", "tickets"].each do |name|
    assert_equal Field.no_words, refused_names(name, least_input("#{name}_create"))
    required_names("#{name}_create").each do |left_out|
      next if SAVED_ALONE.include?(left_out)

      assert_equal [left_out], refused_names(name, least_input("#{name}_create", left_out)).uniq
    end
  end
end

test "a create requires what the table takes no NULL for" do
  SAVED_ALONE.each do |left_out|
    record = Ticket.new(least_input("tickets_create", left_out))
    assert record.valid?
    message = assert_raises(Cybertrain::DB::Error) { record.save }
    assert_includes message, "NOT NULL constraint failed: tickets.#{left_out}"
  end
  assert Ticket.new(least_input("tickets_create")).save
end

test "a callback before the save may give the table its value" do
  needed = '"description":"Needed for a new record, unless the application sets it."}'
  # before_create, and before_validation.
  assert_equal "{\"type\":\"object\",\"properties\":{\"came_at\":{\"type\":\"string\",\"format\":\"date-time\",#{needed}," \
               "\"created_at\":{\"type\":\"string\",\"format\":\"date-time\"}},\"additionalProperties\":false}",
               input("visits_create")
  assert_includes input("memos_create"), "\"written_at\":{\"type\":\"string\",\"format\":\"date-time\",#{needed}"
  assert !input("visits_update").include?("Needed")
  assert Visit.new.save
end

test "the default of a date attribute is a date to its rules" do
  assert_includes input("tickets_create"), '"until_on":{"type":"string","format":"date"'
  assert !required_names("tickets_create").include?("until_on")
end

test "an empty string clears exactly what the update's schema says it does" do
  schema = tool("tickets_update").tool_input_schema
  properties = Cybertrain::Cast.hash(schema["properties"])
  cleared = Array.new(0) { "" }
  tool("tickets_update").tool_fields.each do |field|
    next unless Cybertrain::Agent::Schema.clearable?(field)

    name = field.field_name
    values = least_input("tickets_create")
    values[name] = ""
    property = Cybertrain::Cast.hash(properties[name])
    said = Cybertrain::Cast.str(property["description"]).include?("An empty string clears it.")
    assert_equal "#{name} #{said}", "#{name} #{!refused_names("tickets", values, :update).include?(name)}"
    cleared << name if said
  end
  assert_equal ["mood", "rank", "extras", "closed_on"], cleared
  assert_equal '{"type":"string","enum":["calm","cross",""],"description":"An empty string clears it."}',
               JSON.generate(properties["mood"])
  assert_equal '{"type":"string","enum":["triage","work"]}', JSON.generate(properties["stage"])
  assert_equal '{"type":"string","description":"JSON as text. An empty string clears it."}',
               JSON.generate(properties["extras"])
end

test "with a before_validation callback a presence rule is a sentence" do
  assert_includes input("memos_create"), '"title":{"type":"string","description":"Must not be blank."}'
  assert !input("memos_create").include?("required")
end

test "without the delete an update cannot delete rows of its associations" do
  assert_includes input("tickets_create"), '"tag_ids":{"type":"array","items":{"type":"integer"}}'
  assert_includes input("tickets_create"), '"parcel_ids":{"type":"array","items":{"type":"integer"}}'
  # The tags themselves stay.
  assert_includes input("tickets_update"),
                  '"tag_ids":{"type":"array","items":{"type":"integer"},"description":"Replaces the whole list."}'
  assert !input("tickets_update").include?("parcel_ids")
  assert_includes input("tickets_update"),
                  '"receipt_attributes":{"type":"object","properties":{"id":{"type":"integer","minimum":1},' \
                  '"number":{"type":"string","minLength":1},"ticket_id":{"type":"integer"}},"required":["id"]'
  assert_includes input("tickets_create"),
                  '"receipt_attributes":{"type":"object","properties":{"number":{"type":"string","minLength":1},' \
                  '"ticket_id":{"type":"integer"}},"required":["number"]'
end

test "the generated Store calls the application's models" do
  store = Cybertrain::Agent.store
  assert store.verify_agent("ctat_other").nil?
  grant = store.verify_agent("ctat_known")
  raise "no grant" if grant.nil?

  assert_equal 3, grant.agent_token_id
  assert_equal 7, grant.agent_user_id
  entry = Cybertrain::Agent::Entry.new(grant)
  assert_equal "laptop", entry.agent_token_name
  entry.agent_tool = "articles_create"
  id = store.start_agent_event(entry)
  entry.agent_result = "done"
  entry.agent_status = 201
  assert store.finish_agent_event(id, entry).nil?
  assert_equal ["start articles_create by laptop", "finish 1 done 201"], AgentEvent::LINES
end

test "the base Store knows no token" do
  base = Cybertrain::Agent::Store.new
  assert base.verify_agent("ctat_known").nil?
  assert_equal 0, base.start_agent_event(Cybertrain::Agent::Entry.new(Cybertrain::Agent::Grant.new(1, 2, "x")))
end

test "the subsystem is a registered feature" do
  assert_includes Cybertrain::Features.feature_names, "agent"
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- its fixture defines Article, Comment and Event, which other fixtures define too (D143)
