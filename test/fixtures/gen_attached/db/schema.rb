# The fixture of has_one_attached / has_many_attached (docs/design.md
# D166): Rails' Active Storage tables, as `cybertrain generate
# active_storage` creates them, and users with an avatar and photos.
# Its name is for the test: a bundle loads other schemas beside this one.
ATTACHED_SCHEMA = Cybertrain::Schema.define(version: "20261219140000") do |s|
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
  s.create_table "users" do |t|
    t.string "name", null: false
  end
  s.create_table "documents" do |t|
    t.string "title", null: false
  end
end
