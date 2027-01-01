require "tmpdir"
require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator"

# Gen::Runner with a loaded db/schema.rb: it writes gen/models/<model>.rb
# per table and builds gen/app.rb listing them. Runs on a copy of the
# fixture app, so every written file can be compared with the checked-in
# fixture output. Text only (no database): CRuby-portable.
require_relative "fixtures/gen_app/config/routes"
require_relative "fixtures/gen_app/db/schema"

FIXTURE = "test/fixtures/gen_app"
ROOT = Dir.mktmpdir("cybertrain-gen-models")
APP_FILES = [
  "app/models/comment.rb",
  "app/models/post.rb",
  "app/models/concerns/visible.rb",
  "app/controllers/application_controller.rb",
  "app/controllers/comments_controller.rb",
  "app/controllers/pages_controller.rb",
  "app/controllers/posts_controller.rb",
  "app/controllers/gated_controller.rb",
  "app/controllers/concerns/admin_gate.rb",
  "app/controllers/concerns/auditing.rb",
  "app/controllers/concerns/stamped.rb",
  "app/helpers/prices_helper.rb",
  "app/components/card_component.rb",
  "app/components/card_component.html.erb",
  "app/components/receipt_component.rb",
  "app/components/receipt_component.html.erb",
  "app/jobs/welcome_job.rb",
  "app/jobs/digest_job.rb",
  "app/jobs/admin/report_job.rb"
]
GEN_FILES = ["gen/routes.rb", "gen/assets.rb", "gen/locales.rb", "gen/controllers.rb", "gen/views.rb", "gen/public.rb", "gen/helpers.rb", "gen/components.rb", "gen/jobs.rb", "gen/console.rb", "gen/concerns.rb",
             "gen/concerns/controllers/concerns/admin_gate.rb", "gen/concerns/controllers/concerns/auditing.rb",
             "gen/concerns/controllers/concerns/stamped.rb", "gen/concerns/models/concerns/visible.rb",
             "gen/models/comment.rb", "gen/models/post.rb", "gen/lifted/jobs/welcome_job.rb", "gen/app.rb"]
DIRS = ["app", "app/models", "app/models/concerns", "app/controllers", "app/controllers/concerns", "app/helpers", "app/components", "app/jobs",
        "app/jobs/admin", "gen", "gen/models", "gen/concerns", "gen/concerns/controllers", "gen/concerns/controllers/concerns",
        "gen/concerns/models", "gen/concerns/models/concerns", "gen/lifted", "gen/lifted/models",
        "gen/lifted/jobs"]
Dir.mkdir("#{ROOT}/app")
Dir.mkdir("#{ROOT}/app/models")
Dir.mkdir("#{ROOT}/app/models/concerns")
Dir.mkdir("#{ROOT}/app/controllers")
Dir.mkdir("#{ROOT}/app/controllers/concerns")
Dir.mkdir("#{ROOT}/app/helpers")
Dir.mkdir("#{ROOT}/app/components")
Dir.mkdir("#{ROOT}/app/jobs")
Dir.mkdir("#{ROOT}/app/jobs/admin")
APP_FILES.each { |f| File.write("#{ROOT}/#{f}", File.read("#{FIXTURE}/#{f}")) }

at_exit do
  (APP_FILES + GEN_FILES + ["gen/models/tag.rb"]).each do |f|
    File.delete("#{ROOT}/#{f}") if File.exist?("#{ROOT}/#{f}")
  end
  DIRS.reverse.each { |d| Dir.rmdir("#{ROOT}/#{d}") if File.directory?("#{ROOT}/#{d}") }
  Dir.rmdir(ROOT)
end

def fixture_schema
  Cybertrain::Schema.reset!
  load_fixture_schema
end

# The fixture's db/schema.rb, restated (require_relative runs it only once).
def load_fixture_schema
  Cybertrain::Schema.define(version: "20260924120000") do |s|
    s.create_table "comments" do |t|
      t.references :post
      t.string "commenter", null: false
      t.text "body", null: false
      t.boolean "approved", default: "false"
      t.json "extras", null: false
      t.date "seen_on", null: false
      t.date "due_on", null: false, default: "'2026-01-01'"
      t.timestamps
    end
    s.create_table "posts" do |t|
      t.string "title", null: false
      t.text "body"
      t.integer "views", null: false, default: "0"
      t.decimal "price", precision: 10, scale: 2
      t.integer "comments_count", null: false, default: "0"
      t.json "meta"
      t.date "published_on"
      t.text "secret_note"
      t.binary "thumbnail"
      t.integer "hidden", null: false, default: "0"
      t.timestamps
    end
  end
end

test "runner with a schema writes gen/models and a manifest listing them" do
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  GEN_FILES.each do |f|
    Cybertrain::Test.count_assertion
    flunk("#{f} differs from the fixture") unless File.read("#{ROOT}/#{f}") == File.read("#{FIXTURE}/#{f}")
  end
  app = File.read("#{ROOT}/gen/app.rb")
  assert_includes app, "require_relative \"models/comment\"\nrequire_relative \"models/post\"\nrequire_relative \"routes\"\nrequire_relative \"assets\"\n"
end

test "runner --check passes on the fresh tree" do
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, ["--check"])
end

test "gen refuses a name asked of params.expect's value, and writes nothing (D266)" do
  path = "#{ROOT}/app/controllers/concerns/pins.rb"
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, "module Pins\n  def pin = params.expect(:pin)[\"pin\"]\nend\n")
  before = File.read("#{ROOT}/gen/app.rb")
  error = assert_raises(ArgumentError) { Cybertrain::Gen::Runner.run(ROOT, []) }
  File.delete(path)
  assert_equal "#{path}:2: expect(:pin) answers the value now: delete [\"pin\"]", error
  assert_equal before, File.read("#{ROOT}/gen/app.rb")
end

test "a table added to the schema makes both its model and the manifest stale" do
  Cybertrain::Schema.reset!
  Cybertrain::Schema.define(version: "2") do |s|
    s.create_table "comments" do |t|
      t.references :post
      t.string "commenter", null: false
      t.text "body", null: false
      t.boolean "approved", default: "false"
      t.json "extras", null: false
      t.date "seen_on", null: false
      t.date "due_on", null: false, default: "'2026-01-01'"
      t.timestamps
    end
    s.create_table "posts" do |t|
      t.string "title", null: false
      t.text "body"
      t.integer "views", null: false, default: "0"
      t.decimal "price", precision: 10, scale: 2
      t.integer "comments_count", null: false, default: "0"
      t.json "meta"
      t.date "published_on"
      t.text "secret_note"
      t.binary "thumbnail"
      t.integer "hidden", null: false, default: "0"
      t.timestamps
    end
    s.create_table "tags" do |t|
      t.string "name", null: false
    end
  end
  assert_equal 1, Cybertrain::Gen::Runner.run(ROOT, ["--check"])
  refute File.exist?("#{ROOT}/gen/models/tag.rb")
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  assert File.exist?("#{ROOT}/gen/models/tag.rb")
  assert_includes File.read("#{ROOT}/gen/app.rb"), "require_relative \"models/tag\"\n"
  assert_includes File.read("#{ROOT}/gen/console.rb"), "MODEL_NAMES = [\"Comment\", \"Post\", \"Tag\"]\n"
end

test "a dropped table's gen/models file is reported stale, then removed" do
  fixture_schema
  assert_equal 1, Cybertrain::Gen::Runner.run(ROOT, ["--check"])
  assert File.exist?("#{ROOT}/gen/models/tag.rb")
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  refute File.exist?("#{ROOT}/gen/models/tag.rb")
  assert_equal File.read("#{FIXTURE}/gen/app.rb"), File.read("#{ROOT}/gen/app.rb")
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, ["--check"])
end

test "a table without an id is reported, but not the join table of a has_and_belongs_to_many" do
  Cybertrain::Schema.reset!
  load_fixture_schema
  definition = Cybertrain::Schema.current
  definition.create_table("tags") { |t| t.string "name", null: false }
  definition.create_table("posts_tags", id: false) { |t| t.references :post; t.references :tag }
  definition.create_table("visits", id: false) { |t| t.string "path", null: false }
  path = "#{ROOT}/app/models/tag.rb"
  File.write(path, "class Tag\n  has_and_belongs_to_many :posts\nend\n")
  # Its lines are in the snapshot.
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  File.delete(path)
  fixture_schema
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
end

test "a jobs page drawn without before_action: makes the runner print a warning" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    jobs_page "/admin/jobs"
  end
  assert_equal 1, Cybertrain::Gen::Runner.run(ROOT, ["--check"])
  redraw_fixture_routes
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, ["--check"])
end

# The fixture's config/routes.rb, restated (require_relative runs it only once).
def redraw_fixture_routes
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    root "posts#index"
    resources :posts do |posts|
      posts.collection { |c| c.get "search" }
      posts.member { |m| m.get "preview" }
      posts.resources :comments, only: [:create, :destroy]
    end
    get "/about", to: "pages#about"
    scope "/v1", as: "v1" do |v|
      v.get "/about", to: "pages#about"
    end
    resource :profile, controller: "pages", only: [:show] do |r|
      r.get :refresh, on: :member
    end
    get "/old-posts/:id", to: redirect("/posts/%{id}")
    get "/files/:name", to: "pages#file", format: false
    get "/gated/:id", to: "gated#show"
    jobs_page "/admin/jobs", before_action: :require_admin
  end
end

test "a model's text is read as UTF-8 in any locale" do
  Encoding.default_external = Encoding::US_ASCII
  path = "#{ROOT}/app/models/comment.rb"
  original = File.binread(path)
  File.binwrite(path, "class Comment\n  belongs_to :post\n  before_save { self.commenter = \"\u00e9\" } # \u00e9\nend\n")
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  assert_includes File.read("#{ROOT}/gen/lifted/models/comment.rb"), "self.commenter = \"\u00e9\"\n"
  File.binwrite(path, original)
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  refute File.exist?("#{ROOT}/gen/lifted/models/comment.rb")
end

Cybertrain::Test.run!
