require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# The attributes API (docs/design.md D154): normalizes, attribute and
# store_accessor, on the checked-in gen/models file of
# test/fixtures/gen_attributes. SQLite is FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_attributes/db/schema"
require_relative "fixtures/gen_attributes/gen/models/user"
require_relative "fixtures/gen_attributes/app/models/user"

ATTRIBUTES_FIXTURE = "test/fixtures/gen_attributes"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

test "the checked-in gen/models file matches the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(ATTRIBUTES_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{ATTRIBUTES_FIXTURE}/#{path}"), source }
  assert_equal 1, outputs.size
end

test "normalizes applies on the writer, on new and on update, and nil stays nil" do
  user = User.new(email: "  Ada@Example.COM ", phone: "+81 (90) 1234-5678")
  assert_equal "ada@example.com", user.email
  assert_equal "819012345678", user.phone
  user.email = " B@X.ORG"
  assert_equal "b@x.org", user.email
  user.email = nil
  assert_nil user.email
  user.save!
  user.update(email: " C@X.org ")
  assert_equal "c@x.org", User.find(user.id).email
end

test "apply_to_nil: true runs the normalizer on nil too" do
  user = User.new(name: nil)
  assert_equal "anonymous", user.name
  user.name = "  Bob "
  assert_equal "Bob", user.name
end

test "where and find_by normalize the value as the writer does" do
  User.create!(email: "find@example.com")
  assert_equal "find@example.com", User.find_by(email: "  FIND@example.com").email
  assert_equal 1, User.where(email: " Find@Example.com ").count
  assert_equal 1, User.where(email: ["find@example.com"]).count
  assert_equal "x@y.z", User.normalize_value_for(:email, " X@Y.Z ")
  assert_equal " kept ", User.normalize_value_for(:note, " kept ")
end

test "attribute declares a typed value with its default, never saved" do
  user = User.new
  assert_equal false, user.remember
  assert_equal 3, user.retries
  assert_nil user.note
  user.assign_attributes("remember" => "1", "retries" => "5", "note" => "hi")
  assert_equal true, user.remember
  assert_equal 5, user.retries
  assert_equal "hi", user.read_attribute(:note)
  user.write_attribute(:retries, "7")
  assert_equal 7, user.retries
  user.save!
  loaded = User.find(user.id)
  assert_equal false, loaded.remember
  assert_equal 3, loaded.retries
end

test "store_accessor reads and writes keys of the json column" do
  user = User.new(theme: "dark")
  assert_equal "dark", user.theme
  assert_nil user.locale
  assert_equal true, user.settings_changed?
  user.save!
  loaded = User.find(user.id)
  assert_equal "dark", loaded.theme
  loaded.locale = "ja"
  assert_equal true, loaded.settings_changed?
  loaded.save!
  again = User.find(user.id)
  assert_equal "ja", again.locale
  assert_equal "dark", again.theme
  assert_equal "ja", again.settings["locale"]
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_attributes fixture models (User), which associations defines differently (D143)
