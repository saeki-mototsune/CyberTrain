require "tmpdir"
require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator"
require "cybertrain/generator/test_data_emitter"
require_relative "support/file_tree"

# What gen writes for, and refuses of, keys that are not an integer `id`
# (docs/design.md D277). test/model_keys.rb runs the generated models of
# test/fixtures/gen_model_keys, test/key_files.rb those of gen_key_files.
# Text only: CRuby-portable.
require_relative "fixtures/gen_key_files/db/schema"

KEY_ROOTS = Array.new(0) { "" }
at_exit { KEY_ROOTS.each { |root| FileTree.remove(root) if File.directory?(root) } }

# An application root of its own with these files.
def key_root(files)
  root = Dir.mktmpdir("cybertrain-gen-keys")
  KEY_ROOTS << root
  %w[app app/models test test/fixtures].each { |dir| Dir.mkdir("#{root}/#{dir}") }
  files.each { |path, source| File.write("#{root}/#{path}", source) }
  root
end

def key_outputs(definition, root)
  Cybertrain::Gen::ModelPlaces.name_tables(definition, Cybertrain::Gen::ModelPlaces.scan_dir("#{root}/app/models"))
  Cybertrain::Gen::ModelsEmitter.outputs(definition, Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models"))
end

def key_refusal(definition, files)
  root = key_root(files)
  begin
    key_outputs(definition, root)
    "none"
  rescue ArgumentError => e
    e.message.sub("#{root}/", "")
  end
end

def key_model(name, body) = { "app/models/#{name.downcase}.rb" => "class #{name} < ApplicationRecord\n  #{body}\nend\n" }

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  outputs = key_outputs(KEY_FILES_SCHEMA, "test/fixtures/gen_key_files")
  outputs.each { |path, source| assert_equal File.read("test/fixtures/gen_key_files/#{path}"), source }
  assert_equal 2, outputs.size
end

test "a reference of another type than the key it refers to is refused" do
  s = Cybertrain::Schema.define do |d|
    d.create_table("people", id: :uuid) { |t| t.string "name" }
    d.create_table("pets") { |t| t.integer "person_id" }
  end
  assert_equal "app/models/pet.rb:2: belongs_to :person: pets.person_id is an integer, and the key of people is a String; make it a column of " \
               "the same type (t.references ..., type: :uuid)", key_refusal(s, key_model("Pet", "belongs_to :person"))
end

test "self.primary_key names the key of db/schema.rb, or a String column of a table without one" do
  s = Cybertrain::Schema.define do |d|
    d.create_table("pets") { |t| t.string "code" }
    d.create_table("counts", id: false) { |t| t.integer "number" }
  end
  assert_equal "app/models/pet.rb:2: primary_key of Pet: the key of pets in db/schema.rb is id; make code the key there: " \
               "create_table \"pets\", primary_key: \"code\"", key_refusal(s, key_model("Pet", "self.primary_key = \"code\""))
  assert_equal "app/models/pet.rb:2: primary_key of Pet: no column pets.key", key_refusal(s, key_model("Pet", "self.primary_key = :key"))
  assert_equal "app/models/count.rb:2: primary_key of Count: counts.number is not a String, and the database gives a new row none; " \
               "make it the key in db/schema.rb: create_table \"counts\", primary_key: \"number\"",
               key_refusal(s, key_model("Count", "self.primary_key = \"number\""))
  assert_equal "app/models/pet.rb:2: implicit_order_column of Pet: no column pets.born_at",
               key_refusal(s, key_model("Pet", "self.implicit_order_column = \"born_at\""))
  assert_equal "none", key_refusal(s, key_model("Pet", "self.primary_key = \"id\""))
end

test "an `id` column beside a key of another name is refused" do
  s = Cybertrain::Schema.define { |d| d.create_table("pets", primary_key: "pet_id") { |t| t.string "id" } }
  assert_includes key_refusal(s, key_model("Pet", "validates :id, presence: true")),
                  "table pets: `id` is the key pet_id in the model, so no other column can have the name; rename the column"
end

test "files and rich text need tables that can hold the key" do
  s = Cybertrain::Schema.define do |d|
    d.create_table("people", id: :uuid) { |t| t.string "name" }
    d.create_table("action_text_rich_texts") { |t| t.references :record, polymorphic: true }
    d.create_table("active_storage_blobs", id: :uuid) { |t| t.string "key" }
  end
  assert_includes key_refusal(s, key_model("Person", "has_rich_text :bio")),
                  "action_text_rich_texts.record_id is an integer, and the key of people is a String"
  assert_includes key_refusal(s, key_model("Person", "has_one_attached :face")),
                  "the key of active_storage_blobs is a String, and CyberTrain numbers the rows of that table"
end

def key_rows(definition, files)
  root = key_root(files)
  Cybertrain::Gen::ModelPlaces.name_tables(definition, Cybertrain::Gen::ModelPlaces.scan_dir("#{root}/app/models"))
  Cybertrain::Gen::FixtureScan.scan(root, definition, Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models"))
end

test "fixtures: a label stands for Rails' UUID, and a String key is written as given" do
  s = Cybertrain::Schema.define do |d|
    d.create_table("people", id: :uuid) { |t| t.string "name" }
    d.create_table("pets", primary_key: "code", id: :string) { |t| t.uuid "person_id" }
    d.create_table("toys", primary_key: "toy_id") { |t| t.string "pet_code" }
    d.create_table("toy_notes") { |t| t.string "body" }
  end
  files = key_model("Pet", "belongs_to :person").merge(key_model("Toy", "belongs_to :pet, foreign_key: :pet_code"))
  files["app/models/toy_note.rb"] = "class ToyNote < ApplicationRecord\n  belongs_to :toy, foreign_key: :id\nend\n"
  files["test/fixtures/people.yml"] = "one:\n  name: Ann\n"
  files["test/fixtures/pets.yml"] = "rex:\n  person: one\nmia:\n  code: it's\n"
  files["test/fixtures/toys.yml"] = "ball:\n  pet: rex\nbone:\n  toy_id: 7\n"
  files["test/fixtures/toy_notes.yml"] = "worn:\n  toy: ball\n"
  data = Cybertrain::Gen::TestDataEmitter.emit(s, key_rows(s, files))
  # Digest::UUID.uuid_v5(Digest::UUID::OID_NAMESPACE, "one"), and CRC-32s.
  one = "aa67c98c-d81f-5a9c-b0bc-26caa0051aea"
  rex = Cybertrain::Gen::Crc32.fixture_id("rex")
  ball = Cybertrain::Gen::Crc32.fixture_id("ball")
  assert_includes data, "(\\\"id\\\", \\\"name\\\") VALUES ('#{one}', 'Ann')"
  assert_includes data, "(\\\"code\\\", \\\"person_id\\\") VALUES ('#{rex}', '#{one}')"
  assert_includes data, "(\\\"code\\\") VALUES ('it''s')"
  assert_includes data, "(\\\"toy_id\\\", \\\"pet_code\\\") VALUES (#{ball}, '#{rex}')"
  assert_includes data, "(\\\"toy_id\\\") VALUES (7)"
  assert_includes data, "INTO \\\"toy_notes\\\" (\\\"id\\\") VALUES (#{ball})"
  assert_includes data, "IDS_pets = [\"#{rex}\", \"it's\"].freeze"
  assert_includes data, "IDS_toys = [#{ball}, 7].freeze"
  assert_includes data, "Pet.find(Cybertrain::Test.fixture_key(\"pets\", label,"
  assert_includes data, "Toy.find(Cybertrain::Test.fixture_id(\"toys\", label,"
end

Cybertrain::Test.run!
