Cybertrain::Schema.define(version: "20270102000000") do |s|
  s.create_table "accounts", id: :uuid do |t|
    t.string "name", null: false
    t.integer "posts_count", null: false, default: "0"
    t.string "password_digest"
    t.datetime "created_at", null: false
  end

  s.create_table "posts", id: :uuid do |t|
    t.uuid "account_id", null: false
    t.string "title", null: false
    t.datetime "updated_at"
  end

  s.create_table "comments" do |t|
    t.uuid "post_id", null: false
    t.string "body", null: false
  end

  s.create_table "tags", id: :uuid do |t|
    t.string "name", null: false
    t.integer "taggings_count", null: false, default: "0"
  end

  s.create_table "taggings" do |t|
    t.uuid "post_id", null: false
    t.uuid "tag_id", null: false
  end

  s.create_table "labels", id: :uuid do |t|
    t.string "name", null: false
  end

  s.create_table "labels_posts", id: false do |t|
    t.uuid "label_id", null: false
    t.uuid "post_id", null: false
  end

  s.create_table "reactions", id: :uuid do |t|
    t.string "record_type"
    t.uuid "record_id"
    t.string "emoji", null: false
  end

  s.create_table "countries", primary_key: "code", id: :string, limit: 2 do |t|
    t.string "name", null: false
  end

  s.create_table "cities" do |t|
    t.string "country_code"
    t.string "name", null: false
  end

  s.create_table "members", primary_key: "member_id" do |t|
    t.string "name", null: false
  end

  s.create_table "badges" do |t|
    t.integer "member_id", null: false
    t.string "name", null: false
  end

  s.create_table "stories" do |t|
    t.string "title", null: false
  end

  s.create_table "story_texts" do |t|
    t.text "body", null: false
  end

  s.create_table "settings", id: false do |t|
    t.string "key", null: false
    t.string "value"
  end

  s.add_foreign_key "posts", "accounts"
  s.add_foreign_key "comments", "posts"
  s.add_foreign_key "badges", "members", primary_key: "member_id"
end
