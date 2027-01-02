# The fixture of files and rich text on a table with a UUID key
# (docs/design.md D277): Rails' tables with `type: :uuid` for the record,
# and a model with a numbered key beside it.
KEY_FILES_SCHEMA = Cybertrain::Schema.define(version: "20270101160000") do |s|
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
    t.references :record, null: false, polymorphic: true, index: false, type: :uuid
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
    t.references :record, null: false, polymorphic: true, index: false, type: :uuid
    t.timestamps
  end
  s.create_table "key_albums", id: :uuid do |t|
    t.string "title", null: false
  end
  s.create_table "key_notes" do |t|
    t.string "title", null: false
  end
end
