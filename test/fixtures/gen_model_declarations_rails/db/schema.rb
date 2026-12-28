Cybertrain::Schema.define do |s|
  s.create_table "mr_posts" do |t|
    t.string "title", null: false, default: "''"
    t.string "slug"
    t.string "type"
    t.integer "views", null: false, default: "0"
    t.datetime "published_at"
  end

  s.create_table "mr_tasks" do |t|
    t.string "state"
    t.string "level"
    t.string "device"
    t.integer "size"
    t.integer "kind"
    t.integer "rank"
    t.integer "mood"
  end

  s.create_table "mr_events" do |t|
    t.string "title"
    t.string "code"
    t.string "kind"
    t.string "state"
    t.string "type"
    t.integer "seats"
    t.integer "floor"
    t.float "price"
    t.boolean "open"
    t.date "starts_on"
    t.date "ends_on"
  end

  s.create_table "mr_counts" do |t|
    t.string "label"
    t.integer "size"
    t.float "ratio"
    t.decimal "amount", precision: 10, scale: 2
    t.boolean "done"
    t.json "extras"
  end
end
