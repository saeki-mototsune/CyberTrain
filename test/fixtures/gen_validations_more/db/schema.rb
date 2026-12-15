# The fixture of the validation rules of docs/design.md D145 (absence,
# confirmation, acceptance, comparison, contexts, strict): one table whose
# columns the rules compare (dates, datetimes, numbers, Strings) and a
# boolean an acceptance rule reads; the confirmations and terms_of_service
# are no columns, so gen writes their attr_accessor.
Cybertrain::Schema.define(version: "20261215130000") do |s|
  s.create_table "signups" do |t|
    t.string "email"
    t.string "code"
    t.string "nickname"
    t.string "spam_trap"
    t.boolean "newsletter"
    t.date "starts_on"
    t.date "ends_on"
    t.datetime "opens_at"
    t.datetime "closes_at"
    t.integer "seats"
    t.float "price"
  end
end
