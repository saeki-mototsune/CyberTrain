# The fixture of single table inheritance (docs/design.md D164): users
# hold every kind of user, told apart by `type` (Admin, SuperAdmin below
# Admin, Guest); notes belong to a user.
Cybertrain::Schema.define(version: "20261219120000") do |s|
  s.create_table "users" do |t|
    t.string "type"
    t.string "name", null: false
    t.integer "level", null: false, default: "0"
    t.timestamps
  end
  s.create_table "notes" do |t|
    t.references :user
    t.string "body", null: false
  end
end
