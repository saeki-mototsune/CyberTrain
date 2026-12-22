# The fixture of exact_decimal columns (docs/design.md D187): amounts at the
# 18-digit limit, a nullable one, one without places, a t.decimal beside them.
Cybertrain::Schema.define(version: "20261222000000") do |s|
  s.create_table "ledger_entries" do |t|
    t.references "ledger_account", null: false
    t.string "memo", null: false, default: "''"
    t.exact_decimal "amount", precision: 18, scale: 8, null: false, default: "0"
    t.exact_decimal "fee", precision: 6, scale: 2
    t.exact_decimal "rate", precision: 4, scale: 0, default: "15"
    t.decimal "legacy", precision: 10, scale: 2
  end

  s.create_table "ledger_accounts" do |t|
    t.string "name", null: false
    t.exact_decimal "balance", precision: 18, scale: 2, null: false, default: "19.90"
  end
end
