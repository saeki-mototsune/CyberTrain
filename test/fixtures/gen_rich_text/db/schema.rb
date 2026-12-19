# The fixture of has_rich_text (docs/design.md D168): Rails' Action Text
# table, as `cybertrain generate action_text` creates it, and essays
# with a body.
Cybertrain::Schema.define(version: "20261219150000") do |s|
  s.create_table "action_text_rich_texts" do |t|
    t.string "name", null: false
    t.text "body"
    t.references :record, null: false, polymorphic: true, index: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end
  s.create_table "essays" do |t|
    t.string "title", null: false
  end
end
