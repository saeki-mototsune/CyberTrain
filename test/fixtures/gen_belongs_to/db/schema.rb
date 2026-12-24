# The fixture of a belongs_to's writer (docs/design.md D230): a comment's
# article (a NOT NULL key, counted), its author (class_name: and
# foreign_key:), its parent (another comment) and its sponsor (a key in a
# string column), and a note, whose app/models file writes article= itself
# and whose owner, in a string column too, is required.
# articles.author is a string column on purpose: one name, a column's
# attr_writer on one model and an association's writer on another.
Cybertrain::Schema.define(version: "20261223120000") do |s|
  s.create_table "users" do |t|
    t.string "name"
  end
  s.create_table "articles" do |t|
    t.string "title"
    t.string "author"
    t.integer "comments_count", null: false, default: "0"
  end
  s.create_table "comments" do |t|
    t.references :article
    t.integer "writer_id"
    t.integer "parent_id"
    t.string "sponsor_id"
    t.string "body"
  end
  s.create_table "notes" do |t|
    t.references :article
    t.string "owner_id"
    t.string "text"
  end
end
