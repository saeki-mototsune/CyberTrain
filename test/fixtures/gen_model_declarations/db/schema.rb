Cybertrain::Schema.define do |s|
  s.create_table "md_authors" do |t|
    t.string "name", null: false, default: "''"
    t.integer "md_posts_count", null: false, default: "0"
  end

  s.create_table "md_posts" do |t|
    t.string "title", null: false, default: "''"
    t.string "slug"
    t.string "note"
    t.integer "status", null: false, default: "0"
    t.integer "views", null: false, default: "0"
    t.json "settings"
    t.references :md_author, null: true, foreign_key: true
  end

  s.create_table "md_entries" do |t|
    t.string "title", null: false, default: "''"
    t.string "slug"
    t.string "note"
    t.integer "views", null: false, default: "0"
  end

  s.create_table "md_remarks" do |t|
    t.string "text", null: false, default: "''"
    t.references :md_post, null: false, foreign_key: true
  end
end
