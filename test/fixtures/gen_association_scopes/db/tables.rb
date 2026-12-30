# The tables of ../db/schema.rb, which a test can define without loading that
# file: a bundle loads the files of all its tests first, and Schema.current is
# the schema that was defined last.
module AssociationScopesTables
  def self.define
    Cybertrain::Schema.define(version: "20261229000000") do |s|
      s.create_table "users" do |t|
        t.string "name", null: false
        t.boolean "active", null: false, default: "1"
      end
      s.create_table "posts" do |t|
        t.string "title", null: false
        t.integer "user_id"
        t.integer "least", null: false, default: "0"
        t.integer "comments_count", null: false, default: "0"
      end
      s.create_table "comments" do |t|
        t.integer "post_id"
        t.integer "user_id"
        t.string "body", null: false, default: "''"
        t.integer "stars", null: false, default: "0"
        t.integer "status", null: false, default: "0"
      end
      s.create_table "tags" do |t|
        t.string "name", null: false
        t.boolean "hidden", null: false, default: "0"
      end
      s.create_table "taggings" do |t|
        t.integer "post_id"
        t.integer "tag_id"
        t.boolean "active", null: false, default: "1"
        t.integer "place", null: false, default: "0"
      end
      s.create_table "follows" do |t|
        t.integer "follower_id", null: false
        t.integer "followed_id", null: false
      end
      s.create_table "reviews" do |t|
        t.integer "user_id"
        t.integer "post_id"
        t.string "body", null: false, default: "''"
      end
      s.create_table "likes" do |t|
        t.integer "user_id"
        t.string "likeable_type"
        t.integer "likeable_id"
      end
    end
  end
end
