# The fixture of accepts_nested_attributes_for (docs/design.md D151): a
# post takes its comments (allow_destroy, reject_if: :all_blank) and its
# summary (a has_one whose key may be NULL); an author takes its bio
# (update_only, a key that may not be NULL).
Cybertrain::Schema.define(version: "20261215160000") do |s|
  s.create_table "posts" do |t|
    t.string "title"
  end
  s.create_table "comments" do |t|
    t.references :post
    t.string "body"
    t.date "written_on"
  end
  s.create_table "summaries" do |t|
    t.integer "post_id"
    t.string "text"
  end
  s.create_table "authors" do |t|
    t.string "name"
  end
  s.create_table "bios" do |t|
    t.references :author
    t.string "text"
  end
end
