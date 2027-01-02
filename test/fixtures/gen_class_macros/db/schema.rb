# The fixture of Active Support's class macros (docs/design.md D284).
Cybertrain::Schema.define do |s|
  s.create_table "cm_boards" do |t|
    t.string "name", null: false, default: "''"
    t.string "owner_name"
  end
  s.create_table "cm_cards" do |t|
    t.string "title", null: false, default: "''"
    t.integer "cm_board_id"
  end
end
