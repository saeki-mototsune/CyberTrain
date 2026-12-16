# The fixture of the attributes API (docs/design.md D154): a user
# normalizes its email and phone, declares a boolean and an integer
# attribute that are no columns, and keeps a theme and a locale in its
# json settings column.
Cybertrain::Schema.define(version: "20261215170000") do |s|
  s.create_table "users" do |t|
    t.string "email"
    t.string "phone"
    t.string "name"
    t.json "settings"
  end
end
