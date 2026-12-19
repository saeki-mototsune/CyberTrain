# The fixture of Action Mailbox (docs/design.md D170): Rails' Active
# Storage tables (the raw messages are blobs) and Action Mailbox's.
Cybertrain::Schema.define(version: "20261219160000") do |s|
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
  s.create_table "action_mailbox_inbound_emails" do |t|
    t.integer "status", null: false, default: "0"
    t.string "message_id", null: false
    t.string "message_checksum", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end
end
