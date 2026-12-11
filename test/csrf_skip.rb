require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/controller"
require "cybertrain/middleware/session_store"
require "cybertrain/middleware/csrf_protection"
require "cybertrain/router"

# skip_forgery_protection (docs/design.md D127): once a controller declares
# it, CsrfProtection passes a request whose token fails on to the router,
# and the controller decides. Driven through the production order
# (SessionStore -> CsrfProtection -> Router) with Test::Client.

SECRET = "skip-secret"

class AppController < Cybertrain::Controller
  def create = render(plain: "app created")
end

class ApiController < AppController
  skip_forgery_protection only: [:create]

  def create = render(plain: "api created")
  def destroy = render(plain: "api destroyed")
end

class BotApiController < ApiController
  def create = render(plain: "bot created")
end

class HooksController < AppController
  skip_forgery_protection except: [:destroy]

  def create = render(plain: "hook created")
  def destroy = render(plain: "hook destroyed")
end

router = Cybertrain::Router.new
router.get("/token") { |ctx| ctx.response.body = ctx.session.csrf_token! }
router.add_action("POST", "/app") { |ctx| AppController.new(ctx).process(:create) { |c| c.create } }
router.add_action("POST", "/api") { |ctx| ApiController.new(ctx).process(:create) { |c| c.create } }
router.add_action("DELETE", "/api") { |ctx| ApiController.new(ctx).process(:destroy) { |c| c.destroy } }
router.add_action("POST", "/bot") { |ctx| BotApiController.new(ctx).process(:create) { |c| c.create } }
router.add_action("POST", "/hooks") { |ctx| HooksController.new(ctx).process(:create) { |c| c.create } }
router.add_action("DELETE", "/hooks") { |ctx| HooksController.new(ctx).process(:destroy) { |c| c.destroy } }
router.add_action("POST", "/old") { |ctx| Cybertrain::Router.redirect_to(ctx, "/new", 308) }
# Drawn by hand, not with add_action: its handler checks no token.
PLAIN_RAN = [false]
router.post("/plain") { |ctx| PLAIN_RAN[0] = true; ctx.response.body = "plain ran" }

app = Cybertrain::SessionStore.new(Cybertrain::CsrfProtection.new(router), secret: SECRET)

test "the declaration makes CsrfProtection pass the verdict on" do
  assert Cybertrain::CsrfProtection.deferred?
  assert Cybertrain::Controller.forgery_protection_skipped?(ApiController, :create)
  refute Cybertrain::Controller.forgery_protection_skipped?(ApiController, :destroy)
  refute Cybertrain::Controller.forgery_protection_skipped?(AppController, :create)
end

test "a skipped action takes a request without a token" do
  client = Cybertrain::Test::Client.new(app)
  res = client.post("/api", {})
  assert_response res, :ok
  assert_equal "api created", res.body
  res = client.post("/bot", {})
  assert_response res, :ok
  assert_equal "bot created", res.body
  res = client.post("/hooks", {})
  assert_equal "hook created", res.body
end

test "an action the skip does not cover answers 403" do
  client = Cybertrain::Test::Client.new(app)
  res = client.post("/app", {})
  assert_response res, :forbidden
  assert_equal "Invalid authenticity token", res.body
  res = client.request("DELETE", "/api", "", {})
  assert_response res, :forbidden
  res = client.request("DELETE", "/hooks", "", {})
  assert_response res, :forbidden
end

test "a request no controller takes still answers 403" do
  client = Cybertrain::Test::Client.new(app)
  assert_response client.post("/nowhere", {}), :forbidden
  res = client.post("/old", {})
  assert_response res, :forbidden
  assert_equal "Invalid authenticity token", res.body
end

test "a handler that checks no token answers 403 before it runs" do
  client = Cybertrain::Test::Client.new(app)
  res = client.post("/plain", {})
  assert_response res, :forbidden
  assert_equal "Invalid authenticity token", res.body
  refute PLAIN_RAN[0]
end

test "a good token passes everywhere" do
  client = Cybertrain::Test::Client.new(app)
  token = client.get("/token").body
  res = client.post("/app", { "authenticity_token" => token })
  assert_response res, :ok
  assert_equal "app created", res.body
  assert_response client.post("/nowhere", { "authenticity_token" => token }), :not_found
  res = client.post("/plain", { "authenticity_token" => token })
  assert_equal "plain ran", res.body
end

Cybertrain::Test.run!
