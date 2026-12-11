require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/app"
require "cybertrain/test/client"

# cybertrain/controller links SQLite through FFI, so this program cannot run
# under CRuby: its snapshot comes from the compiled binary (spikes/NOTES.md
# rule 23).
#
# HTTP token authentication (docs/design.md D122): Cybertrain::HttpToken
# reads a Bearer or Token credential, and the controller's
# authenticate_with_http_token, authenticate_or_request_with_http_token and
# request_http_token_authentication answer as Rails' do.

TOKENS = { "abc123" => "deploy-bot" }

class BotsController < Cybertrain::Controller
  def show
    name = authenticate_with_http_token { |token, options| "#{TOKENS[token]}#{options["nonce"]}" }
    render plain: name.nil? ? "anonymous" : name
  end

  def create
    bot = authenticate_or_request_with_http_token("Bots") { |token, _options| TOKENS[token] }
    return if performed?

    render plain: "posted by #{bot}"
  end

  def deny
    request_http_token_authentication("Admin \"area\"", "go away\n")
  end
end

def build_app
  router = Cybertrain::Router.new
  router.add("GET", "/bot", "") { |ctx| BotsController.new(ctx).process(:show) { |c| c.show } }
  router.add("POST", "/bot", "") { |ctx| BotsController.new(ctx).process(:create) { |c| c.create } }
  router.add("GET", "/deny", "") { |ctx| BotsController.new(ctx).process(:deny) { |c| c.deny } }
  Cybertrain::App.new(router, public_root: "test/no_such_public_dir", logging: false)
end

client = Cybertrain::Test::Client.new(build_app)

def auth(value)
  { "authorization" => value }
end

test "HttpToken reads a Bearer token, a Token token= parameter and their options" do
  assert_equal "abc123", Cybertrain::HttpToken.token("Bearer abc123")
  assert_equal "abc123", Cybertrain::HttpToken.token("bearer   abc123  ")
  assert_equal "abc==", Cybertrain::HttpToken.token("Bearer abc==")
  assert_equal "abc123", Cybertrain::HttpToken.token('Token token="abc123", nonce="n1"')
  assert_equal "abc123", Cybertrain::HttpToken.token("Token abc123, nonce=n1")
  assert_equal({ "nonce" => "n1" }, Cybertrain::HttpToken.options('Token token="abc123", nonce="n1"'))
  assert_equal({ "nonce" => "n1" }, Cybertrain::HttpToken.options("Bearer abc123; nonce=n1"))
  assert_equal({}, Cybertrain::HttpToken.options("Bearer abc123"))
  assert_equal "", Cybertrain::HttpToken.token("")
  assert_equal "", Cybertrain::HttpToken.token("Bearer")
  assert_equal "", Cybertrain::HttpToken.token("Bearer   ")
  assert_equal "", Cybertrain::HttpToken.token("Basic dXNlcjpwYXNz")
  assert_equal "", Cybertrain::HttpToken.token("abc123")
end

test "authenticate_with_http_token yields the token and answers the block's value, nil without one" do
  assert_equal "deploy-bot", client.get("/bot", auth("Bearer abc123")).body
  assert_equal "deploy-botn1", client.get("/bot", auth('Token token="abc123", nonce="n1"')).body
  assert_equal "anonymous", client.get("/bot").body
  assert_equal "anonymous", client.get("/bot", auth("Basic dXNlcjpwYXNz")).body
end

test "authenticate_or_request_with_http_token answers 401 with WWW-Authenticate unless the block finds one" do
  ok = client.request("POST", "/bot", "", auth("Bearer abc123"))
  assert_equal 200, ok.status
  assert_equal "posted by deploy-bot", ok.body
  [auth("Bearer wrong"), auth("Basic dXNlcjpwYXNz"), {}].each do |headers|
    res = client.request("POST", "/bot", "", headers)
    assert_equal 401, res.status
    assert_equal %(Token realm="Bots"), res.header("www-authenticate")
    assert_equal "HTTP Token: Access denied.\n", res.body
  end
end

test "request_http_token_authentication drops quotes from the realm and sends the message" do
  res = client.get("/deny")
  assert_equal 401, res.status
  assert_equal %(Token realm="Admin area"), res.header("www-authenticate")
  assert_equal "go away\n", res.body
end

Cybertrain::Test.run!
