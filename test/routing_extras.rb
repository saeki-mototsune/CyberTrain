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

# The file of routes that a compiled gen looks for `AdminOnly.new` in.
ROUTES_TEXT = "#{Dir.tmpdir}/cybertrain-#{Process.pid}-routes.rb"

def routes_text(text)
  File.write(ROUTES_TEXT, text)
  Cybertrain::Gen::RouteFiles.sources = [ROUTES_TEXT]
end

def draw_extras
  routes_text("constraints(AdminOnly.new) do |c|\n")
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

# A compiled gen cannot ask an object what it was given: it takes one when
# all that the routes' files give is `Name.new`.
def doubt_of(line, klass = "Level", word = "constraints", objects = 1)
  routes_text("# constraints(Level.new(9))\nx = 1\n#{line}\n")
  Cybertrain::Gen::RouteFiles.object_doubt(klass, word, objects).delete_prefix(ROUTES_TEXT)
end

test "what a compiled gen knows an object was given" do
  ["constraints(Level.new) do", "constraints Level.new do", "scope constraints: Level.new() do",
   "get \"/a\", :constraints => ::Level.new", "constraints(Level.new) { |map| map.get :a }",
   "constraints(subdomain: \"a\") { get :a, constraints: Level.new }",
   "constraints Admin do\n  constraints: Level.new, # why\n  to: x",
   "get \"/a\", to: redirect(target), constraints: Level.new", "get(\"/a\"); scope constraints: Level.new do",
   "scope \"/a\",\n  constraints: Level.new do", "constraints(LevelTwo) { get :b, constraints: Level.new }\nLevel2 = 1"].each do |line|
    assert_equal "#{line}: ", "#{line}: #{doubt_of(line)}"
  end
  ["(Level.new 3)", "Level.new 3", "Level.new(low: 3)", "Level[3]", "Level::STRICT", "Level.strict", "Level.of(\"pro\")",
   "((Level.new 3))", "Level.new.with(plan: 1)", "Level.new\n  .with(3)", "@strict", "$strict", "strict", "STRICT",
   "a ? Level.new : Level.new(3)", "Strict; Strict = Level.new(3)", "Level::Strict\n  Strict = new(3)",
   "Level::Strict\nLevel::Strict = 1", "\n  Level.new(3)", "[Level.new(3)].first"].each do |given|
    line = "scope(constraints: Level.new) { get :a }; get :b, constraints: #{given}"
    assert_equal "#{given} :3", "#{given} #{doubt_of(line)}"
  end
  # A block of the object's own.
  ["constraints(Level.new do |l|", "constraints (Level.new() do |l|", "scope(constraints: Level.new do |l|",
   "scope(\"/a\",\n  :constraints => Level.new do |l|"].each do |line|
    assert_equal "#{line} true", "#{line} #{doubt_of(line).match?(/\A:[34]\z/)}"
  end
  # Another object than the files show, or options of another file.
  assert_equal "config/routes.rb", doubt_of("constraints(Level.new) { get :a }", "Tier")
  assert_equal "config/routes.rb", doubt_of("constraints(Level.new) { get :a }", "Api::Level")
  assert_equal "", doubt_of("constraints(Api::Level.new) { get :a }", "Api::Level")
  assert_equal "", doubt_of("constraints(Level.new) { get :a, constraints: Level.new }", "Level", "constraints", 2)
  assert_equal "config/routes.rb",
               doubt_of("constraints(Level.new) { get :a }\nget :b, Shared::OPTS", "Level", "constraints", 2)
  assert_equal ":4", doubt_of("constraints(Level.new) { get :a }\nscope(**Shared::OPTIONS) { }")
  assert_equal "", doubt_of("get \"/redirect\", to: redirect(Mover.new, status: 302)", "Mover", "redirect")
  assert_equal ":3", doubt_of("get \"/a\", to: redirect(Mover.new); get \"/b\", to:redirect(Mover.new(3))", "Mover", "redirect")
  ["Mover[1]", "Mover::NEWS", "Mover.new(1)", "target"].each do |given|
    line = "get \"/a\", to: redirect(Mover.new); get \"/b\", to: redirect(#{given})"
    assert_equal "#{given} :3", "#{given} #{doubt_of(line, "Mover", "redirect")}"
  end
  File.delete(ROUTES_TEXT)
end

class Tier
  def initialize(low = 0) = (@low = low)
  def matches?(request) = request.port >= @low
end

test "an object that the routes' files do not show is refused" do
  # Not this file's: neither gen, compiled or under Ruby, may write Tier.new.
  routes_text("constraints(AdminOnly.new) do |c|\n")
  tiers = [Tier.new(3)]
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { constraints(tiers[0]) { get "/a", to: "a#b" } }
  end
  assert_includes message, "constraints: "
  assert_includes message, "Tier"
  File.delete(ROUTES_TEXT)
end

def drawn_with(text, &block)
  routes_text(text)
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw(&block)
  ""
rescue ArgumentError => e
  e.message
end

# What another file writes: the text says `Tier.new` once, and gen is given two.
module SharedTier
  def self.made = Tier.new(3)
end

test "an object more than the routes' files show is refused, and the same one twice is one" do
  text = "constraints(Tier.new) { }\nget \"/b\", SharedTier.opts\n"
  message = drawn_with(text) do
    constraints(Tier.new) { get "/a", to: "x#y" }
    scope(constraints: SharedTier.made) { get "/b", to: "x#y" }
  end
  assert_includes message, "constraints: "
  assert_includes message, "given"
  message = drawn_with(text) do
    resources :a, :b, constraints: Tier.new, only: :index
  end
  # Drawn a second time to compare the helpers: still one object.
  assert_equal "", RUBY_ENGINE == "ruby" ? "" : message
  File.delete(ROUTES_TEXT)
end

Cybertrain::Test.run!
