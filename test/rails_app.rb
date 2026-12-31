require "stringio"
require "cybertrain"
require "cybertrain/test"
require "cybertrain/test/client"

# An application written with Rails' names, whole (test/fixtures/rails_app):
# its migrations make the database, and requests reach its controllers, a form
# object and rescue_from through the gen/ that is checked in
# (test/cruby/rails_app.rb checks that gen writes it). SQLite is FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its application's Gen::Routes would stand beside that of the other tests' applications
require_relative "fixtures/rails_app/gen/migrations"
require_relative "fixtures/rails_app/gen/app"

RAILS_APP_LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(RAILS_APP_LOG)

config = Cybertrain::Config.new
# ErrorPages, which gives an exception its status, is for production.
config.env = "production"
config.database_path = ":memory:"
config.pool_size = 1
config.secret_key_base = "rails-app-secret"
config.log_level = :none
config.static_files = false
config.csrf = false
Cybertrain.config = config
RAILS_APP_VIEWS = {}
["layouts/application.html.erb", "ra_notes/show.html.erb"].each do |name|
  RAILS_APP_VIEWS[name] = File.read("test/fixtures/rails_app/app/views/#{name}")
end
RAILS_APP = Cybertrain::Application.new(router: Gen::Routes.build(Cybertrain::Router.new),
                                        url_resolver: Gen::Routes.url_resolver, views: RAILS_APP_VIEWS, config: config)
RAILS_APP.boot
Cybertrain::DB.with do |connection|
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  migrator.migrate(Cybertrain::Migration.all)
end

def rails_client = Cybertrain::Test::Client.new(RAILS_APP)

test "a migration whose Struct has a method change runs its own up, and one that names ActiveModel alone runs" do
  tables = Cybertrain::DB.with { |c| c.execute("SELECT name FROM sqlite_master WHERE name = 'ra_notes'", []) }
  assert_equal ["ra_notes"], tables.map { |row| row["name"].to_s }
  assert_equal [["first", true]], RaNote.all.to_a.map { |note| [note.title, note.kept] }
end

test "a record that is there, and one that is not" do
  found = rails_client.get("/ra_notes/1")
  assert_equal 200, found.status
  assert_includes found.body, "<p>first</p>"
  assert_equal 404, rails_client.get("/ra_notes/99").status
end

test "create! of a record that is not valid is a 422 that no rescue_from takes" do
  assert_equal 422, rails_client.post("/ra_notes", { "ra_note[title]" => "" }).status
  made = rails_client.post("/ra_notes", { "ra_note[title]" => "second" })
  assert_equal 302, made.status
  assert_equal "second", RaNote.find(2).title
end

test "rescue_from takes an exception by its class and by its name" do
  kept = rails_client.delete("/ra_notes/1")
  assert_equal [409, "kept: RaNote"], [kept.status, kept.body]
  taken = rails_client.post("/ra_notes", { "ra_note[title]" => "first" })
  assert_equal [409, "taken"], [taken.status, taken.body]
  assert_equal 204, rails_client.delete("/ra_notes/2").status
end

test "a form object validates, and what it saves answers for itself" do
  refused = rails_client.post("/ra_signups", { "ra_signup[email]" => "nobody", "ra_signup[title]" => "third" })
  assert_equal [422, "Email nobody is no address"], [refused.status, refused.body]
  assert_equal 422, rails_client.post("/ra_signups", { "ra_signup[email]" => "a@b", "ra_signup[title]" => "" }).status
  made = rails_client.post("/ra_signups", { "ra_signup[email]" => "a@b", "ra_signup[title]" => "third" })
  assert_equal [201, "signed up"], [made.status, made.body]
  assert_equal %w[first third], RaNote.all.to_a.map { |note| note.title }
end

Cybertrain::Test.run!
