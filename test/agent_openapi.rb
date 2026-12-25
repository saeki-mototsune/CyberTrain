# cybertrain-test: standalone -- it loads the models of test/fixtures/gen_agent, whose Article other tests define too

require "json"
require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/application"
require "cybertrain/test/client"
require "cybertrain/agent"
require_relative "fixtures/gen_agent/gen/models/article"
require_relative "fixtures/gen_agent/gen/models/comment"
require_relative "fixtures/gen_agent/app/models/article"
require_relative "fixtures/gen_agent/app/models/comment"

# /openapi.json (Cybertrain::Agent::OpenApi): the document of two resources'
# tools, printed into the snapshot, and who may read it. The tools are
# hand-written in the shape gen writes them. cybertrain/agent links SQLite
# through FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain::DB.connect(":memory:")

GOOD = { "Authorization" => "Bearer ctat_good" }

# One valid token; the lines of the audit log are only counted.
class CountingStore < Cybertrain::Agent::Store
  LINES = Array.new(0) { "" }

  def verify_agent(raw)
    raw == "ctat_good" ? Cybertrain::Agent::Grant.new(3, 7, "laptop") : nil
  end

  def start_agent_event(entry)
    LINES << entry.agent_route
    LINES.size
  end

  def finish_agent_event(id, entry)
    nil
  end
end

Cybertrain::Agent.store = CountingStore.new

Field = Cybertrain::Agent::Field

def add_tool(name, kind, verb, pattern, key, record, fields, query, description)
  models = key.empty? ? Field.no_words : [record == "article" ? "Article" : "Comment"]
  Cybertrain::Agent.register_tool(
    Cybertrain::Agent::Tool.new(name, kind, verb, pattern, key, record, models, fields, query, description)
  )
end

def article_fields
  [Field.scalar_field("title", :string, false, ""), Field.scalar_field("body", :string, false, "")]
end

def comment_fields
  [Field.scalar_field("commenter", :string, false, ""), Field.scalar_field("body", :string, false, "")]
end

add_tool("articles_list", :list, "GET", "/articles", "", "article", Field.no_fields, ["from", "page"], "List articles.")
add_tool("articles_create", :create, "POST", "/articles", "article", "article", article_fields, Field.no_words,
         "Create one article.")
add_tool("articles_get", :get, "GET", "/articles/:id", "", "article", Field.no_fields, Field.no_words, "Get one article.")
add_tool("articles_update", :update, "PATCH", "/articles/:id", "article", "article", article_fields, Field.no_words,
         "Update one article; what is left out stays as it is.")
add_tool("articles_delete", :delete, "DELETE", "/articles/:id", "", "article", Field.no_fields, Field.no_words,
         "Delete one article.")
add_tool("comments_create", :create, "POST", "/articles/:article_id/comments", "comment", "comment", comment_fields,
         Field.no_words, "Create one comment.")

# `own` is what the application has at /openapi.json: "" nothing, "route" a
# GET route, "glob" one that takes every path, "file" a file in public/.
def openapi_app(path = "/openapi.json", rate = 0, release = "", own = "")
  config = Cybertrain::Config.new
  config.env = "test"
  config.secret_key_base = "agent-openapi-secret"
  config.log_level = :none
  config.static_files = own == "file"
  config.public_root = "test/fixtures/agent_openapi_public"
  config.openapi_path = path
  config.agent_rate_limit = rate
  config.release = release
  router = Cybertrain::Router.new
  router.add_action("GET", "/openapi.json") { |ctx| ctx.response.body = "the application's own" } if own == "route"
  router.add_action("GET", "/*path") { |ctx| ctx.response.body = "any page" } if own == "glob"
  Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, name: "blog", config: config)
end

APP = openapi_app

def ask(verb, path, headers, app = APP)
  Cybertrain::Test::Client.new(app).request(verb, path, "", headers)
end

test "the document of two resources" do
  res = ask("GET", "/openapi.json", GOOD)
  assert_equal 200, res.status
  assert_equal "application/json; charset=utf-8", res.header("Content-Type")
  assert_equal "no-store", res.header("Cache-Control")
  # Ruby's older json breaks the line in an empty Array or object.
  puts JSON.pretty_generate(JSON.parse(res.body)).gsub(/\[\s+\]/, "[]").gsub(/\{\s+\}/, "{}")
end

test "the document's version is the release, when there is one" do
  body = ask("GET", "/openapi.json", GOOD, openapi_app("/openapi.json", 0, "v12 \"beta\"")).body
  assert body.include?('"info":{"title":"blog","version":"v12 \"beta\""}')
end

test "the document needs a valid access token" do
  res = ask("GET", "/openapi.json", { "Host" => "localhost" })
  assert_equal 401, res.status
  assert_equal '{"error":"An access token is required"}', res.body
  assert_equal 'Bearer realm="blog"', res.header("WWW-Authenticate")
  # A token of another kind is the application's business elsewhere, not here.
  assert_equal 401, ask("GET", "/openapi.json", { "Authorization" => "Bearer eyJhbGciOi" }).status
  res = ask("GET", "/openapi.json", { "Authorization" => "Bearer ctat_wrong" })
  assert_equal '401 {"error":"The access token is not valid"}', "#{res.status} #{res.body}"
  assert_equal 401, ask("POST", "/openapi.json", { "Host" => "localhost" }).status
end

test "without an access token the application's own answer at the path stands" do
  visitor = { "Host" => "localhost" }
  other = { "Authorization" => "Bearer eyJhbGciOi" }
  route = openapi_app("/openapi.json", 0, "", "route")
  assert_equal "the application's own", ask("GET", "/openapi.json", visitor, route).body
  assert_equal "the application's own", ask("GET", "/openapi.json", other, route).body
  assert_equal "any page", ask("GET", "/openapi.json", visitor, openapi_app("/openapi.json", 0, "", "glob")).body
  file = openapi_app("/openapi.json", 0, "", "file")
  assert_equal "{\"title\":\"a file of the application\"}\n", ask("GET", "/openapi.json", visitor, file).body
  assert_equal 200, ask("HEAD", "/openapi.json", visitor, file).status
  # Neither has an answer to a POST.
  assert_equal 401, ask("POST", "/openapi.json", visitor, route).status
  assert_equal 401, ask("POST", "/openapi.json", visitor, file).status
  # The file is there, but the application serves no files.
  assert_equal 401, ask("GET", "/openapi.json", visitor).status
  # An access token opens the document, and a wrong one nothing.
  [route, file].each do |app|
    assert ask("GET", "/openapi.json", GOOD, app).body.start_with?('{"openapi":"3.1.0",')
    assert_equal 401, ask("GET", "/openapi.json", { "Authorization" => "Bearer ctat_wrong" }, app).status
  end
end

test "a path that is a tool's own is refused at boot" do
  config = Cybertrain::Config.new
  assert_equal "", Cybertrain::Features.boot_problem(config)
  config.openapi_path = "/articles"
  assert_equal "openapi_path must differ from the path of the tool articles_list (both are \"/articles\")",
               Cybertrain::Features.boot_problem(config)
  # The Router takes this for /articles.
  config.openapi_path = "/articles.json"
  assert_equal "openapi_path must differ from the path of the tool articles_list (\"/articles.json\" is \"/articles\")",
               Cybertrain::Features.boot_problem(config)
  config.openapi_path = ""
  assert_equal "", Cybertrain::Features.boot_problem(config)
end

test "HEAD is answered, another method is a 405" do
  assert_equal 200, ask("HEAD", "/openapi.json", GOOD).status
  ["POST", "DELETE"].each do |verb|
    res = ask(verb, "/openapi.json", GOOD)
    assert_equal '405 {"error":"Method not allowed"}', "#{res.status} #{res.body}"
    assert_equal "GET, HEAD", res.header("Allow")
  end
end

test "reading the document counts in the token's limit and writes no line of the audit log" do
  Cybertrain::RateLimit.reset_all!
  travel_to(Time.at(1_800_000_010))
  app = openapi_app("/openapi.json", 1)
  assert_equal 200, ask("GET", "/openapi.json", GOOD, app).status
  assert_equal 429, ask("GET", "/openapi.json", GOOD, app).status
  assert_equal 0, CountingStore::LINES.size
end

test "the path is a setting, and an empty one leaves it to the application" do
  visitor = { "Host" => "localhost" }
  moved = openapi_app("/api/schema", 0, "", "route")
  assert ask("GET", "/api/schema", GOOD, moved).body.start_with?('{"openapi":"3.1.0",')
  assert_equal "the application's own", ask("GET", "/openapi.json", visitor, moved).body
  off = openapi_app("", 0, "", "route")
  assert_equal "the application's own", ask("GET", "/openapi.json", visitor, off).body
  assert_equal 404, ask("GET", "/openapi.json", GOOD, off).status
end

test "the document is built once, with one operation for a method and a path" do
  first = ask("GET", "/openapi.json", GOOD).body
  add_tool("posts_list", :list, "GET", "/articles", "", "post", Field.no_fields, Field.no_words, "List posts.")
  assert_equal first, ask("GET", "/openapi.json", GOOD).body
  fresh = ask("GET", "/openapi.json", GOOD, openapi_app).body
  assert_equal first, fresh
end

Cybertrain::Test.run!
