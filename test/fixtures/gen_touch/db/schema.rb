# The fixture of touch, the counters and toggle! (docs/design.md D146): a
# comment touches its post (and the post's last_comment_at), the post
# touches its blog; tags have no updated_at.
Cybertrain::Schema.define(version: "20261215150000") do |s|
  s.create_table "blogs" do |t|
    t.string "name"
    t.datetime "created_at"
    t.datetime "updated_at"
  end
  s.create_table "posts" do |t|
    t.references :blog
    t.string "title"
    t.integer "views", null: false, default: "0"
    t.integer "likes"
    t.boolean "published", null: false, default: "0"
    t.datetime "last_comment_at"
    t.datetime "created_at"
    t.datetime "updated_at"
  end
  s.create_table "comments" do |t|
    t.references :post
    t.string "body"
    t.datetime "created_at"
    t.datetime "updated_at"
  end
  s.create_table "tags" do |t|
    t.string "name"
    t.integer "uses"
  end
end
