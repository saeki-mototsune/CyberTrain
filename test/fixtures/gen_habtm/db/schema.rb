# The fixture of has_and_belongs_to_many: what test/habtm.rb asks is asked
# of ActiveRecord too. Its join tables have no id and no model.
Cybertrain::Schema.define(version: "20261230000000") do |s|
  s.create_table "users" do |t|
    t.string "name", null: false
  end
  s.create_table "posts" do |t|
    t.string "title", null: false
    t.integer "user_id"
  end
  s.create_table "tags" do |t|
    t.string "name", null: false
    t.boolean "hidden", null: false, default: "0"
  end
  s.create_table "groups" do |t|
    t.string "name", null: false
  end
  s.create_table "posts_tags", id: false do |t|
    t.integer "post_id", null: false
    t.integer "tag_id", null: false
  end
  s.create_table "friendships", id: false do |t|
    t.integer "user_id", null: false
    t.integer "friend_id", null: false
  end
  s.create_table "members", id: false do |t|
    t.integer "user_id", null: false
    t.integer "group_id", null: false
    t.integer "level", null: false, default: "1"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end
end
