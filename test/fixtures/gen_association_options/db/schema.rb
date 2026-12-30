# The fixture of the associations' options: inverse_of:, dependent:,
# default:, primary_key: and foreign_type:. Its keys have no foreign key
# constraint, so that a dependent: alone decides what a destroy leaves.
Cybertrain::Schema.define(version: "20261228100000") do |s|
  s.create_table "users" do |t|
    t.string "name"
  end
  s.create_table "profiles" do |t|
    t.integer "user_id"
    t.string "bio"
  end
  s.create_table "posts" do |t|
    t.string "title"
    t.integer "user_id"
    t.integer "creator_id"
    t.integer "editor_id"
  end
  s.create_table "comments" do |t|
    t.integer "post_id", null: false
    t.string "body"
  end
  # A polymorphic pair under names of its own.
  s.create_table "notes" do |t|
    t.string "about_kind"
    t.integer "about_key"
    t.string "text"
  end
  s.create_table "badges" do |t|
    t.string "owner_type"
    t.integer "owner_id"
    t.string "name"
  end
  # Pages reach their site by its domain, invoices their account by number.
  s.create_table "sites" do |t|
    t.string "domain"
  end
  s.create_table "pages" do |t|
    t.string "domain"
    t.integer "user_id"
    t.string "path"
  end
  s.create_table "visits" do |t|
    t.integer "page_id"
    t.string "agent"
  end
  s.create_table "accounts" do |t|
    t.integer "number"
  end
  s.create_table "invoices" do |t|
    t.integer "account_number"
    t.string "label"
  end
  s.create_table "tokens" do |t|
    t.string "text"
  end
  s.create_table "locks" do |t|
    t.integer "token_id"
    t.integer "spare_id"
  end
end
