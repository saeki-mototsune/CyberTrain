# The fixture of has_secure_password and generates_token_for (docs/design.md
# D256).
Cybertrain::Schema.define(version: "20261225000000") do |s|
  s.create_table "accounts" do |t|
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.string "pin_digest"
    t.datetime "created_at"
    t.datetime "updated_at"
  end

  s.create_table "notes" do |t|
    t.integer "account_id", null: false
    t.string "body"
  end
end
