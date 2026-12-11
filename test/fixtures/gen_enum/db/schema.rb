# The enum fixture's schema (docs/design.md D136): users.role is an
# integer enum with a default, users.status a nullable one with Hash
# values; tasks.state a string enum, priority a nullable integer one,
# kind a nullable text one.
Cybertrain::Schema.define(version: "20261211120000") do |s|
  s.create_table "tasks" do |t|
    t.string "title", null: false
    t.string "state", null: false, default: "'open'"
    t.integer "priority"
    t.text "kind"
  end

  s.create_table "users" do |t|
    t.string "name", null: false
    t.integer "role", null: false, default: "0"
    t.integer "status"
  end
end
