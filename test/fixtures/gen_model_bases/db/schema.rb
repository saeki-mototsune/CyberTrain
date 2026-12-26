Cybertrain::Schema.define do |s|
  s.create_table "mb_cards" do |t|
    t.string "title", null: false, default: "''"
    t.string "note"
    t.string "type"
  end

  s.create_table "mb_badges" do |t|
    t.string "title", null: false, default: "''"
    t.string "note"
  end

  s.create_table "mb_labels" do |t|
    t.string "title", null: false, default: "''"
    t.string "note"
    t.string "tag"
    t.string "key"
  end

  s.create_table "mb_plains" do |t|
    t.string "title", null: false, default: "''"
    t.json "settings"
    t.string "key"
  end

  s.create_table "mb_alones" do |t|
    t.string "note"
    t.string "title", null: false, default: "''"
  end
end
