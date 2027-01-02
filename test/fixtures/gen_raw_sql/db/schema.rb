Cybertrain::Schema.define(version: "20270103000000") do |s|
  s.create_table "writers" do |t|
    t.string "name", null: false
    t.integer "books_count", null: false, default: "0"
  end

  # Its default_scope has a condition and an order.
  s.create_table "books" do |t|
    t.integer "writer_id", null: false
    t.string "title", null: false
    t.integer "score", null: false, default: "0"
    t.boolean "hidden", null: false, default: "0"
    t.date "printed_on"
    t.string "state", null: false, default: "'draft'"
  end

  s.create_table "reviews" do |t|
    t.integer "book_id", null: false
    t.string "body", null: false
    t.integer "stars"
  end

  s.create_table "remarks" do |t|
    t.string "about_type"
    t.integer "about_id"
    t.string "body", null: false
  end

  s.create_table "shelves" do |t|
    t.string "name", null: false
  end

  s.create_table "placings" do |t|
    t.integer "shelf_id", null: false
    t.integer "book_id", null: false
  end

  # A single table inheritance with one.
  s.create_table "papers" do |t|
    t.string "type"
    t.string "name", null: false
    t.boolean "gone", null: false, default: "0"
  end

  s.add_foreign_key "books", "writers"
  s.add_foreign_key "reviews", "books"
  s.add_foreign_key "placings", "shelves"
  s.add_foreign_key "placings", "books"
end
