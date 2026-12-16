# The fixture of the custom validators of docs/design.md D145
# (validates_with, a validates key naming an EachValidator, validates_each,
# validates_associated): a person with notes (has_many) and a mentor
# (belongs_to another person).
Cybertrain::Schema.define(version: "20261215140000") do |s|
  s.create_table "people" do |t|
    t.string "first_name"
    t.string "last_name"
    t.string "email"
    t.string "nickname"
    t.integer "mentor_id"
  end
  s.create_table "notes" do |t|
    t.references :person
    t.string "body"
  end
end
