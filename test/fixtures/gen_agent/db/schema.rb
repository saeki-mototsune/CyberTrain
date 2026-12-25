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
  s.create_table "tickets" do |t|
    t.string "status", null: false
    t.string "code"
    t.string "note", null: false
    t.string "stage"
    t.string "mood"
    t.integer "channel", null: false, default: "1"
    t.integer "level", null: false
    t.integer "priority", null: false
    t.integer "seat"
    t.integer "rank"
    t.decimal "amount", null: false
    t.boolean "urgent", null: false
    t.json "payload", null: false
    t.json "extras"
    t.date "due_on", null: false
    t.date "opened_on"
    t.date "closed_on"
    t.integer "account"
    t.datetime "starts_at", null: false
    t.datetime "ends_at", null: false, default: "CURRENT_TIMESTAMP"
    t.string "source", null: false
  end
  s.create_table "receipts" do |t|
    t.references :ticket
    t.string "number", null: false
  end
  s.create_table "tags" do |t|
    t.string "name", null: false
  end
  s.create_table "taggings" do |t|
    t.references :ticket
    t.references :tag
  end
  s.create_table "memos" do |t|
    t.string "title", null: false
    t.integer "size"
    t.datetime "written_at", null: false
  end
  s.create_table "visits" do |t|
    t.datetime "came_at", null: false
    t.timestamps
  end
  s.create_table "parcels" do |t|
    t.references :ticket
    t.string "label", null: false
  end
end
