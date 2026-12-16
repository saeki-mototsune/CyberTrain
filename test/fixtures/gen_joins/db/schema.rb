# The fixture of joins, left_outer_joins and where.missing / associated
# (docs/design.md D148): films belong to a studio, have critiques (each by a
# critic), genres through castings and posters as showable.
Cybertrain::Schema.define(version: "20261215170000") do |s|
  s.create_table "studios" do |t|
    t.string "name", null: false
  end
  s.create_table "critics" do |t|
    t.string "name", null: false
  end
  s.create_table "films" do |t|
    t.references :studio, null: true
    t.string "title", null: false
    t.integer "year"
  end
  s.create_table "critiques" do |t|
    t.references :film
    t.references :critic
    t.integer "stars"
    t.boolean "approved", null: false, default: "0"
  end
  s.create_table "genres" do |t|
    t.string "name", null: false
  end
  s.create_table "castings" do |t|
    t.references :film
    t.references :genre
  end
  s.create_table "posters" do |t|
    t.string "url", null: false
    t.references :showable, polymorphic: true
  end
end
