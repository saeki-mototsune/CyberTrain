# The fixture of optimistic and pessimistic locking (docs/design.md D147):
# wallets lock on lock_version, gadgets on the column their model names,
# crates on a lock_version that may be NULL, bins not at all.
Cybertrain::Schema.define(version: "20261215160000") do |s|
  s.create_table "wallets" do |t|
    t.string "owner"
    t.integer "balance", null: false, default: "0"
    t.integer "lock_version", null: false, default: "0"
    t.datetime "created_at"
    t.datetime "updated_at"
  end
  s.create_table "gadgets" do |t|
    t.string "name"
    t.integer "lock_gadget", default: "0"
    t.integer "uses", default: "0"
  end
  s.create_table "crates" do |t|
    t.string "label"
    t.integer "lock_version"
  end
  s.create_table "bins" do |t|
    t.string "label"
  end
end
