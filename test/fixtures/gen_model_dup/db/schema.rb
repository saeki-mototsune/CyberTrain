# The fixture of `dup` (docs/design.md D138): dp_notes has a column of each
# kind that a copy treats apart, dp_owners and dp_lines are what it is
# associated with.
Cybertrain::Schema.define(version: "20261227000000") do |s|
  s.create_table "dp_owners" do |t|
    t.string "name"
  end

  s.create_table "dp_notes" do |t|
    t.string "type"
    t.string "title", null: false, default: "'untitled'"
    t.integer "status", null: false, default: "0"
    t.json "meta"
    t.text "secret"
    t.string "token"
    t.string "serial"
    t.integer "score"
    t.date "held_on"
    t.integer "lock_version", null: false, default: "0"
    t.references :dp_owner, null: true
    t.datetime "created_at"
    t.datetime "updated_at"
  end

  s.create_table "dp_lines" do |t|
    t.references :dp_note, null: false
    t.string "text"
  end
end
