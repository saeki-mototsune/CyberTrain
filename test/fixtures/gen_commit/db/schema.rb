# The transaction callback fixture's schema (docs/design.md D139): commit
# messages declare after_commit / after_rollback, commit notes declare
# none. The names stay clear of other tests' fixtures (script/test-bundle).
Cybertrain::Schema.define(version: "20261215130000") do |s|
  s.create_table "commit_messages" do |t|
    t.string "body", null: false
    t.datetime "created_at"
    t.datetime "updated_at"
  end
  s.create_table "commit_notes" do |t|
    t.string "body", null: false
  end
end
