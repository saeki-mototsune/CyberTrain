# The fixture of saving both sides of an association (docs/design.md D152):
# an author with a profile (nullable key), a card (NOT NULL key) and badges
# by a code; a post with comments, notes, items, tags (a through that
# counts), labels (a join table), and reviews and votes, which need an
# author too (a nullable key and a NOT NULL one); an album whose associations have
# autosave: and validate:; and a page whose readers and writers the model
# file overrides.
Cybertrain::Schema.define(version: "20261229090000") do |s|
  s.create_table "authors" do |t|
    t.string "name"
    t.string "code"
  end
  s.create_table "profiles" do |t|
    t.integer "author_id"
    t.string "bio"
  end
  s.create_table "cards" do |t|
    t.references :author
    t.string "num"
  end
  s.create_table "badges" do |t|
    t.string "author_code"
    t.string "text"
  end
  s.create_table "posts" do |t|
    t.integer "author_id"
    t.string "title"
  end
  s.create_table "comments" do |t|
    t.integer "post_id"
    t.string "body"
  end
  s.create_table "notes" do |t|
    t.references :post
    t.string "text"
  end
  s.create_table "items" do |t|
    t.integer "post_id"
    t.string "kind"
  end
  s.create_table "tags" do |t|
    t.string "name"
    t.integer "taggings_count", default: "0"
    t.integer "origin_id"
  end
  s.create_table "taggings" do |t|
    t.references :post
    t.references :tag
  end
  s.create_table "labels" do |t|
    t.string "name"
  end
  s.create_table "labels_posts", id: false do |t|
    t.references :label
    t.references :post
  end
  s.create_table "albums" do |t|
    t.integer "author_id"
    t.string "title"
  end
  s.create_table "tracks" do |t|
    t.integer "album_id"
    t.string "name"
  end
  s.create_table "covers" do |t|
    t.integer "album_id"
    t.string "art"
  end
  s.create_table "memos" do |t|
    t.integer "album_id"
    t.string "text"
  end
  s.create_table "extras" do |t|
    t.integer "album_id"
    t.string "text"
  end
  s.create_table "pages" do |t|
    t.integer "author_id"
    t.string "title"
    t.string "byline"
  end
  s.create_table "reviews" do |t|
    t.integer "post_id"
    t.integer "author_id"
    t.string "body"
  end
  s.create_table "votes" do |t|
    t.references :post
    t.references :author
  end
  s.create_table "sections" do |t|
    t.integer "page_id"
    t.string "body"
  end
end
