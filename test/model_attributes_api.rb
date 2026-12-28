require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/http/query"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"
require "stringio"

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
  assert_equal 1, User.where("users.email" => " Find@Example.com ").count
  assert_equal "where: email takes a value, not Arel.sql; write where(Arel.sql(\"...\"))",
               assert_raises("ArgumentError") { User.where(email: Arel.sql("LOWER('X')")) }
  assert_equal "x@y.z", User.normalize_value_for(:email, " X@Y.Z ")
  assert_equal " kept ", User.normalize_value_for(:note, " kept ")
end

test "where.not, a list, a Range and update_all normalize too" do
  assert_equal 0, User.where(email: "find@example.com").where.not(email: " FIND@Example.com").count
  assert_equal 1, User.where(email: [" FIND@Example.com", nil]).count
  assert_equal 0, User.where(email: "find@example.com").where.not(email: ["x", "FIND@Example.com "]).count
  assert_equal 1, User.where(email: " FIND@example.com".."FINE").count
  assert_equal 1, User.where(email: "find@example.com").update_all(email: " Other@Example.com ")
  assert_equal "other@example.com", User.find_by!(email: "other@example.com").email
  assert_equal 1, User.where(email: "other@example.com").update_all(email: nil)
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
  # And reload gives it its default back.
  user.reload
  assert_equal false, user.remember
  assert_equal 3, user.retries
  assert_nil user.note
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

# Malformed input (docs/design.md D188).
test "a store key is not written over stored text that is no object" do
  Cybertrain.logger = Cybertrain::Logger.new(StringIO.new) # the unreadable cell's warning
  user = User.create!(name: "store")
  ["{\"theme\":", "[1]"].each do |text|
    Cybertrain::DB.with { |c| c.execute("UPDATE users SET settings = ? WHERE id = ?", [text, user.id]) }
    user.reload
    assert_nil user.theme
    refute user.update(theme: "dark")
    assert_equal ["is invalid"], user.errors[:settings]
    user.reload
    assert_equal text, user.settings_before_type_cast
    assert user.update(name: "other", settings: { "theme" => "dark" })
    assert_equal "dark", Cybertrain::Cast.str(User.find(user.id).theme)
  end
end

test "the bulk writes normalize the values, as the writers do" do
  User.insert_all([{ email: " A@B.C ", phone: "1-2" }, { email: nil, phone: "3 4" }])
  rows = User.order(id: :desc).limit(2).to_a.reverse.map { |u| [u.email.to_s, u.phone.to_s] }
  assert_equal [["a@b.c", "12"], ["", "34"]], rows
  id = User.order(id: :desc).first!.id
  User.upsert_all([{ id: id, email: " D@E ", name: " x " }])
  assert_equal ["d@e", "x"], [User.find(id).email.to_s, User.find(id).name.to_s]
  User.upsert({ id: id, email: " F@G ", name: nil })
  assert_equal ["f@g", "anonymous"], [User.find(id).email.to_s, User.find(id).name.to_s]
end

test "a decimal without a precision refuses Infinity and NaN, and an unrelated save leaves a stored Infinity" do
  user = User.new(name: "credit", credit: "1e999")
  refute user.save
  assert_equal ["is not a number"], user.errors[:credit]
  user.credit = 0.0 / 0.0
  refute user.save
  user.credit = 1.5
  assert user.save
  assert user.update(credit: "")
  assert_nil user.credit
  Cybertrain::DB.with { |c| c.execute("UPDATE users SET credit = 9e999 WHERE id = ?", [user.id]) }
  found = User.find(user.id)
  assert found.update(name: "renamed")
  refute found.credit.nil?
  refute User.find(user.id).credit.finite?
end

test "a list of the request is kept in a json column as any Array is" do
  sent = Cybertrain::Query.parse("settings[tags][]=b&settings[tags][]=a").permit(settings: { tags: [] })
  user = User.create!(sent)
  assert_equal({ "tags" => ["b", "a"] }, user.settings)
  assert_equal({ "tags" => ["b", "a"] }, User.find(user.id).settings)
end

test "the bulk writes and where of a model that normalizes take only permitted parameters too" do
  sent = Cybertrain::Query.parse("row[email]=x&row[credit]=9&rows[][email]=x&names[]=email")
  count = User.count
  assert_raises("ForbiddenAttributesError") { User.insert(sent[:row]) }
  assert_raises("ForbiddenAttributesError") { User.insert!(sent[:row]) }
  assert_raises("ForbiddenAttributesError") { User.upsert(sent[:row], conflict: [:id]) }
  assert_raises("ForbiddenAttributesError") { User.insert_all([sent[:row]]) }
  assert_raises("ForbiddenAttributesError") { User.insert_all(sent[:rows]) }
  assert_raises("ForbiddenAttributesError") { User.insert_all(sent[:row]) }
  assert_raises("ForbiddenAttributesError") { User.where(id: 1).update_all(sent[:row]) }
  assert_raises("ArgumentError") { User.insert_all(sent[:names]) }
  assert_equal count, User.count
  # A value that is parameters itself matches no row, not its text.
  User.create!(name: sent[:row].to_s)
  assert_equal 0, User.where(name: sent[:row]).count
  User.insert_all([sent[:row].permit(:email)])
  assert_equal "x", User.find_by!(email: " X ").email
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_attributes fixture models (User), which associations defines differently (D143)
