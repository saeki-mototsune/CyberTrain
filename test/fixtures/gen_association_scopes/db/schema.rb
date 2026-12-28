# The fixture of the scopes of associations, and of the associations that go
# through others: what test/association_scopes.rb and
# test/association_throughs.rb ask is asked of ActiveRecord too.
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
end
