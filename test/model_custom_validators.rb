require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# The custom validators of docs/design.md D145 as the model generator
# writes them: validates_with a Cybertrain::RecordValidator, a validates
# key naming a Cybertrain::EachValidator, validates_each and
# validates_associated, on the checked-in gen/models files of
# test/fixtures/gen_validators. SQLite is FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_validators/db/schema"
require_relative "fixtures/gen_validators/gen/models/note"
require_relative "fixtures/gen_validators/gen/models/person"
require_relative "fixtures/gen_validators/app/validators/email_validator"
require_relative "fixtures/gen_validators/app/validators/goodness_validator"
require_relative "fixtures/gen_validators/app/validators/word_count_validator"
require_relative "fixtures/gen_validators/app/models/note"
require_relative "fixtures/gen_validators/gen/lifted/models/person"

VALIDATORS_FIXTURE = "test/fixtures/gen_validators"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def good_person
  Person.new(first_name: "Ann", last_name: "Lee", email: "ann@example.com")
end

def person_messages(person, context = nil)
  person.valid?(context)
  person.errors.full_messages
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(VALIDATORS_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  assert_equal ["gen/models/note.rb", "gen/models/person.rb"], outputs.keys.sort
  outputs.each { |path, source| assert_equal File.read("#{VALIDATORS_FIXTURE}/#{path}"), source }
end

test "the base record is valid" do
  assert_equal [], person_messages(good_person)
end

test "validates_with calls the RecordValidator with the line's options" do
  p = good_person
  p.last_name = "Evil"
  assert_equal ["This person is evil"], person_messages(p)
  assert_equal ["This person is evil"], p.errors[:base]
end

test "a validates key calls its EachValidator after the built-in rules of the line" do
  p = good_person
  p.email = "nope"
  assert_equal ["Email is not an email"], person_messages(p)
  p.email = ""
  assert_equal ["Email can't be blank", "Email is not an email"], person_messages(p)
end

test "a validator class runs after the built-in rules and blocks, also when its line stands above them" do
  p = good_person
  p.first_name = "ann"
  p.last_name = "Evil"
  p.email = ""
  assert_equal ["Email can't be blank", "Email is not an email", "First name must start with upper case",
                "This person is evil"], person_messages(p)
end

test "the EachValidator gets message:, allow_nil: and on: from its line" do
  p = good_person
  p.nickname = "nick"
  assert_equal [], person_messages(p)
  assert_equal ["Nickname is no address"], person_messages(p, :contact)
  p.nickname = nil
  assert_equal [], person_messages(p, :contact)
end

test "a Range value is the validator's in:, allow_blank: skips a blank value" do
  p = good_person
  p.last_name = "Van Der Berg"
  assert_equal ["Last name has 3 words"], person_messages(p)
  p.last_name = ""
  assert_equal [], person_messages(p)
end

test "validates_each calls its block for each attribute, allow_nil: skips nil" do
  p = good_person
  p.first_name = "ann"
  p.last_name = "lee"
  assert_equal ["First name must start with upper case", "Last name must start with upper case"], person_messages(p)
  p.first_name = nil
  assert_equal ["Last name must start with upper case"], person_messages(p)
end

test "validates_associated checks every loaded note and the mentor, under if:" do
  mentor = good_person
  mentor.save!
  p = good_person
  p.mentor_id = mentor.id
  p.save!
  note = Note.new(person_id: p.id, body: "ok")
  note.save!
  found = Person.find(p.id)
  assert_equal [], person_messages(found)
  Cybertrain::DB.with { |c| c.execute("UPDATE notes SET body = '' WHERE id = ?", [note.id]) }
  found = Person.find(p.id)
  assert_equal ["Notes is invalid"], person_messages(found)
  Cybertrain::DB.with { |c| c.execute("UPDATE people SET email = 'x' WHERE id = ?", [mentor.id]) }
  found = Person.find(p.id)
  assert_equal ["Notes is invalid", "Mentor is invalid"], person_messages(found)
  found.first_name = "Skip"
  assert_equal [], person_messages(found)
end

test "validates refuses an unknown key of a model that has no such validator" do
  msg = assert_raises("ArgumentError") { Note.validates(:body, email: true) }
  assert_includes msg, "validates: unknown option email:"
  # A key switched off names no validator, as in Rails: only the missing rule is refused.
  assert_includes assert_raises("ArgumentError") { Note.validates(:body, email: false, word_count: nil) },
                  "validates: give at least one rule"
  assert_includes assert_raises("ArgumentError") { Person.validates_each(:email) }, "validates_each takes a block"
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_validators fixture models (Note), which associations defines differently (D143)
