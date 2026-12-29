# The fixture of pluck, sum, group and the like (test/relation_calculations.rb):
# books have a column of every type, belong to an author and have reviews,
# whose title and fine a book has or has not. A mark's count_all has the name
# that group's count gives its value.
Cybertrain::Schema.define(version: "20261228090000") do |s|
  s.create_table "authors" do |t|
    t.string "name", null: false
  end
  s.create_table "books" do |t|
    t.references :author, null: true
    t.string "title", null: false
    t.integer "kind"
    t.integer "pages"
    t.boolean "sold"
    t.float "weight"
    t.decimal "price", precision: 8, scale: 2
    t.date "out_on"
    t.datetime "seen_at"
    t.json "meta"
    t.text "secret"
  end
  s.create_table "reviews" do |t|
    t.references :book
    t.integer "stars"
    t.boolean "fine"
    t.string "title"
  end
  s.create_table "marks" do |t|
    t.references :markable, polymorphic: true
    t.integer "count_all"
  end
end
