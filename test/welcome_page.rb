# The welcome page of an application without a root route (docs/design.md
# D227): `GET /` in development answers Cybertrain::Dev::WelcomePage; the
# application's own root and a public/index.html win over it; every other
# path, and `/` in the test environment, are a 404 as before.
#
# A booted Application links SQLite through FFI, so its snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).
require "stringio"
require "cybertrain/core"
require "cybertrain/application"
require "cybertrain/test"
require "cybertrain/test/client"
require_relative "support/file_tree"

WELCOME_ROOT = "tmp/welcome_page_test"
FileTree.remove(WELCOME_ROOT)
FileTree.make_dirs("#{WELCOME_ROOT}/public")
at_exit { FileTree.remove(WELCOME_ROOT) }

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

def welcome_config(env)
  c = Cybertrain::Config.new
  c.env = env
  c.allowed_hosts << "www.example.com" # Test::Client's host
  c.database_path = ":memory:"
  c.pool_size = 1
  c.secret_key_base = "welcome-page-secret"
  c.public_root = "#{WELCOME_ROOT}/public"
  c
end

# GET (or HEAD) path through a booted application on router.
def welcome_request(router, config, verb, path)
  app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: config).boot
  client = Cybertrain::Test::Client.new(app.stack)
  response = client.request(verb, path)
  app.shutdown
  response
end

test "without a root, GET / in development is the welcome page" do
  res = welcome_request(Cybertrain::Router.new, welcome_config("development"), "GET", "/")
  assert_equal 200, res.status
  assert_equal "text/html; charset=utf-8", res.header("Content-Type")
  assert_equal "no-store", res.header("Cache-Control")
  assert_includes res.body, "<h1>Welcome aboard</h1>"
  assert_includes res.body, "root \"articles#index\""
  assert_includes res.body, "CyberTrain #{Cybertrain::VERSION} "
  assert_includes res.body, "Spinel #{Cybertrain::SPINEL_TAG}<"
end

test "an application with other routes but no root still gets it" do
  router = Cybertrain::Router.new
  router.get("/articles", "articles") { |ctx| ctx.response.body = "articles" }
  assert_includes welcome_request(router, welcome_config("development"), "GET", "/").body, "Welcome aboard"
  assert_equal "articles", welcome_request(router, welcome_config("development"), "GET", "/articles").body
end

test "the application's routes are listed, those a browser can open as links" do
  router = Cybertrain::Router.new
  router.get("/articles", "articles") { |ctx| ctx.response.body = "" }
  router.post("/articles") { |ctx| ctx.response.body = "" }
  router.get("/articles/:id", "article") { |ctx| ctx.response.body = "" }
  router.get("/files/*path", "files") { |ctx| ctx.response.body = "" }
  router.get("/admin", "admin") { |ctx| ctx.response.body = "" }.check_request { |ctx| false }
  router.get("/a&b") { |ctx| ctx.response.body = "" }
  router.get("/@:nick/:id.png", "picture") { |ctx| ctx.response.body = "" }
  router.get("/list(/:page)", "list") { |ctx| ctx.response.body = "" }.with_param("page", "1")
  router.add("ANY", "/any", "any") { |ctx| ctx.response.body = "" }
  body = welcome_request(router, welcome_config("development"), "GET", "/").body
  assert_includes body, "<td><code>GET</code></td><td><a href=\"/articles\"><code>/articles</code></a></td>"
  assert_includes body, "<td><code>POST</code></td><td><code>/articles</code></td>"
  assert_includes body, "<td><code>GET</code></td><td><code>/articles/:id</code></td>"
  assert_includes body, "<td><code>/files/*path</code></td>"
  assert_includes body, "<td><code>/admin</code></td>"
  assert_includes body, "<a href=\"/a&amp;b\"><code>/a&amp;b</code></a>"
  # A path with parts to fill in or to leave out is text.
  assert_includes body, "<td><code>/@:nick/:id.png</code></td>"
  assert_includes body, "<td><code>/list(/:page)</code></td>"
  assert_includes body, "<td><code>ANY</code></td><td><code>/any</code></td>"
  assert body.index("href=\"/\"").nil?
  assert body.index("generate scaffold").nil?
end

test "without any route the page shows the first commands and no list" do
  body = welcome_request(Cybertrain::Router.new, welcome_config("development"), "GET", "/").body
  assert_includes body, "cybertrain generate scaffold article"
  assert body.index("<h2>Routes</h2>").nil?
end

test "HEAD / answers as GET does, and another unmatched path is a 404" do
  assert_equal 200, welcome_request(Cybertrain::Router.new, welcome_config("development"), "HEAD", "/").status
  res = welcome_request(Cybertrain::Router.new, welcome_config("development"), "GET", "/missing")
  assert_equal 404, res.status
  assert_equal "Not Found", res.body
end

test "the application's root wins" do
  router = Cybertrain::Router.new
  router.get("/", "root") { |ctx| ctx.response.body = "home" }
  assert_equal "home", welcome_request(router, welcome_config("development"), "GET", "/").body
end

test "public/index.html wins" do
  index = "#{WELCOME_ROOT}/public/index.html"
  File.write(index, "<h1>Static</h1>\n")
  assert_equal "<h1>Static</h1>\n", welcome_request(Cybertrain::Router.new, welcome_config("development"), "GET", "/").body
  File.delete(index)
end

test "the application's Content-Security-Policy does not block the page's styles" do
  config = welcome_config("development")
  config.content_security_policy { |policy| policy.default_src(:none) }
  res = welcome_request(Cybertrain::Router.new, config, "GET", "/")
  assert_equal Cybertrain::Dev::WelcomePage::POLICY, res.header("Content-Security-Policy")
end

# Production boots only with embedded views, which an application of this
# test has none of; its stack is built without a boot.
test "in test and production GET / without a root is a 404" do
  res = welcome_request(Cybertrain::Router.new, welcome_config("test"), "GET", "/")
  assert_equal 404, res.status
  assert_equal "Not Found", res.body
  production = welcome_config("production")
  production.force_ssl = false
  app = Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" },
                                    config: production)
  assert_equal 404, Cybertrain::Test::Client.new(app.stack).get("/").status
end

Cybertrain::Test.run!
