# The fixture of the models in modules and with a table of another name
# (docs/design.md D276).
Cybertrain::Schema.define(version: "20270101120000") do |s|
  s.create_table "accounts" do |t|
    t.string "name", null: false
    t.integer "imports_count", null: false, default: "0"
  end
  s.create_table "account_imports" do |t|
    t.references :account, null: false
    t.string "status", null: false, default: "'pending'"
    t.string "label"
  end
  s.create_table "account_exports" do |t|
    t.references :account, null: false
    t.string "label", null: false
  end
  s.create_table "exports" do |t|
    t.references :account
    t.string "label", null: false
  end
  s.create_table "feed_sources" do |t|
    t.references :account, null: false
    t.string "url", null: false
  end
  s.create_table "push_subscriptions" do |t|
    t.references :account, null: false
    t.string "endpoint", null: false
  end
  s.create_table "display_ads" do |t|
    t.string "name", null: false
  end
  s.create_table "nm_notes" do |t|
    t.references :subject, polymorphic: true, null: false
    t.string "body", null: false
  end
  s.create_table "rooms" do |t|
    t.string "type"
    t.string "name", null: false
  end
  s.create_table "site_configs" do |t|
    t.string "name", null: false
  end
  s.create_table "audit_lines" do |t|
    t.string "text", null: false
  end
end
