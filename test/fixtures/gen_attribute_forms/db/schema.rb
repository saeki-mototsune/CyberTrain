Cybertrain::Schema.define do |s|
  s.create_table "af_items" do |t|
    t.string "type"
    t.string "title"
    t.string "slug"
    t.string "owner"
    t.string "code"
    t.text "note"
    t.string "status"
    t.integer "quantity", null: false, default: "1"
    t.integer "lock_version", null: false, default: "0"
    t.json "settings"
    t.date "held_on"
    t.datetime "seen_at"
  end
end
