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
end
