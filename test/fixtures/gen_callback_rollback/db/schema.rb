# What a rolled-back save leaves behind (docs/design.md D139, D151, D166):
# an album with callbacks, nested tracks and cover, genres and a sleeve
# image, a crate without callbacks, and an STI parent that leaves a callback
# method to its subclasses.
# Its name is for the test: a bundle loads other schemas beside this one.
CALLBACK_ROLLBACK_SCHEMA = Cybertrain::Schema.define(version: "20261226120000") do |s|
  s.create_table "active_storage_blobs" do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
  end
  s.create_table "active_storage_attachments" do |t|
    t.string "name", null: false
    t.references :record, null: false, polymorphic: true, index: false
    t.references :blob, null: false, foreign_key: false
    t.datetime "created_at", null: false
  end
  s.create_table "active_storage_variant_records" do |t|
    t.references :blob, null: false, index: false, foreign_key: false
    t.string "variation_digest", null: false
  end
  s.create_table "action_text_rich_texts" do |t|
    t.string "name", null: false
    t.text "body"
    t.references :record, null: false, polymorphic: true, index: false
    t.timestamps
  end
  s.create_table "rb_albums" do |t|
    t.string "title", null: false, default: "''"
    t.boolean "released", null: false, default: "0"
    t.integer "stock"
  end
  s.create_table "rb_tracks" do |t|
    t.references :rb_album, null: false
    t.string "name", null: false, default: "''"
  end
  s.create_table "rb_covers" do |t|
    t.references :rb_album, null: false
    t.string "name", null: false, default: "''"
  end
  s.create_table "rb_genres" do |t|
    t.string "name", null: false, default: "''"
  end
  s.create_table "rb_taggings" do |t|
    t.references :rb_album, null: false
    t.references :rb_genre, null: false
  end
  s.create_table "rb_crates" do |t|
    t.string "label", null: false, default: "''"
  end
  s.create_table "rb_discs" do |t|
    t.references :rb_crate, null: false
    t.string "name", null: false, default: "''"
  end
  s.create_table "rb_players" do |t|
    t.string "type"
    t.string "name", null: false, default: "''"
  end
end
