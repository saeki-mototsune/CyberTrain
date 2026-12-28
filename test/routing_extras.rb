require "cybertrain/html"
require "cybertrain/router"
require "cybertrain/test"
require "cybertrain/generator"
require "cybertrain/generator/url_support"

# Routing extras (docs/design.md D155): globs, segment and request
# constraints, concerns, direct and resolve. The DSL's output and the
# Router's matching; the Router needs the C build (spinel-telemetry), so
# this test runs compiled.

class AdminOnly
  def matches?(request) = request.header("x-admin") == "1"
end

def dispatch_extra(router, method, target, headers = {})
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(method, target, headers, "", "127.0.0.1"))
  router.call(ctx)
  ctx
end

def draw_extras
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    concern :commentable do |c|
      c.resources :comments, only: [:index]
    end
    get "/files/*path", to: "files#show"
    get "/books/*section/:title", to: "books#show"
    get "/photos/:id", to: "photos#show", constraints: { id: /[A-Z]\d{5}/ }
    resources :articles, only: [:show], constraints: { id: /\d+/ }, concerns: :commentable
    constraints(subdomain: "admin") do |admin|
      admin.get "/reports", to: "reports#index"
    end
    constraints(AdminOnly.new) do |c|
      c.get "/ops", to: "ops#index"
    end
    resource :basket, only: [:show]
    direct :homepage do
      "https://rubyonrails.org"
    end
    resolve("Basket") { [:basket] }
  end
  Cybertrain::Routes.specs
end

def spec_named(specs, name)
  specs.each { |s| return s if s.name == name }
  raise "no route #{name}"
end

test "globs take the rest of the path and name the helper argument" do
  specs = draw_extras
  assert_equal ["path"], spec_named(specs, "files_path").helper_args
  assert_equal ["section", "title"], spec_named(specs, "books_section_title").helper_args
  source = Cybertrain::Gen::RoutesEmitter.emit(specs)
  assert_includes source, "def files_path_path(path, options = {})"
  assert_includes source, "\"/files/\#{Cybertrain::Gen.glob_segment(path)}\""
  assert_equal "a/b%20c/d.txt", Cybertrain::Gen.glob_segment("a/b c/d.txt")
  # A value right after the first "/" must not make it "//host".
  emitter = Cybertrain::Gen::RoutesEmitter
  assert_equal "Cybertrain::Gen.rooted__routes(\"/\#{Cybertrain::Gen.glob_segment(path)}\")", emitter.path_expr("/*path", ["path"])
  assert_includes emitter.path_expr("/:owner/:name", %w[owner name]), "Cybertrain::Gen.rooted__routes("
  assert_equal "\"/\#{Cybertrain::Gen.segment(id)}\"", emitter.path_expr("/:id", ["id"])
  assert_equal ["/evil.example/x", "/x//y", "/", "/"],
               ["///evil.example/x", "/x//y", "//", "/"].map { |path| Cybertrain::Gen.rooted__routes(path) }
end

test "segment constraints are anchored, reach nested resources and refuse anchors" do
  specs = draw_extras
  assert_equal ".constrain(\"id\", /\\A(?:[A-Z]\\d{5})\\z/)", spec_named(specs, "photos_id").constraint_source
  assert_equal ".constrain(\"id\", /\\A(?:\\d+)\\z/)", spec_named(specs, "article").constraint_source
  assert_equal ".constrain(\"article_id\", /\\A(?:\\d+)\\z/)", spec_named(specs, "article_comments").constraint_source
  Cybertrain::Routes.reset!
  msg = assert_raises(ArgumentError) do
    Cybertrain::Routes.draw { get "/p/:id", to: "p#show", constraints: { id: /^\d+$/ } }
  end
  assert_includes msg, "anchors"
  Cybertrain::Routes.reset!
  msg = assert_raises(ArgumentError) do
    Cybertrain::Routes.draw { get "/p/:id", to: "p#show", constraints: { slug: /x/ } }
  end
  assert_includes msg, "constraints: :slug is not a segment of the route"
  Cybertrain::Routes.reset!
  # Only CRuby knows where a lambda is written.
  msg = begin
    Cybertrain::Routes.draw do
      constraints(->(r) { r.nil? }) { |c| c.get "/x", to: "x#y" }
    end
    Cybertrain::Routes.specs.last.request_check_source
  rescue ArgumentError => e
    e.message
  end
  assert_includes msg, RUBY_ENGINE == "ruby" ? "route_block_1(ctx.request)" : "run `cybertrain gen`"
end

test "request constraints become a check of the request" do
  specs = draw_extras
  assert_equal "ctx.request.subdomain == \"admin\"", spec_named(specs, "reports").request_check_source
  assert_equal "AdminOnly.new.matches?(ctx.request)", spec_named(specs, "ops").request_check_source
  source = Cybertrain::Gen::RoutesEmitter.emit(specs)
  assert_includes source, ".check_request { |ctx| ctx.request.subdomain == \"admin\" }"
end

test "direct and resolve" do
  source = Cybertrain::Gen::RoutesEmitter.emit(draw_extras)
  assert_includes source, "def homepage_path(options = {})"
  assert_includes source, "when \"homepage_path\", \"homepage_url\" then Cybertrain::Gen.with_options(\"https://rubyonrails.org\", options)"
  assert_includes source, "Cybertrain::Gen.resolve_route(\"basket\", \"basket\")"
  Cybertrain::Gen.resolve_route("basket", "basket")
  assert_equal "basket", Cybertrain::Gen.resolved_route("basket")
  assert_equal "", Cybertrain::Gen.resolved_route("post")
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resolve("Basket") { [:nope] } }
  msg = assert_raises(ArgumentError) { Cybertrain::Gen::RoutesEmitter.emit(Cybertrain::Routes.specs) }
  assert_includes msg, "no route is named nope"
  Cybertrain::Routes.reset!
  msg = assert_raises(ArgumentError) { Cybertrain::Routes.draw { concerns :missing } }
  assert_includes msg, "no concern :missing"
end

def extras_router
  router = Cybertrain::Router.new
  router.add_action("GET", "/files/*path", "files") { |c| c.response.body = "file #{c.params[:path]} #{c.request.format_extension}" }
  router.add_action("GET", "/books/*section/:title", "book") do |c|
    c.response.body = "book #{c.params[:section]} #{c.params[:title]}"
  end
  router.add_action("GET", "/photos/:id", "photo") { |c| c.response.body = "photo #{c.params[:id]}" }
       .constrain("id", /\A(?:[A-Z]\d{5})\z/)
  router.add_action("GET", "/reports", "reports") { |c| c.response.body = "reports" }
       .check_request { |ctx| ctx.request.subdomain == "admin" }
  router.add_action("GET", "/ops", "ops") { |c| c.response.body = "ops" }
       .check_request { |ctx| AdminOnly.new.matches?(ctx.request) }
  router
end

test "a glob matches one or more segments, splits the format and keeps dots" do
  router = extras_router
  assert_equal "file a/b.v2/c json", dispatch_extra(router, "GET", "/files/a/b.v2/c.json").response.body
  assert_equal "file x ", dispatch_extra(router, "GET", "/files/x").response.body
  assert_equal 404, dispatch_extra(router, "GET", "/files").response.status
  assert_equal "book x/y z", dispatch_extra(router, "GET", "/books/x/y/z").response.body
  assert_equal 404, dispatch_extra(router, "GET", "/books/z").response.status
end

test "a segment constraint decides the match" do
  router = extras_router
  assert_equal "photo A12345", dispatch_extra(router, "GET", "/photos/A12345").response.body
  assert_equal 404, dispatch_extra(router, "GET", "/photos/12345").response.status
  assert_equal 404, dispatch_extra(router, "GET", "/photos/A123456").response.status
end

test "request checks: subdomain and a constraint object" do
  router = extras_router
  assert_equal "reports", dispatch_extra(router, "GET", "/reports", { "host" => "admin.example.com:3000" }).response.body
  assert_equal 404, dispatch_extra(router, "GET", "/reports", { "host" => "www.example.com" }).response.status
  assert_equal "ops", dispatch_extra(router, "GET", "/ops", { "x-admin" => "1" }).response.body
  assert_equal 404, dispatch_extra(router, "GET", "/ops").response.status
end

test "Request#host, #domain and #subdomain" do
  req = Cybertrain::Request.new("GET", "/", { "host" => "A.B.Example.com:8080" }, "", "127.0.0.1")
  assert_equal "a.b.example.com", req.host
  assert_equal "example.com", req.domain
  assert_equal "a.b", req.subdomain
  ip = Cybertrain::Request.new("GET", "/", { "host" => "10.0.0.1" }, "", "127.0.0.1")
  assert_equal "", ip.subdomain
  assert_equal "", ip.domain
end

# As a compiled gen does, which has not the source of config/routes.rb.
test "a constraint's arguments that gen/routes.rb has are not written away" do
  Dir.chdir("test/fixtures/drawn_routes") do
    puts assert_raises("ArgumentError") { Cybertrain::Gen::RouteClosures.refuse_loss("LevelConstraint", "constraints:") }
    assert Cybertrain::Gen::RouteClosures.refuse_loss("AdminOnly", "constraints:").nil?
  end
end

Cybertrain::Test.run!
