require "tmpdir"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/http/query"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require "cybertrain/generator/fixture_scan"
require_relative "support/schema_tables"

# Model enums as the model generator writes them (docs/design.md D136):
# the checked-in gen/models files of test/fixtures/gen_enum, with the
# fixture's app/models files, driven against SQLite. User has integer
# enums (role, with a default; status, nullable, from a Hash, prefixed),
# Task string ones and the options (validate:, suffix:, scopes: false,
# prefix: :as, instance_methods: false). The scan's and the validation's
# refusals are at the end. SQLite is FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_enum/db/schema"
require_relative "fixtures/gen_enum/gen/models/task"
require_relative "fixtures/gen_enum/gen/models/user"
require_relative "fixtures/gen_enum/app/models/task"
require_relative "fixtures/gen_enum/app/models/user"

ENUM_FIXTURE = "test/fixtures/gen_enum"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def reset_enum_tables
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM tasks; DELETE FROM users; DELETE FROM sqlite_sequence;") }
end

def stored_cell(sql)
  rows = Cybertrain::DB.with { |c| c.execute(sql) }
  Cybertrain::Cast.str(rows[0]["v"])
end

# The message ModelScan or ModelValidation refuses `line` in a User model
# with, "" when it is accepted.
def enum_refusal(line)
  source = "class User\n  #{line}\nend\n"
  begin
    infos = Cybertrain::Gen::ModelScan.scan_source("app/models/user.rb", source)
    list = [infos]
    Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, list)
  rescue StandardError => e
    return e.message
  end
  ""
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(ENUM_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  assert_equal ["gen/models/task.rb", "gen/models/user.rb"], outputs.keys
  outputs.each do |path, source|
    Cybertrain::Test.count_assertion
    flunk("fixture stale: #{path}") unless File.read(ENUM_FIXTURE + "/" + path) == source
  end
end

test "the scan reads each enum line's labels, values and options" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(ENUM_FIXTURE + "/app/models")
  task = infos[0].enums
  user = infos[1].enums
  assert_equal ["role", "status"], user.map { |e| e.enum_attr }
  assert_equal ["member", "administrator", "bot"], user[0].enum_labels
  assert_equal ["0", "1", "2"], user[0].enum_values
  assert_equal "member", user[0].enum_default
  assert_equal ["in progress", "done"], user[1].enum_labels
  assert_equal "status", user[1].enum_prefix
  assert_equal ["state", "priority", "kind"], task.map { |e| e.enum_attr }
  assert_equal ["\"open\"", "\"closed\"", "\"presence\""], task[0].enum_values
  assert task[0].enum_validate
  refute task[0].enum_allow_nil
  assert_equal "priority", task[1].enum_suffix
  refute task[1].enum_scopes
  assert_equal "as", task[2].enum_prefix
  refute task[2].enum_instance_methods
  assert task[2].enum_allow_nil
end

test "the reader answers the label, the default included; before_type_cast the value" do
  reset_enum_tables
  user = User.new(name: "ann")
  assert_equal "member", user.role
  assert_equal 0, user.role_before_type_cast
  assert user.member?
  refute user.administrator?
  assert user.status.nil?
  assert user.save
  found = User.find(user.id)
  assert_equal "member", found.role
  assert_equal "0", stored_cell("SELECT role AS v FROM users")
end

test "the writer takes a Symbol, a String or a stored value, and blank is nil" do
  reset_enum_tables
  user = User.new(name: "ann", role: :administrator)
  assert_equal "administrator", user.role
  user.role = "bot"
  assert_equal "bot", user.role
  assert user.bot?
  user.role = 1
  assert_equal "administrator", user.role
  user.status = :done
  assert_equal 5, user.status_before_type_cast
  assert user.status_done?
  user.status = ""
  assert user.status.nil?
  user.status = :done
  user.status = "  "
  assert user.status.nil?
  user.status = :done
  user.status = false
  assert user.status.nil?
  user.status = "in progress"
  assert user.status_in_progress?
  assert user.save
  assert_equal "in progress", User.find(user.id).status
end

test "an unknown label raises ArgumentError, as Rails' enum does" do
  user = User.new(name: "ann")
  assert_equal "'owner' is not a valid role", assert_raises("ArgumentError") { user.role = :owner }
  assert_equal "'7' is not a valid role", assert_raises("ArgumentError") { user.role = 7 }
  assert_equal "'7' is not a valid status", assert_raises("ArgumentError") { User.new(status: "7") }
  assert_equal "member", user.role
end

test "the bang assigns and saves" do
  reset_enum_tables
  user = User.create(name: "ann")
  assert user.administrator!
  assert_equal "administrator", User.find(user.id).role
  assert user.status_done!
  assert_equal "done", User.find(user.id).status
end

test "the class answers the mapping and the scopes, which chain" do
  reset_enum_tables
  assert_equal({ "member" => 0, "administrator" => 1, "bot" => 2 }, User.roles)
  assert_equal({ "in progress" => 2, "done" => 5 }, User.statuses)
  assert_equal({ "open" => "open", "closed" => "closed", "presence" => "presence" }, Task.states)
  User.create(name: "ann")
  User.create(name: "bob", role: :administrator)
  User.create(name: "cy", role: :bot, status: :done)
  assert_equal ["ann"], User.member.to_a.map { |u| u.name }
  assert_equal ["bob", "cy"], User.not_member.order(:id).to_a.map { |u| u.name }
  assert_equal ["cy"], User.where(name: "cy").bot.to_a.map { |u| u.name }
  assert_equal 1, User.status_done.count
  assert_equal 0, User.not_status_done.count
  assert User.find(3).staff?
end

test "where, find_by and where.not take labels" do
  reset_enum_tables
  User.create(name: "ann")
  User.create(name: "bob", role: :administrator)
  User.create(name: "cy", role: :bot)
  assert_equal "bob", User.find_by(role: :administrator).name
  assert_equal "cy", User.find_by(role: "bot").name
  assert_equal 2, User.where(role: [:member, "bot"]).count
  assert_equal 2, User.where.not(role: :member).count
  assert User.where(role: 2).exists?
  assert_raises("ArgumentError") { User.where(role: :owner).count }
  assert_equal 0, User.where(status: nil).where.not(status: nil).count
  assert_equal 3, User.where(status: [nil]).where(role: [:member, :bot, "administrator"]).count
  assert_equal ["bob", "cy"], User.where(role: User.where(role: [:administrator, :bot]).select(:role)).order(:id).pluck_str(:name)
end

test "update_all, create and the bulk writes take labels" do
  reset_enum_tables
  User.create(name: "ann")
  User.where(name: "ann").update_all(role: :bot)
  assert_equal "bot", User.find_by(name: "ann").role
  User.insert_all([{ name: "bob", role: :administrator }, { name: "cy", role: "member" }])
  assert_equal "administrator", User.find_by(name: "bob").role
  assert_equal "member", User.find_by(name: "cy").role
  Task.upsert({ id: 9, title: "t", state: :closed, kind: :feature }, conflict: [:id])
  task = Task.find(9)
  assert_equal "closed", task.state
  assert_equal "feature", task.kind
  assert_equal "f", stored_cell("SELECT kind AS v FROM tasks")
  assert_raises("ArgumentError") { User.where(name: "ann").update_all(role: :owner) }
  assert_raises("ArgumentError") { User.insert_all([{ name: "dee", role: :owner }]) }
  assert_raises("ArgumentError") { User.where.not(role: :owner).count }
  assert_equal 3, User.where.not(role: nil).count
end

test "as_json, attributes, pluck, pluck_str and count_by answer labels" do
  reset_enum_tables
  User.create(name: "ann", status: :done)
  User.create(name: "bob", role: :bot)
  User.create(name: "cy", role: :bot)
  user = User.find_by(name: "ann")
  assert_equal "member", user.attributes["role"]
  assert_equal({ "name" => "ann", "role" => "member", "status" => "done" }, user.as_json(except: [:id]))
  assert_equal [["ann", "member"], ["bob", "bot"], ["cy", "bot"]], User.order(:id).pluck(:name, :role)
  assert_equal ["done", "", ""], User.order(:id).pluck_str(:status)
  assert_equal [0, 2, 2], User.order(:id).pluck_int(:role)
  assert_equal({ "bot" => 2, "member" => 1 }, User.all.count_by(:role))
end

test "validate: keeps an unknown value and makes the record invalid" do
  reset_enum_tables
  task = Task.new(title: "t", state: "archived")
  assert_equal "archived", task.state
  refute task.open?
  refute task.closed?
  refute task.valid?
  assert_equal ["State is not included in the list"], task.errors.full_messages
  refute task.save
  task.state = :closed
  assert task.valid?
  assert task.save
  task.state = nil
  refute task.valid?
  task.state = :open
  task.kind = "nope"
  refute task.valid?
  assert_equal ["Kind is not included in the list"], task.errors.full_messages
  task.kind = nil
  assert task.valid?
end

test "a label called presence, whose scope takes the place of the relation's presence" do
  reset_enum_tables
  Task.create!(title: "here", state: :presence)
  Task.create!(title: "t")
  assert Task.find(1).presence?
  assert_equal ["here"], Task.presence.to_a.map { |task| task.title }
  assert_equal ["here"], Task.all.presence.map { |task| task.title }
  assert_equal ["t"], Task.not_presence.map { |task| task.title }
end

test "suffix:, scopes: false, prefix: and instance_methods: false shape the names" do
  reset_enum_tables
  task = Task.create(title: "t", priority: :high, kind: :bug)
  assert task.high_priority?
  refute task.low_priority?
  assert task.low_priority!
  assert_equal "low", Task.find(task.id).priority
  assert_equal 1, Task.as_bug.count
  assert_equal 0, Task.as_feature.count
  assert_equal 0, Task.not_as_bug.count
  assert_equal 1, Task.where(priority: :low).count
end

test "fixtures take a label or a stored value, and refuse anything else" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(ENUM_FIXTURE + "/app/models")
  rows = Cybertrain::Gen::FixtureScan.scan(ENUM_FIXTURE, Cybertrain::Schema.current, infos)
  assert_equal ["one", "ann", "bob"], rows.map { |r| r.row_label }
  assert_equal ["id", "title", "state", "kind", "priority"], rows[0].row_columns
  assert_equal "'closed'", rows[0].row_values[2]
  assert_equal "'b'", rows[0].row_values[3]
  assert_equal "1", rows[0].row_values[4]
  assert_equal ["'Ann'", "1", "2"], rows[1].row_values[1, 3]
  assert_equal "2", rows[2].row_values[2]
  root = Dir.mktmpdir("cybertrain-model-enum")
  Dir.mkdir(root + "/test")
  Dir.mkdir(root + "/test/fixtures")
  File.write(root + "/test/fixtures/users.yml", "cy:\n  name: Cy\n  role: owner\n")
  message = ""
  begin
    Cybertrain::Gen::FixtureScan.scan(root, Cybertrain::Schema.current, infos)
  rescue ArgumentError => e
    message = e.message
  end
  assert_equal "test/fixtures/users.yml:3: users.role takes one of the labels of enum :role (member, " \
               "administrator, bot) (got \"owner\")", message
end

test "the scan refuses what it cannot read, and the validation what clashes" do
  # The form before Rails 8.
  assert_equal "", enum_refusal("enum role: [:a], _prefix: true")
  assert_equal "app/models/user.rb:2: enum :role: unknown option scope: (enum takes prefix:, suffix:, scopes:, " \
               "instance_methods:, default: and validate:)", enum_refusal("enum :role, [:a], scope: false")
  assert_equal "app/models/user.rb:2: gen cannot read this declaration: what line 3 opens or closes has no " \
               "counterpart it finds", enum_refusal("enum :role, [:a,")
  assert_equal "app/models/user.rb:2: enum :role: default: :b is not one of its labels",
               enum_refusal("enum :role, [:a], default: :b")
  assert_equal "app/models/user.rb:2: enum :role: the values must be all Integers or all Strings",
               enum_refusal("enum :role, { a: 1, b: \"b\" }")
  assert_equal "app/models/user.rb:2: enum :nick names no column of users", enum_refusal("enum :nick, [:a]")
  assert_equal "app/models/user.rb:2: enum :name: integer values go in an integer column (name is string); for a " \
               "string column give each label its String: { draft: \"draft\" }", enum_refusal("enum :name, [:a]")
  assert_equal "app/models/user.rb:2: enum :role: String values go in a string or text column (role is integer)",
               enum_refusal("enum :role, { a: \"a\" }")
  assert_equal "app/models/user.rb:2: enum :role: the value 1 is given to two labels",
               enum_refusal("enum :role, { a: 1, b: 1 }")
  assert_equal "app/models/user.rb:2: enum :role would define status, which is a column, an association or a " \
               "scope; give the enum a prefix: or a suffix:, or rename the other", enum_refusal("enum :role, [:status]")
  assert_equal "app/models/user.rb:2: enum :role would define where, which is a method of Cybertrain::Relation; " \
               "give the enum a prefix: or a suffix:, or rename the other", enum_refusal("enum :role, [:where]")
  assert_equal "app/models/user.rb:2: enum :role would define sample, which is a method of Cybertrain::Relation; " \
               "give the enum a prefix: or a suffix:, or rename the other", enum_refusal("enum :role, [:sample]")
  # The record's member?, which is no scope.
  assert_equal "", enum_refusal("enum :role, [:member, :one, :presence]")
  assert_equal "app/models/user.rb:2: enum :role would define not_foo, which is another method this enum " \
               "defines (two labels make it); give the enum a prefix: or a suffix:, or rename the other",
               enum_refusal("enum :role, [:foo, :not_foo]")
  assert_equal "app/models/user.rb:2: enum :role: the label \"1st\" makes 1st?, which starts with a digit; give " \
               "the enum a prefix:", enum_refusal("enum :role, { \"1st\": 1 }")
  assert_equal "", enum_refusal("enum :role, { \"1st\": 1 }, prefix: true")
  assert_equal "app/models/user.rb:2: enum :role: the label \"a__enum_value\" makes a__enum_value, and a name " \
               "with __ is kept for the enum's own helpers (role__enum_value)", enum_refusal("enum :role, [:a__enum_value]")
  assert_equal "", enum_refusal("enum :role, [:where], scopes: false")
  assert_equal "", enum_refusal("enum :role, [:status], prefix: true")
end

test "the bulk writes of a model with an enum take only permitted parameters too" do
  sent = Cybertrain::Query.parse("row[title]=x&row[status]=active&rows[][title]=x&names[]=title")
  count = Task.count
  assert_raises("ForbiddenAttributesError") { Task.upsert(sent[:row], conflict: [:id]) }
  assert_raises("ForbiddenAttributesError") { Task.upsert(sent[:row]) }
  assert_raises("ForbiddenAttributesError") { Task.insert(sent[:row]) }
  assert_raises("ForbiddenAttributesError") { Task.insert!(sent[:row]) }
  assert_raises("ForbiddenAttributesError") { Task.where(id: 1).update_all(sent[:row]) }
  assert_equal 0, Task.where(state: sent[:row]).count + Task.where.not(state: sent[:row]).count
  assert_raises("ForbiddenAttributesError") { Task.insert_all([sent[:row]]) }
  assert_raises("ForbiddenAttributesError") { Task.insert_all(sent[:rows]) }
  assert_raises("ForbiddenAttributesError") { Task.insert_all(sent[:row]) }
  assert_raises("ArgumentError") { Task.insert_all(sent[:names]) }
  assert_equal count, Task.count
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_enum fixture models (Task, User), which other tests define differently (D143)
