Cybertrain::Schema.define(version: "20261219090000") do |s|
  s.create_table "boosts" do |t|
    t.integer "message_id", null: false
    t.integer "user_id", null: false
    t.string "content", null: false, limit: 16
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "memberships" do |t|
    t.integer "room_id", null: false
    t.integer "user_id", null: false
    t.string "involvement", null: false, default: "'everything'"
    t.datetime "unread_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "messages" do |t|
    t.integer "room_id", null: false
    t.integer "user_id", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "rooms" do |t|
    t.string "name", null: false, default: "''"
    t.string "kind", null: false, default: "'open'"
    t.integer "messages_count", null: false, default: "0"
    t.datetime "last_message_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "sessions" do |t|
    t.integer "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.boolean "remember", null: false, default: "false"
    t.datetime "last_active_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "users" do |t|
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.integer "failed_attempts", null: false, default: "0"
    t.datetime "locked_until"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name", null: false, default: "''"
    t.string "bot_token"
    t.integer "role", null: false, default: "0"
  end

  s.create_table "webhooks" do |t|
    t.integer "user_id", null: false
    t.string "url", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.add_index "boosts", ["message_id"], name: "index_boosts_on_message_id"
  s.add_index "boosts", ["user_id"], name: "index_boosts_on_user_id"
  s.add_index "memberships", ["room_id"], name: "index_memberships_on_room_id"
  s.add_index "memberships", ["room_id", "user_id"], unique: true, name: "index_memberships_on_room_id_and_user_id"
  s.add_index "memberships", ["user_id"], name: "index_memberships_on_user_id"
  s.add_index "messages", ["room_id"], name: "index_messages_on_room_id"
  s.add_index "messages", ["room_id", "id"], name: "index_messages_on_room_id_and_id"
  s.add_index "messages", ["user_id"], name: "index_messages_on_user_id"
  s.add_index "sessions", ["user_id"], name: "index_sessions_on_user_id"
  s.add_index "users", ["bot_token"], unique: true, name: "index_users_on_bot_token"
  s.add_index "users", ["email_address"], unique: true, name: "index_users_on_email_address"
  s.add_index "webhooks", ["user_id"], name: "index_webhooks_on_user_id"

  s.add_foreign_key "boosts", "messages", column: "message_id", on_delete: :cascade
  s.add_foreign_key "boosts", "users", column: "user_id", on_delete: :cascade
  s.add_foreign_key "memberships", "rooms", column: "room_id", on_delete: :cascade
  s.add_foreign_key "memberships", "users", column: "user_id", on_delete: :cascade
  s.add_foreign_key "messages", "rooms", column: "room_id", on_delete: :cascade
  s.add_foreign_key "messages", "users", column: "user_id"
  s.add_foreign_key "sessions", "users", column: "user_id"
  s.add_foreign_key "webhooks", "users", column: "user_id", on_delete: :cascade
end
