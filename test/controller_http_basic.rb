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
# The controller extras of docs/design.md D149: HTTP Basic authentication
# (http_basic_authenticate_with, authenticate_with_http_basic,
# authenticate_or_request_with_http_basic, request_http_basic_authentication),
# redirect_back / redirect_back_or_to and skip_after_action, as Rails'.

AFTER_LOG = Array.new(0) { "" }

class VaultController < Cybertrain::Controller
  http_basic_authenticate_with name: "admin", password: "s3cr:et", except: [:open]

  def show = render plain: "vault"
  def open = render plain: "open"
end

class RealmVaultController < Cybertrain::Controller
  http_basic_authenticate_with name: "a", password: "b", realm: "Staff \"only\"", message: "no\n", only: :show

  def show = render plain: "staff"
end

class BasicAccountsController < Cybertrain::Controller
  def whoami
    name = authenticate_with_http_basic { |n, p| p == "pw" ? n : nil }
    render plain: name.nil? ? "anonymous" : name
  end

  def update
    who = authenticate_or_request_with_http_basic("Accounts") { |n, p| n == "ann" && p == "pw" ? n : nil }
    return if performed?

    render plain: "updated by #{who}"
  end

  def back = redirect_back(fallback_location: "/home")
  def back_anywhere = redirect_back(fallback_location: "/home", allow_other_host: true, status: :see_other)
  def back_or = redirect_back_or_to("/fallback")
end

class LoggedController < Cybertrain::Controller
  after_action :log_after
  after_action { |_c| AFTER_LOG << "block" }

  def log_after
    AFTER_LOG << "named"
  end

  def run_callback(name)
    case name
    when :log_after then log_after
    else super
    end
  end

  def index = render plain: "index"
  def health = render plain: "ok"
end

class BasicQuietController < LoggedController
  skip_after_action :log_after, only: [:health]
end

def build_app
  router = Cybertrain::Router.new
  router.add("GET", "/vault", "") { |ctx| VaultController.new(ctx).process(:show) { |c| c.show } }
  router.add("GET", "/vault/open", "") { |ctx| VaultController.new(ctx).process(:open) { |c| c.open } }
  router.add("GET", "/staff", "") { |ctx| RealmVaultController.new(ctx).process(:show) { |c| c.show } }
  router.add("GET", "/whoami", "") { |ctx| BasicAccountsController.new(ctx).process(:whoami) { |c| c.whoami } }
  router.add("POST", "/account", "") { |ctx| BasicAccountsController.new(ctx).process(:update) { |c| c.update } }
  router.add("GET", "/back", "") { |ctx| BasicAccountsController.new(ctx).process(:back) { |c| c.back } }
  router.add("GET", "/back_anywhere", "") do |ctx|
    BasicAccountsController.new(ctx).process(:back_anywhere) { |c| c.back_anywhere }
  end
  router.add("GET", "/back_or", "") { |ctx| BasicAccountsController.new(ctx).process(:back_or) { |c| c.back_or } }
  router.add("GET", "/logged", "") { |ctx| LoggedController.new(ctx).process(:index) { |c| c.index } }
  router.add("GET", "/quiet", "") { |ctx| BasicQuietController.new(ctx).process(:index) { |c| c.index } }
  router.add("GET", "/quiet/health", "") { |ctx| BasicQuietController.new(ctx).process(:health) { |c| c.health } }
  Cybertrain::App.new(router, public_root: "test/no_such_public_dir", logging: false)
end

client = Cybertrain::Test::Client.new(build_app)

def basic(name, password)
  { "authorization" => "Basic " + Base64.strict_encode64("#{name}:#{password}") }
end

test "HttpBasic reads the name and the password; a colon belongs to the password" do
  header = "Basic " + Base64.strict_encode64("ann:pa:ss")
  assert Cybertrain::HttpBasic.present?(header)
  assert_equal ["ann", "pa:ss"], [Cybertrain::HttpBasic.user_name(header), Cybertrain::HttpBasic.password(header)]
  assert_equal ["ann", "pw"], [Cybertrain::HttpBasic.user_name("basic   YW5uOnB3 "), Cybertrain::HttpBasic.password("basic   YW5uOnB3 ")]
  refute Cybertrain::HttpBasic.present?("Bearer abc")
  refute Cybertrain::HttpBasic.present?("Basic")
  refute Cybertrain::HttpBasic.present?("")
  assert_equal ["", ""], [Cybertrain::HttpBasic.user_name("Bearer x"), Cybertrain::HttpBasic.password("Bearer x")]
  assert Cybertrain::HttpBasic.matches?("same", "same")
  refute Cybertrain::HttpBasic.matches?("same", "sam")
end

test "http_basic_authenticate_with lets the right name and password through and answers 401 otherwise" do
  ok = client.get("/vault", basic("admin", "s3cr:et"))
  assert_equal [200, "vault"], [ok.status, ok.body]
  [basic("admin", "wrong"), basic("root", "s3cr:et"), { "authorization" => "Bearer x" }, {}].each do |headers|
    res = client.get("/vault", headers)
    assert_equal 401, res.status
    assert_equal %(Basic realm="Application"), res.header("www-authenticate")
    assert_equal "HTTP Basic: Access denied.\n", res.body
  end
  assert_equal [200, "open"], [client.get("/vault/open").status, client.get("/vault/open").body]
  res = client.get("/staff")
  assert_equal [401, %(Basic realm="Staff only"), "no\n"], [res.status, res.header("www-authenticate"), res.body]
  assert_equal 200, client.get("/staff", basic("a", "b")).status
end

test "authenticate_with_http_basic and authenticate_or_request_with_http_basic" do
  assert_equal "ann", client.get("/whoami", basic("ann", "pw")).body
  assert_equal "anonymous", client.get("/whoami", basic("ann", "no")).body
  assert_equal "anonymous", client.get("/whoami").body
  ok = client.request("POST", "/account", "", basic("ann", "pw"))
  assert_equal [200, "updated by ann"], [ok.status, ok.body]
  res = client.request("POST", "/account", "", basic("ann", "no"))
  assert_equal [401, %(Basic realm="Accounts")], [res.status, res.header("www-authenticate")]
end

test "redirect_back goes to the Referer of this host, else to the fallback" do
  res = client.get("/back", { "referer" => "http://www.example.com/posts?page=2", "host" => "www.example.com" })
  assert_equal [302, "http://www.example.com/posts?page=2"], [res.status, res.header("location")]
  res = client.get("/back", { "referer" => "/posts/1", "host" => "www.example.com" })
  assert_equal "/posts/1", res.header("location")
  res = client.get("/back", { "referer" => "https://evil.example/x", "host" => "www.example.com" })
  assert_equal "/home", res.header("location")
  res = client.get("/back", { "referer" => "http://www.example.com.evil/x", "host" => "www.example.com" })
  assert_equal "/home", res.header("location")
  assert_equal "/home", client.get("/back").header("location")
  res = client.get("/back_anywhere", { "referer" => "https://other.example/x", "host" => "www.example.com" })
  assert_equal [303, "https://other.example/x"], [res.status, res.header("location")]
  assert_equal "/fallback", client.get("/back_or").header("location")
end

test "skip_after_action leaves out a named after callback for the actions given" do
  AFTER_LOG.clear
  client.get("/logged")
  assert_equal ["named", "block"], AFTER_LOG
  AFTER_LOG.clear
  client.get("/quiet")
  assert_equal ["named", "block"], AFTER_LOG
  AFTER_LOG.clear
  client.get("/quiet/health")
  assert_equal ["block"], AFTER_LOG
end

Cybertrain::Test.run!
