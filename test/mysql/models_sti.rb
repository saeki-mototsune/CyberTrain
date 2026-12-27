require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"

# test/model_sti.rb on MySQL, against the server CYBERTRAIN_TEST_MYSQL_URL
# names (script/test-mysql runs this program): single table inheritance
# (docs/design.md D164) on the checked-in generated models of
# test/fixtures/gen_sti, with the original's tests and its snapshot
# (test/model_sti.rb.expected, copied). What differs from the original:
# the database (the fixture schema's tables as hand-written MySQL DDL,
# dropped first).
require_relative "../fixtures/gen_sti/db/schema"
require_relative "../fixtures/gen_sti/gen/models/note"
require_relative "../fixtures/gen_sti/gen/models/user"
require_relative "../fixtures/gen_sti/app/models/note"
require_relative "../fixtures/gen_sti/app/models/user"
require_relative "../fixtures/gen_sti/app/models/admin"
require_relative "../fixtures/gen_sti/app/models/guest"
require_relative "../fixtures/gen_sti/app/models/super_admin"

STI_FIXTURE = "test/fixtures/gen_sti"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

TABLE_OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
CREATE_TABLES_SQL =
  "CREATE TABLE users (id BIGINT AUTO_INCREMENT PRIMARY KEY, type VARCHAR(255), name VARCHAR(255) NOT NULL, " \
  "level BIGINT NOT NULL DEFAULT 0, created_at DATETIME(6) NOT NULL, updated_at DATETIME(6) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE notes (id BIGINT AUTO_INCREMENT PRIMARY KEY, user_id BIGINT NOT NULL, body VARCHAR(255) NOT NULL, " \
  "FOREIGN KEY (user_id) REFERENCES users(id))#{TABLE_OPTIONS};"
Cybertrain::DB.connect(URL, size: 1)
Cybertrain::DB.with { |c| MySQLTestTables.drop(c, ["notes", "users"]) }
Cybertrain::DB.with { |c| c.exec_script(CREATE_TABLES_SQL) }

def names(rel)
  rel.to_a.map { |u| "#{u.name}:#{u.kind}" }
end

User.create!(name: "Uma", level: 1)
Admin.create!(name: "Ada", level: 5)
SuperAdmin.create!(name: "Sam", level: 9)
Guest.create!(name: "Gus")

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(STI_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{STI_FIXTURE}/#{path}"), source }
  assert_equal 2, outputs.size
end

test "new and create write the class name to type; the table model leaves it nil" do
  assert_equal "Admin", Admin.new.type
  assert_equal "SuperAdmin", SuperAdmin.new(name: "x").type
  assert_nil User.new.type
  assert_equal "Guest", Guest.find_by(name: "Gus").type
  assert_equal "Guest", Guest.new.model_name
end

test "the table model's queries build each row's class" do
  assert_equal ["Uma:user", "Ada:admin", "Sam:super admin", "Gus:guest"], names(User.order(:id))
  ada = User.find_by(name: "Ada")
  assert ada.is_a?(Admin)
  if ada.is_a?(Admin)
    assert ada.can_moderate?
  end
  assert User.find_by(name: "Sam").is_a?(SuperAdmin)
  refute User.find_by(name: "Uma").is_a?(Admin)
end

test "a subclass's queries see its rows and its descendants'" do
  assert_equal ["Ada:admin", "Sam:super admin"], names(Admin.order(:id))
  assert_equal ["Sam:super admin"], names(SuperAdmin.all)
  assert_equal ["Gus:guest"], names(Guest.all)
  assert_equal 2, Admin.count
  assert_equal ["Ada:admin", "Sam:super admin"], names(Admin.senior.order(:id))
  assert_equal ["Sam:super admin"], names(Admin.named("Sam"))
  assert_nil Admin.find_by(name: "Gus")
  assert_equal "SELECT * FROM `users` WHERE `type` IN (?, ?) AND `level` = ?", Admin.where(level: 5).to_sql
end

test "callbacks run for the table model, then for the record's own classes" do
  STI_LOG.clear
  Admin.create!(name: "Al", level: 1)
  assert_equal ["User before_save Al", "Admin before_save Al"], STI_LOG
  STI_LOG.clear
  Guest.create!(name: "Gil")
  assert_equal ["User before_save Gil"], STI_LOG
  Admin.where(name: "Al").delete_all
  Guest.where(name: "Gil").delete_all
end

test "a subclass runs the table model's validations, then its own" do
  a = Admin.new
  refute a.valid?
  assert_equal ["Name can't be blank", "Level must be greater than 0"], a.errors.full_messages
  u = User.new(name: "admin")
  assert u.valid?
  g = Guest.new(name: "admin")
  refute g.valid?
  assert_equal ["Name must not be admin"], g.errors.full_messages
  assert Admin.new(name: "admin", level: 1).valid?
end

test "the bulk writes of a subclass fill in its type; one that is given stays" do
  made = Admin.insert_all([{ name: "b1", level: 1 }, { name: "b2", level: 2 }])
  assert_equal ["b1:admin", "b2:admin"], names(User.where(id: made.map { |row| row["id"] }).order(:id))
  SuperAdmin.insert({ name: "b3" })
  Guest.insert!({ name: "b4", type: "Admin" })
  Guest.insert_all!([{ "name" => "b5", "type" => nil }])
  Guest.upsert_all([{ name: "b6" }])
  Admin.upsert({ name: "b7" })
  Admin.upsert({ name: "b8", created_at: Time.at(0), updated_at: Time.at(0) }, conflict: [:id])
  User.insert({ name: "b9" })
  assert_equal ["b3:super admin", "b4:admin", "b5:user", "b6:guest", "b7:admin", "b8:admin", "b9:user"],
               names(User.where(name: %w[b3 b4 b5 b6 b7 b8 b9]).order(:name))
  assert_nil User.find_by!(name: "b9").type
  # A row that is there takes the type too.
  uma = User.find_by!(name: "b9")
  Guest.upsert({ id: uma.id, name: "b9" })
  assert_equal ["b9:guest"], names(User.where(id: uma.id))
  User.where_like(:name, "b").delete_all
end

test "the table model's associations work on a subclass" do
  ada = Admin.find_by!(name: "Ada")
  Note.create!(user_id: ada.id, body: "hi")
  assert_equal ["hi"], ada.notes.to_a.map { |n| n.body }
  assert_equal "Ada:admin", "#{Note.first.user.name}:#{Note.first.user.kind}"
end

test "an unknown type is read as the table model" do
  Cybertrain::DB.with { |c| c.execute("INSERT INTO users (type, name, level, created_at, updated_at) VALUES ('Robot', 'Rob', 0, '2026-12-19 00:00:00', '2026-12-19 00:00:00')") }
  rob = User.find_by!(name: "Rob")
  assert_equal "user", rob.kind
  assert_equal "Robot", rob.type
  User.where(name: "Rob").delete_all
end

# The generator's refusal for one more app/models file of the fixture.
def sti_error(file, source)
  infos = Cybertrain::Gen::ModelScan.scan_dir(STI_FIXTURE + "/app/models")
  extra = Cybertrain::Gen::ModelScan.scan_source(file, source)
  infos << extra unless extra.nil?
  assert_raises("ModelScan::Error") do
    Cybertrain::Gen::ModelValidation.validate_all(Cybertrain::Schema.current, infos,
                                                  Cybertrain::Gen::SchemaPlaces.absent)
  end
end

test "a subclass may not declare associations and the other declarations of the table's model" do
  {
    "belongs_to :note" => "associations",
    "validates :name, presence: true, if: :ready?" => "if: / unless: on validates",
    "validate :check" => "validate, validates_with or validates_associated",
    "validates :name, uniqueness: true" => "uniqueness validations",
    "encrypts :name" => "encrypts",
    "enum :level, { low: 0, high: 1 }" => "enum"
  }.each do |line, what|
    msg = sti_error("app/models/boss.rb", "class Boss < Admin
  #{line}
  def ready? = true
  def check = nil
end
")
    assert_equal "app/models/boss.rb:1: class Boss < Admin: a single table inheritance subclass cannot declare " \
                 "#{what} yet; declare it in Admin's table model (D164)", msg
  end
end

test "a subclass needs a type column, and cannot be a table's model" do
  assert_equal "app/models/memo.rb:1: class Memo < Note: single table inheritance keeps the class name in a " \
               "`type` column, and notes has none (add t.string \"type\")",
               sti_error("app/models/memo.rb", "class Memo < Note
end
")
  assert_equal "app/models/note.rb:1: class Note < User: Note is the model of a table of its own; a single table " \
               "inheritance subclass keeps its rows in users",
               sti_error("app/models/note.rb", "class Note < User
  belongs_to :user
end
")
end

test "a class whose superclass is no model is left alone" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(STI_FIXTURE + "/app/models")
  infos << Cybertrain::Gen::ModelScan.scan_source("app/models/plain.rb", "class Plain < Struct
end
")
  validated = Cybertrain::Gen::ModelValidation.validate_all(Cybertrain::Schema.current, infos,
                                                            Cybertrain::Gen::SchemaPlaces.absent)
  names = Array.new(0) { "" }
  validated.each { |v| v.sti_subclasses.each { |sub| names << "#{sub.name}<#{sub.parent}:#{sub.type_names.join(",")}" } }
  assert_equal ["Admin<User:Admin,SuperAdmin", "Guest<User:Guest", "SuperAdmin<Admin:SuperAdmin"], names
end

def delegated_error(line)
  assert_raises("ModelScan::Error") do
    Cybertrain::Gen::ModelScan.scan_source("app/models/note.rb", "class Note
  #{line}
end
")
  end
end

test "delegated_type takes types: first, as a literal list, then dependent: :destroy and optional:" do
  assert_equal "app/models/note.rb:2: delegated_type :item: types: comes first, as %w[Model ...]",
               delegated_error("delegated_type :item, dependent: :destroy, types: %w[User]")
  assert_equal "app/models/note.rb:2: delegated_type :item: types: takes %w[Model ...] or [\"Model\", ...]",
               delegated_error("delegated_type :item, types: TYPES")
  assert_equal "app/models/note.rb:2: delegated_type :item: types: takes %w[Model ...] or [\"Model\", ...] (got User)",
               delegated_error("delegated_type :item, types: [User]")
  assert_equal "app/models/note.rb:2: delegated_type :item: dependent: takes :destroy (got :nullify)",
               delegated_error("delegated_type :item, types: %w[User], dependent: :nullify")
  assert_equal "app/models/note.rb:2: delegated_type :item: unknown option touch: true (it takes types:, " \
               "dependent: and optional:)", delegated_error("delegated_type :item, types: %w[User], touch: true")
  assert_equal "app/models/note.rb:2: delegated_type :item: types: names no model",
               delegated_error("delegated_type :item, types: %w[]")
end

Cybertrain::Test.run!
