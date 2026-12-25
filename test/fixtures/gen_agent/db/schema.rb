# The fixture of `agent:` routes: examples/blog's articles and comments, and
# events, with a column of every type a tool's argument can have.
Cybertrain::Schema.define(version: "20261225120000") do |s|
  s.create_table "articles" do |t|
    t.string "title", null: false
    t.text "body", null: false
    t.timestamps
  end
  s.create_table "comments" do |t|
    t.references :article
    t.string "commenter", null: false
    t.text "body", null: false
    t.timestamps
  end
  s.create_table "venues" do |t|
    t.string "name", null: false
  end
  s.create_table "events" do |t|
    t.references :venue
    t.string "name", null: false
    t.string "state", null: false, default: "'draft'"
    t.integer "seats", null: false, default: "10"
    t.integer "rows"
    t.float "score"
    t.decimal "price"
    t.boolean "open_to_all", null: false, default: "false"
    t.date "held_on"
    t.datetime "doors_at"
    t.json "extras", null: false
  end
  s.create_table "slots" do |t|
    t.references :event
    t.string "title"
    t.integer "minutes"
  end
  s.create_table "badges" do |t|
    t.references :event
    t.string "color"
  end
end
