Cybertrain::Schema.define(version: "20260102000000") do |s|
  s.create_table "ra_notes" do |t|
    t.string "title", null: false
    t.boolean "kept", null: false, default: "false"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  s.add_index "ra_notes", ["title"], unique: true, name: "index_ra_notes_on_title"

end
