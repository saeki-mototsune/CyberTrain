# The fixture of what association lines do around the callbacks of a model:
# the place of default: and dependent: among them, and the parent a record
# holds. No key has a foreign key constraint.
Cybertrain::Schema.define(version: "20261228110000") do |s|
  s.create_table "writers" do |t|
    t.string "name"
  end
  s.create_table "notes" do |t|
    t.string "title"
    t.integer "writer_id"
    t.integer "creator_id"
  end
  s.create_table "tags" do |t|
    t.integer "note_id"
  end
  s.create_table "marks" do |t|
    t.integer "note_id"
  end
  s.create_table "letters" do |t|
    t.string "body"
  end
  s.create_table "envelopes" do |t|
    t.string "content_type"
    t.integer "content_id"
  end
  s.create_table "shelves" do |t|
    t.string "name"
    t.integer "books_count"
    t.datetime "updated_at"
  end
  s.create_table "books" do |t|
    t.string "title"
    t.integer "shelf_id"
  end
  s.create_table "labels" do |t|
    t.string "text"
    t.integer "shelf_id"
  end
  s.create_table "crates" do |t|
    t.integer "lock_version", null: false, default: "0"
    t.datetime "updated_at"
  end
  s.create_table "bottles" do |t|
    t.integer "crate_id"
  end
  s.create_table "lids" do |t|
    t.integer "crate_id"
  end
  s.create_table "seals" do |t|
    t.integer "crate_id"
  end
end
