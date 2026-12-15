# The dirty tracking fixture's schema (docs/design.md D138): one table with
# a column of each kind the snapshots treat apart -- a NOT NULL string, an
# integer with a default, a boolean, a nullable datetime, a json column,
# an integer enum, a decimal with a scale -- and a note the callbacks write.
Cybertrain::Schema.define(version: "20261215120000") do |s|
  s.create_table "posts" do |t|
    t.string "title", null: false
    t.integer "views", null: false, default: "0"
    t.boolean "published", null: false, default: "0"
    t.datetime "published_at"
    t.json "meta"
    t.integer "status", null: false, default: "0"
    t.decimal "price", precision: 8, scale: 2
    t.string "note"
    t.datetime "created_at"
    t.datetime "updated_at"
  end
end
