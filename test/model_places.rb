# cybertrain-test: standalone -- it loads the whole fixture application, whose Account and Export other fixtures name too
require "cybertrain"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/test/client"
require_relative "support/schema_tables"

# Models in modules and in other models, and models whose table has another
# name (docs/design.md D276), on the checked-in gen/ of
# test/fixtures/gen_namespaced_models, loaded as an application loads it. The
# answers are those of Rails 8.1 on the same app/ files.
require_relative "fixtures/gen_namespaced_models/db/schema"

NM_LOG = Array.new(0) { "" }
NM_ROOT = "test/fixtures/gen_namespaced_models"

require_relative "fixtures/gen_namespaced_models/gen/app"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

Cybertrain::Views.configure("#{NM_ROOT}/app/views", cache: false)
Cybertrain::Views.url_resolver = Gen::Routes.url_resolver

ACME = Account.create!(name: "Acme")
FIRST = ACME.imports.create!(label: "Monday")
LAST = Account::Import.create!(account: ACME, label: "Tuesday", status: "done")

def nm_client = Cybertrain::Test::Client.new(Gen::Routes.build(Cybertrain::Router.new))

test "a model in another one has its table, its name and its own rows" do
  assert_equal "account_imports", Account::Import.table_name
  assert_equal "Account::Import", FIRST.model_name
  assert_equal ["Monday", "Tuesday"], ACME.imports.order(:id).map { |import| import.label.to_s }
  assert_equal "Tuesday (done)", ACME.latest_import.summary if ACME.latest_import
  assert_equal ["Tuesday"], Account::Import.finished.map { |import| import.label.to_s }
  assert_equal 2, Account.find(ACME.id).imports_count
  assert_equal ["import pending", "import done"], NM_LOG.first(2)
  refute Account::Import.new(account: ACME, status: "odd").valid?
end

test "an association finds the class in its own model first, and `::` the one outside" do
  ACME.exports.create!(label: "inner")
  ACME.shared_exports.create!(label: "outer")
  assert_equal ["inner"], ACME.exports.map { |export| export.label }
  assert_equal ["outer"], ACME.shared_exports.map { |export| export.label }
  assert_equal 1, Account::Export.count
  assert_equal 1, Export.count
  loaded = Account.includes(:exports, :shared_exports, :imports).find(ACME.id)
  assert_equal 1, loaded.exports.to_a.size
  assert_equal 1, loaded.shared_exports.to_a.size
  assert_equal [ACME.id], Account.joins(:imports).where(imports: { status: "done" }).map { |account| account.id }
end

test "table_name, with a String, a Symbol and a module's prefix" do
  assert_equal "feed_sources", Feeds::Source.table_name
  assert_equal "push_subscriptions", Push::Subscription.table_name
  assert_equal "display_ads", Billboard.table_name
  ACME.sources.create!(url: "https://example.test/feed")
  ACME.sources.create!(url: "http://example.test/feed")
  assert_equal ["https://example.test/feed"], Feeds::Source.secure.map { |source| source.url }
  Push::Subscription.create!(account: ACME, endpoint: "e1")
  again = Push::Subscription.new(account: ACME, endpoint: "e1")
  refute again.valid?
  assert_equal ["Endpoint has already been taken"], again.errors.full_messages
  assert_equal "Big", Billboard.create!(name: "Big").reload.name
end

test "a table without a class keeps the name of the table" do
  assert_equal "audit_lines", AuditLine.table_name
end

test "a polymorphic type is the full name" do
  note = FIRST.notes.create!(body: "late")
  assert_equal "Account::Import", note.subject_type
  subject = NmNote.find(note.id).subject
  assert subject.is_a?(Account::Import)
  assert_equal ["late"], ACME.import_notes.map { |found| found.body }
  assert_equal [note.id], NmNote.where(subject: FIRST).map { |found| found.id }
end

test "single table inheritance in a module" do
  Room.create!(name: "hall")
  Rooms::Open.create!(name: "lobby")
  Rooms::Closed.create!(name: "vault")
  assert_equal ["room", "open", "closed"], Room.order(:id).map { |room| room.kind }
  assert_equal ["Rooms::Open"], Room.opens.map { |room| room.type.to_s }
  assert_equal ["vault"], Rooms::Closed.named("vault").map { |room| room.name }
  refute Rooms::Open.new(name: "much too long").valid?
end

test "an abstract class in a module gives its models what it declares" do
  Settings::General.create!(name: "title")
  assert_equal "site_configs", Settings::General.table_name
  assert_equal ["setting title"], Settings::General.called("title").map { |setting| setting.shown }
end

test "partials, DOM ids, links and forms take Rails' names" do
  body = nm_client.get("/accounts/#{ACME.id}").body
  assert_includes body, "<h1 id=\"account_1\">Acme</h1>"
  assert_includes body, "<p id=\"account_import_1\"><a href=\"/account_imports/1\">Monday</a>"
  assert_includes body, "<a href=\"/accounts/1/account_imports/1\">in its account</a>"
  form = nm_client.get("/account_imports/new").body
  assert_includes form, "action=\"/account_imports\""
  assert_includes form, "<label for=\"account_import_label\">Ticket</label>"
  assert_includes form, "name=\"account_import[label]\" id=\"account_import_label\""
  assert_includes form, "value=\"Create Delivery\""
  sent = nm_client.post("/account_imports", { "account_import[account_id]" => "1", "account_import[label]" => "Friday" })
  assert_equal "/account_imports/3", sent.header("location").to_s.sub(%r{\Ahttps?://[^/]+}, "")
  assert_equal "account/imports/1", FIRST.cache_key
end

Cybertrain::Test.run!
