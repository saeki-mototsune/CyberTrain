Cybertrain::Schema.define do |s|
  s.create_table "cb_posts" do |t|
    t.string "title", null: false, default: "''"
    t.string "body", null: false, default: "''"
    t.string "type"
    t.integer "saves", null: false, default: "0"
    t.datetime "updated_at"
  end

  s.create_table "cb_notes" do |t|
    t.string "text", null: false, default: "''"
    t.references :cb_post, null: true, foreign_key: true
  end

  s.create_table "cb_plains" do |t|
    t.string "title", null: false, default: "''"
    t.string "token"
  end

  s.create_table "cb_orders" do |t|
    t.string "title", null: false, default: "''"
  end
end
