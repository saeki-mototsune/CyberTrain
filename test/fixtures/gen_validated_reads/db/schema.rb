# The fixture of rules that validate what is no column (docs/design.md D48):
# groups and their members, and an item with a method, an accessor, a store's
# key, an attachment and a rich text to validate.
Cybertrain::Schema.define(version: "20261227120000") do |s|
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
  s.create_table "action_text_rich_texts" do |t|
    t.string "name", null: false
    t.text "body"
    t.references :record, null: false, polymorphic: true, index: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end
  s.create_table "vr_groups" do |t|
    t.string "name"
    t.integer "size"
    t.string "type"
  end
  s.create_table "vr_people" do |t|
    t.string "name"
  end
  s.create_table "vr_members" do |t|
    t.integer "vr_group_id"
    t.integer "vr_person_id"
    t.string "role"
  end
  s.create_table "vr_cards" do |t|
    t.integer "vr_group_id"
    t.string "code"
  end
  s.create_table "vr_items" do |t|
    t.string "title"
    t.integer "views"
    t.json "settings"
    t.string "about_type"
    t.integer "about_id"
  end
  s.create_table "vr_sheets" do |t|
    t.string "type"
    t.string "title"
    t.string "slug"
    t.integer "views"
    t.date "on_day"
    t.datetime "at"
    t.boolean "ok"
    t.integer "vr_person_id"
    t.integer "parent_id"
  end
end
