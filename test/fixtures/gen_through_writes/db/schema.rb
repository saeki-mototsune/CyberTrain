# The fixture of writing associations (docs/design.md D152): a post's
# tags through taggings (written by tag_ids= and <<), its comments (a
# NOT NULL key, dependent: :destroy) and notes (a nullable key), and an
# author's profile read by a has_one :through.
Cybertrain::Schema.define(version: "20261215170000") do |s|
  s.create_table "authors" do |t|
    t.string "name"
  end
  s.create_table "profiles" do |t|
    t.references :author
    t.string "bio"
  end
  s.create_table "posts" do |t|
    t.references :author, null: true
    t.string "title"
  end
  s.create_table "tags" do |t|
    t.string "name"
  end
  s.create_table "taggings" do |t|
    t.references :post
    t.references :tag
  end
  s.create_table "comments" do |t|
    t.references :post
    t.string "body"
  end
  s.create_table "notes" do |t|
    t.integer "post_id"
    t.string "text"
  end
end
