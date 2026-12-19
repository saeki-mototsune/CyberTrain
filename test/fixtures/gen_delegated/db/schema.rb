# The fixture of delegated_type (docs/design.md D164): an entry is a
# message or a comment (entryable_type / entryable_id), Basecamp's
# example in the Rails guides.
Cybertrain::Schema.define(version: "20261219130000") do |s|
  s.create_table "entries" do |t|
    t.references :entryable, polymorphic: true
    t.string "title", null: false
  end
  s.create_table "messages" do |t|
    t.string "subject", null: false
  end
  s.create_table "comments" do |t|
    t.string "content", null: false
  end
end
