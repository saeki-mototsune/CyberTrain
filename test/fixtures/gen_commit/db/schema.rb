# The transaction callback fixture's schema (docs/design.md D139): messages
# declare after_commit / after_rollback, notes declare none.
Cybertrain::Schema.define(version: "20261215130000") do |s|
  s.create_table "messages" do |t|
    t.string "body", null: false
    t.datetime "created_at"
    t.datetime "updated_at"
  end
  s.create_table "notes" do |t|
    t.string "body", null: false
  end
end
