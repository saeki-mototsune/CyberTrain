Cybertrain::Schema.define(version: "20260301090200") do |s|
  s.create_table "comments" do |t|
    t.text "body", null: false
    t.string "commentable_type", null: false
    t.integer "commentable_id", null: false
    t.string "subject_type"
    t.integer "subject_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "photos" do |t|
    t.string "url", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "posts" do |t|
    t.integer "shop_id", null: false
    t.string "title", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "posts_tags", id: false do |t|
    t.integer "post_id", null: false
    t.integer "tag_id", null: false
  end

  s.create_table "shops" do |t|
    t.string "name", null: false, limit: 80
    t.string "code"
    t.string "nickname", null: false, default: "''"
    t.text "notes"
    t.decimal "balance", precision: 18, scale: 8
    t.decimal "fee", precision: 10, scale: 2, null: false, default: "0.0"
    t.decimal "reserve", precision: 30, scale: 10
    t.decimal "ratio"
    t.float "rating"
    t.bigint "visits", null: false, default: "0"
    t.json "settings", null: false, default: "'{}'"
    t.json "extra"
    t.boolean "active", null: false, default: "TRUE"
    t.boolean "verified"
    t.date "opened_on"
    t.text "opens_at"
    t.datetime "last_sale_at"
    t.datetime "archived_at"
    t.binary "badge"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.create_table "tags" do |t|
    t.string "name", null: false
  end

  s.add_index "comments", ["commentable_type", "commentable_id"], name: "index_comments_on_commentable"
  s.add_index "comments", ["subject_type", "subject_id"], name: "index_comments_on_subject"
  s.add_index "posts", ["shop_id"], name: "index_posts_on_shop_id"
  s.add_index "posts_tags", ["post_id", "tag_id"], unique: true, name: "index_posts_tags_on_post_id_and_tag_id"
  s.add_index "shops", "\"active\", \"last_sale_at\" DESC", name: "index_shops_on_active_and_last_sale_at"
  s.add_index "shops", ["code"], unique: true, name: "index_shops_on_code", where: "archived_at IS NULL"
  s.add_index "shops", "lower(name)", name: "index_shops_on_lower_name"

  s.add_foreign_key "posts", "shops", column: "shop_id", on_delete: :cascade
end
