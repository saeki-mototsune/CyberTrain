# Cybertrain::Config and Cybertrain::Application: config defaults and
# environment overrides, the secret, the production stack (ErrorPages in
# front), and a booted Application serving requests through its full
# middleware stack (RequestLogger -> Static -> MethodOverride ->
# SessionStore -> CsrfProtection -> Router) with
# Cybertrain::Test::Client -- every middleware the program requires is
# exercised (spikes/NOTES.md rule 36).
#
# It links SQLite through FFI (Application#boot connects the database), so
# it cannot run under CRuby: its snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
require "stringio"
require "zlib"
require "cybertrain"
require "cybertrain/application"
require "cybertrain/test"
require "cybertrain/test/client"
require_relative "support/log_capture"
require_relative "support/file_tree"

# ---- a scratch app root: views, public files, the secret key -------------

ROOT = "tmp/application_test"

def write_file(path, content)
  dir = File.dirname(path)
  parts = dir.split("/")
  current = +""
  parts.each do |part|
    current << "/" unless current.empty?
    current << part
    Dir.mkdir(current) unless Dir.exist?(current)
  end
  File.write(path, content)
  nil
end

FileTree.remove(ROOT)
write_file("#{ROOT}/views/layouts/site.html.erb", "<title>Site</title>\n<%= csrf_meta_tags %>\n<%= yield %>\n")
write_file("#{ROOT}/views/pages/index.html.erb", "<h1>Home</h1>\n")
write_file("#{ROOT}/views/pages/links.html.erb", "<%= link_to \"Notes\", notes_path %>\n")
write_file("#{ROOT}/public/robots.txt", "User-agent: *\n")
at_exit { FileTree.remove(ROOT) }

# Every variable Config reads, cleared so the defaults are deterministic.
CONFIG_ENV = ["CYBERTRAIN_ENV", "PORT", "CYBERTRAIN_DATABASE", "CYBERTRAIN_SECRET_KEY_BASE", "SPINEL_WORKERS",
              "CYBERTRAIN_HOST", "CYBERTRAIN_ALLOWED_HOSTS", "CYBERTRAIN_SESSION_SAME_SITE", "CYBERTRAIN_SESSION_PARTITIONED",
              "CYBERTRAIN_REUSE_PORT"]
SAVED_ENV = {}
CONFIG_ENV.each do |name|
  value = ENV[name]
  SAVED_ENV[name] = value unless value.nil?
end

def clear_config_env
  CONFIG_ENV.each { |name| ENV.delete(name) }
  nil
end

def restore_config_env
  clear_config_env
  SAVED_ENV.each_key { |name| ENV[name] = SAVED_ENV[name].to_s }
  nil
end

# The chain's classes, outermost first.
def stack_names(app)
  names = []
  node = app.stack
  until node.nil?
    names << node.class.name
    node = node.app
  end
  names
end

# ---- Config ----------------------------------------------------------------

test "config defaults in development" do
  clear_config_env
  c = Cybertrain::Config.new
  restore_config_env
  assert_equal "development", c.env
  assert c.development?
  refute c.test?
  refute c.production?
  assert_equal "127.0.0.1", c.host
  assert_equal ["localhost", "127.0.0.1", "[::1]"], c.allowed_hosts
  assert_equal 3000, c.port
  assert_equal "storage/development.sqlite3", c.database_path
  assert_equal "", c.secret_key_base
  assert_equal "app/views", c.views_root
  assert_equal "public", c.public_root
  assert_equal "layouts/application", c.layout
  assert_equal :info, c.log_level
  assert_equal "_cybertrain_session", c.session_cookie_name
  assert_equal 1209600, c.session_max_age
  assert_equal 0, c.session_refresh_interval
  assert_equal 4, c.pool_size
  refute c.session_secure
  assert_equal "Lax", c.session_same_site
  refute c.session_partitioned
  assert c.static_files
  assert c.csrf
  assert c.csrf_exempt_prefixes.empty?
  assert_equal 10_485_760, c.max_body_bytes
  assert c.body_limits.empty?
  assert_equal 120, c.body_timeout
  assert_equal 1024, c.max_connections
  assert c.http2
  assert_equal 100, c.max_streams
  assert_equal 5_242_880, c.max_upload_bytes
  assert_equal 128, c.max_multipart_parts
  assert_equal "storage/uploads", c.upload_root
  assert_equal 1, c.workers
  refute c.reuse_port
  assert_equal "tmp/secret_key", c.secret_key_path
end

test "CYBERTRAIN_REUSE_PORT turns reuse_port on" do
  clear_config_env
  ENV["CYBERTRAIN_REUSE_PORT"] = "1"
  on = Cybertrain::Config.new
  ENV["CYBERTRAIN_REUSE_PORT"] = "0"
  off = Cybertrain::Config.new
  restore_config_env
  assert on.reuse_port
  refute off.reuse_port
end

test "configured forwarding hosts extend the explicit loopback hosts" do
  clear_config_env
  ENV["CYBERTRAIN_HOST"] = "0.0.0.0"
  ENV["CYBERTRAIN_ALLOWED_HOSTS"] = " preview.example, ,other.example "
  c = Cybertrain::Config.new
  restore_config_env
  assert_equal ["localhost", "127.0.0.1", "[::1]", "preview.example", "other.example"], c.allowed_hosts
end

test "environment variables override the config defaults" do
  clear_config_env
  ENV["CYBERTRAIN_ENV"] = "production"
  ENV["PORT"] = "8080"
  ENV["CYBERTRAIN_SECRET_KEY_BASE"] = "from-env"
  ENV["SPINEL_WORKERS"] = "3"
  c = Cybertrain::Config.new
  ENV["CYBERTRAIN_DATABASE"] = "/var/db/blog.sqlite3"
  with_database = Cybertrain::Config.new
  restore_config_env
  assert c.production?
  assert c.session_secure
  assert_equal 8080, c.port
  assert_equal "storage/production.sqlite3", c.database_path
  assert_equal "from-env", c.secret_key_base
  assert_equal 3, c.workers
  assert_equal "/var/db/blog.sqlite3", with_database.database_path
end

test "an empty CYBERTRAIN_DATABASE counts as unset" do
  clear_config_env
  ENV["CYBERTRAIN_ENV"] = "test"
  ENV["CYBERTRAIN_DATABASE"] = ""
  c = Cybertrain::Config.new
  restore_config_env
  assert c.test?
  assert_equal "storage/test.sqlite3", c.database_path
end

test "CYBERTRAIN_HOST, CYBERTRAIN_SESSION_SAME_SITE and CYBERTRAIN_SESSION_PARTITIONED override the defaults" do
  clear_config_env
  ENV["CYBERTRAIN_HOST"] = "0.0.0.0"
  ENV["CYBERTRAIN_SESSION_SAME_SITE"] = "None"
  ENV["CYBERTRAIN_SESSION_PARTITIONED"] = "1"
  c = Cybertrain::Config.new
  ENV["CYBERTRAIN_SESSION_PARTITIONED"] = "true"
  with_true = Cybertrain::Config.new
  restore_config_env
  assert_equal "0.0.0.0", c.host
  assert_equal "None", c.session_same_site
  assert c.session_partitioned
  assert with_true.session_partitioned
end

test "empty CYBERTRAIN_HOST and CYBERTRAIN_SESSION_SAME_SITE count as unset; only 1 and true turn partitioning on" do
  clear_config_env
  ENV["CYBERTRAIN_HOST"] = ""
  ENV["CYBERTRAIN_SESSION_SAME_SITE"] = ""
  ENV["CYBERTRAIN_SESSION_PARTITIONED"] = ""
  empty = Cybertrain::Config.new
  ENV["CYBERTRAIN_SESSION_PARTITIONED"] = "0"
  zero = Cybertrain::Config.new
  ENV["CYBERTRAIN_SESSION_PARTITIONED"] = "false"
  word_false = Cybertrain::Config.new
  ENV["CYBERTRAIN_SESSION_PARTITIONED"] = "yes"
  yes = Cybertrain::Config.new
  restore_config_env
  assert_equal "127.0.0.1", empty.host
  assert_equal "Lax", empty.session_same_site
  refute empty.session_partitioned
  refute zero.session_partitioned
  refute word_false.session_partitioned
  refute yes.session_partitioned
end

test "csrf_exempt_prefixes_error names an entry that does not start and end with a slash, or is the root" do
  c = Cybertrain::Config.new
  assert_equal "", c.csrf_exempt_prefixes_error
  c.csrf_exempt_prefixes = ["/api/", "/hooks/"]
  assert_equal "", c.csrf_exempt_prefixes_error
  c.csrf_exempt_prefixes = ["/api"]
  assert_includes c.csrf_exempt_prefixes_error, "\"/api\" must start and end with"
  c.csrf_exempt_prefixes = ["api/"]
  assert_includes c.csrf_exempt_prefixes_error, "\"api/\""
  c.csrf_exempt_prefixes = ["/"]
  assert_includes c.csrf_exempt_prefixes_error, "\"/\" must start and end with"
  c.csrf_exempt_prefixes = [""]
  assert_includes c.csrf_exempt_prefixes_error, "\"\" must"
end

test "max_body_bytes_error names a value that is not a positive Integer" do
  c = Cybertrain::Config.new
  assert_equal "", c.max_body_bytes_error
  c.max_body_bytes = 1
  assert_equal "", c.max_body_bytes_error
  c.max_body_bytes = 0
  assert_includes c.max_body_bytes_error, "at least 1 (got 0)"
end

test "body_limits_error names an entry no request path could match, or a limit that is not a positive Integer" do
  c = Cybertrain::Config.new
  assert_equal "", c.body_limits_error
  c.body_limits = { "/webhooks/" => 8_192, "/webhooks/stripe" => 1, "/up loads/v1.0" => 50_000_000 }
  assert_equal "", c.body_limits_error
  ["", "/", "//", "webhooks/", "/shops/:id/hooks", "/files/*path", "/web%20hooks", "/webhooks?a=1"].each do |path|
    c.body_limits = { "/ok" => 1, path => 8_192 }
    assert_equal "body_limits entry #{path.inspect} must be a path that starts with \"/\", is not \"/\" alone " \
                 "and holds no \":name\", \"*name\", \"%\" or \"?\"", c.body_limits_error
  end
  c.body_limits = { "/webhooks" => 1, "/webhooks/" => 2 }
  assert_equal "body_limits entry \"/webhooks/\" is the path of another entry too: keep one", c.body_limits_error
  c.body_limits = { "/webhooks/" => 0 }
  assert_equal "body_limits: the limit of \"/webhooks/\" must be an Integer of at least 1 (got 0)", c.body_limits_error
end

test "connection_limits_error names a body_timeout, max_connections or max_streams that is not a positive Integer" do
  c = Cybertrain::Config.new
  assert_equal "", c.connection_limits_error
  c.body_timeout = 1
  c.max_connections = 1
  assert_equal "", c.connection_limits_error
  c.body_timeout = 0
  assert_equal "body_timeout must be an Integer of at least 1 (got 0)", c.connection_limits_error
  c.body_timeout = 1
  c.max_connections = 0
  assert_equal "max_connections must be an Integer of at least 1 (got 0)", c.connection_limits_error
  c.max_connections = 1
  c.max_streams = 0
  assert_equal "max_streams must be an Integer of at least 1 (got 0)", c.connection_limits_error
end

test "upload_limits_error names a setting that is unusable" do
  c = Cybertrain::Config.new
  assert_equal "", c.upload_limits_error
  c.max_upload_bytes = c.max_body_bytes
  assert_equal "", c.upload_limits_error
  c.max_upload_bytes = c.max_body_bytes + 1
  assert_equal "max_upload_bytes (10485761) must not exceed max_body_bytes (10485760)", c.upload_limits_error
  # a path with a higher limit may receive the file; one with a lower limit
  # does not make room for it
  c.body_limits = { "/hooks/" => 10 }
  assert_equal "max_upload_bytes (10485761) must not exceed max_body_bytes (10485760)", c.upload_limits_error
  c.body_limits = { "/hooks/" => 10, "/uploads/" => 20_000_000 }
  assert_equal "", c.upload_limits_error
  c.max_upload_bytes = 20_000_001
  assert_equal "max_upload_bytes (20000001) must not exceed the highest of body_limits (20000000)", c.upload_limits_error
  c.body_limits = { "/hooks/" => 10 }
  c.max_body_bytes = 30_000_000
  assert_equal "", c.upload_limits_error
  c.max_upload_bytes = 0
  assert_equal "max_upload_bytes must be an Integer of at least 1 (got 0)", c.upload_limits_error
  c.max_upload_bytes = 1
  c.max_multipart_parts = 0
  assert_equal "max_multipart_parts must be an Integer from 1 to 4096 (got 0)", c.upload_limits_error
  c.max_multipart_parts = 4097
  assert_equal "max_multipart_parts must be an Integer from 1 to 4096 (got 4097)", c.upload_limits_error
  c.max_multipart_parts = 4096
  assert_equal "", c.upload_limits_error
  c.upload_root = ""
  assert_equal "upload_root must be a non-empty String", c.upload_limits_error
  c.upload_root = "/var/uploads"
  assert_equal "", c.upload_limits_error
end

test "session_same_site_error is empty for Lax, Strict and None and names the valid values otherwise" do
  c = Cybertrain::Config.new
  c.session_same_site = "Lax"
  assert_equal "", c.session_same_site_error
  c.session_same_site = "Strict"
  assert_equal "", c.session_same_site_error
  c.session_same_site = "None"
  assert_equal "", c.session_same_site_error
  c.session_same_site = "lax"
  assert_equal "CYBERTRAIN_SESSION_SAME_SITE / session_same_site must be Lax, Strict or None (got \"lax\")",
               c.session_same_site_error
end

test "resolve_secret! creates a private secret and parent directories under a permissive umask" do
  c = Cybertrain::Config.new
  c.env = "test"
  c.secret_key_path = "#{ROOT}/tmp/nested/secret_key"
  previous_umask = File.umask(0)
  secret = ""
  begin
    secret = c.resolve_secret!
  ensure
    File.umask(previous_umask)
  end
  assert_equal 64, secret.length
  assert_equal secret, c.secret_key_base
  assert_equal secret, File.read(c.secret_key_path).strip
  assert_equal 0o600, File.stat(c.secret_key_path).mode & 0o777
  assert_equal 0o700, File.stat("#{ROOT}/tmp").mode & 0o777
  assert_equal 0o700, File.stat("#{ROOT}/tmp/nested").mode & 0o777
  again = Cybertrain::Config.new
  again.env = "test"
  again.secret_key_path = c.secret_key_path
  assert_equal secret, again.resolve_secret!
end

test "resolve_secret! restricts an existing key before reuse without changing it or its parent" do
  path = "#{ROOT}/shared/secret_key"
  secret = "a" * 64
  write_file(path, "#{secret}\n")
  File.chmod(0o755, File.dirname(path))
  File.chmod(0o666, path)
  c = Cybertrain::Config.new
  c.env = "development"
  c.secret_key_path = path
  assert_equal secret, c.resolve_secret!
  assert_equal "#{secret}\n", File.read(path)
  assert_equal 0o600, File.stat(path).mode & 0o777
  assert_equal 0o755, File.stat(File.dirname(path)).mode & 0o777
end

test "resolve_secret! replaces an invalid existing key with a private key" do
  path = "#{ROOT}/tmp/invalid_secret_key"
  File.write(path, "invalid\n")
  File.chmod(0o666, path)
  c = Cybertrain::Config.new
  c.env = "test"
  c.secret_key_path = path
  secret = c.resolve_secret!
  assert_equal 64, secret.length
  assert_equal "#{secret}\n", File.read(path)
  assert_equal 0o600, File.stat(path).mode & 0o777
end

test "resolve_secret! keeps an explicit secret_key_base" do
  c = Cybertrain::Config.new
  c.env = "production"
  c.secret_key_base = "configured"
  assert_equal "configured", c.resolve_secret!
end

test "resolve_secret! raises in production when the secret is empty" do
  c = Cybertrain::Config.new
  c.env = "production"
  c.secret_key_base = ""
  c.secret_key_path = "#{ROOT}/tmp/never_written"
  assert_raises("RuntimeError") { c.resolve_secret! }
  refute File.exist?("#{ROOT}/tmp/never_written")
end

# ---- Cybertrain.configure, the way config/app.rb calls it -----------------

Cybertrain.configure do |c|
  c.env = "test"
  c.database_path = ":memory:"
  c.pool_size = 1
  c.views_root = "#{ROOT}/views"
  c.public_root = "#{ROOT}/public"
  c.layout = "layouts/site"
  c.secret_key_path = "#{ROOT}/tmp/secret_key"
  c.log_level = :warn
  c.port = 0
  # Assigned, as config/app.rb does to keep forgery protection on in the
  # test environment, where boot turns it off otherwise (docs/design.md D133).
  c.csrf = true
end

test "Cybertrain.configure fills the process-wide config" do
  assert Cybertrain.config_loaded?
  assert_equal "test", Cybertrain.env.to_s
  assert Cybertrain.env.test?
  assert_equal ":memory:", Cybertrain.config.database_path
  assert_equal "layouts/site", Cybertrain.config.layout
end

test "DB::CLI.database_path follows Cybertrain.config once it is loaded" do
  assert_equal ":memory:", Cybertrain::DB::CLI.database_path
end

# ---- the Application, as Cybertrain::Main builds it for bin/<name>.rb -----

class ApplicationPagesController < Cybertrain::Controller
  def controller_path = "pages"
  def index
    Cybertrain::DB.with { |c| c.execute("SELECT 1 AS one") }
  end

  def links
  end

  def visit
    count = session["visits"]
    session["visits"] = (count.nil? ? 1 : count.to_i + 1).to_s
    render plain: "visits=#{session["visits"]}"
  end

  def create
    render plain: "created #{params[:title]}", status: :created
  end

  # An API action reading a possibly gzip-compressed body under a 100-byte
  # ceiling: the BodyTooLarge / BodyUndecodable it raises must come out of
  # the stack as a 400, like any other client fault.
  def upload
    render plain: "got #{request.decoded_body(100).bytesize} bytes", status: :created
  end

  def destroy
    render plain: "destroyed #{params[:id]}"
  end
end

router = Cybertrain::Router.new
router.get("/", "root") { |ctx| ApplicationPagesController.new(ctx).process(:index) { |c| c.index } }
router.get("/links", "links") { |ctx| ApplicationPagesController.new(ctx).process(:links) { |c| c.links } }
router.get("/visit", "visit") { |ctx| ApplicationPagesController.new(ctx).process(:visit) { |c| c.visit } }
router.post("/notes", "notes") { |ctx| ApplicationPagesController.new(ctx).process(:create) { |c| c.create } }
router.delete("/notes/:id", "note") { |ctx| ApplicationPagesController.new(ctx).process(:destroy) { |c| c.destroy } }
router.post("/api/notes", "api_notes") { |ctx| ApplicationPagesController.new(ctx).process(:create) { |c| c.create } }
router.post("/api/upload", "api_upload") { |ctx| ApplicationPagesController.new(ctx).process(:upload) { |c| c.upload } }
# A response made without a controller action (as a route miss or an error
# page is): it shows the locale the request runs in.
router.get("/locale", "locale") { |ctx| ctx.response.body = "#{I18n.locale} #{I18n.t("errors.messages.blank")}" }

# The Application Cybertrain::Main builds for bin/<name>.rb, minus views:
# and name:. NOTE(Spinel 2026.09.12): a lambda literal written as a keyword
# argument is not seen as escaping, so its parameters keep the no-evidence
# Integer default and read garbage when the template helpers call it (`name`
# arrives as 0). This resolver ignores its arguments; see the path-helper
# test below for the working shape.
APP = Cybertrain::Application.new(router: router, url_resolver: ->(n, a, o) { "/" })
APP.boot
CLIENT = Cybertrain::Test::Client.new(APP)

# The token csrf_meta_tags rendered into the last page.
def page_token(body)
  marker = "name=\"csrf-token\" content=\""
  start = body.index(marker)
  return "" if start.nil?

  from = start + marker.length
  body[from, body.index("\"", from).to_i - from].to_s
end

test "the stack is RequestId, RequestLogger, Stream::Endpoint, HealthCheck, Static, MethodOverride, SessionStore, CsrfProtection, Router" do
  assert_equal ["Cybertrain::RequestId", "Cybertrain::RequestLogger", "Cybertrain::Stream::Endpoint", "Cybertrain::HealthCheck", "Cybertrain::Static",
                "Cybertrain::MethodOverride", "Cybertrain::SessionStore", "Cybertrain::CsrfProtection", "Cybertrain::Router"], stack_names(APP)
end

test "log_level :none, static_files and csrf switch their middleware off" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.static_files = false
  c.csrf = false
  c.secret_key_base = "bare-secret"
  bare = Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/bare/#{name}" }, config: c)
  assert_equal ["Cybertrain::RequestId", "Cybertrain::HostAuthorization", "Cybertrain::Stream::Endpoint", "Cybertrain::HealthCheck", "Cybertrain::MethodOverride", "Cybertrain::SessionStore",
                "Cybertrain::Router"], stack_names(bare)
end

test "the stack's session cookie follows session_same_site and session_partitioned" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.static_files = false
  c.csrf = false
  c.secret_key_base = "framed-secret"
  c.session_same_site = "None"
  c.session_partitioned = true
  framed = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/framed/#{name}" }, config: c)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/visit", { "host" => "localhost" }, ""))
  framed.call(ctx)
  assert ctx.response.cookies[0].end_with?("; SameSite=None; Max-Age=1209600; Secure; Partitioned")
end

test "the stack's session cookie is re-issued every session_refresh_interval" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.static_files = false
  c.csrf = false
  c.secret_key_base = "refreshed-secret"
  c.session_refresh_interval = 86_400
  app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/refreshed/#{name}" }, config: c)
  sealed = Cybertrain::Session.dump(Cybertrain::Session.new({ "user" => "alice", "_issued_at" => "1700000000" }),
                                    Cybertrain::Crypto.derive_key("refreshed-secret", "cybertrain session"))
  travel_to(Time.at(1_700_086_400))
  client = Cybertrain::Test::Client.new(app)
  first = client.get("/locale", { "host" => "localhost", "cookie" => "_cybertrain_session=#{sealed}" })
  assert_equal 1, first.cookies.length
  assert_includes first.cookies[0], "; Max-Age=1123200"
end

test "development rejects hostile hosts before pages, static files, sessions and writes" do
  # A fixed time for the Blocked host lines this prints (the snapshot).
  travel_to(Time.utc(2026, 11, 11, 12))
  c = Cybertrain::Config.new
  c.env = "development"
  c.host = "0.0.0.0"
  c.log_level = :none
  # The Blocked host lines are printed (the snapshot): no request id in them.
  c.log_tags = []
  c.secret_key_base = "host-test-secret"
  c.public_root = "#{ROOT}/public"
  app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: c)
  client = Cybertrain::Test::Client.new(app)
  page = client.get("/", { "host" => "localhost:3000" })
  token = page_token(page.body)
  refute token.empty?
  assert_equal 200, client.get("/robots.txt", { "host" => "127.0.0.1" }).status
  ["/", "/robots.txt", "/visit"].each do |path|
    res = client.get(path, { "host" => "rebind.example", "x-forwarded-host" => "localhost" })
    assert_equal 403, res.status
    assert_equal "Blocked host", res.body
    assert res.cookies.empty?
  end
  res = client.post("/notes/7", { "_method" => "delete", "authenticity_token" => token }, { "host" => "rebind.example" })
  assert_equal 403, res.status
  assert_equal "Blocked host", res.body
  assert res.cookies.empty?
  assert_equal 200, client.post("/notes/7", { "_method" => "delete", "authenticity_token" => token }, { "host" => "localhost" }).status
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/", { "host" => "rebind.example" }, ""))
  app.call(ctx)
  assert ctx.session.nil?
end

test "production puts ErrorPages outermost, inside RequestId" do
  c = Cybertrain::Config.new
  c.env = "production"
  c.log_level = :none
  c.static_files = false
  c.csrf = false
  c.secret_key_base = "production-secret"
  prod = Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/prod/#{name}" }, config: c)
  assert_equal ["Cybertrain::RequestId", "Cybertrain::ErrorPages", "Cybertrain::Stream::Endpoint", "Cybertrain::HealthCheck", "Cybertrain::MethodOverride", "Cybertrain::SessionStore",
                "Cybertrain::Router"], stack_names(prod)
  # Run it once too (spikes/NOTES.md rule 36). There is no public/404.html
  # under the framework root, so the Router's plain text stays.
  res = Cybertrain::Test::Client.new(prod).get("/nowhere")
  assert_response res, :not_found
  assert_equal "Not Found", res.body
end

# name: is the `spin build` target the dev rebuilder shells out with and the
# build/bin path. Application.new does not check it (a production boot never
# builds); Dev::Rebuilder.new applies Cybertrain::AppName.problem, the
# predicate `cybertrain build` applies to spin.toml's name (the refusals are
# tested in test/dev_error_page.rb).
def application_named(name)
  Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(n, a, o) { "/" }, name: name)
end

test "Application.new accepts any name; only the Rebuilder refuses one" do
  application_named("blog")
  application_named("my-app")
  application_named("it's")
  ["-x", "a/b", "..", ".", "a b", ""].each do |odd|
    application_named(odd)
    assert_raises("ArgumentError") { Cybertrain::Dev::Rebuilder.new("/apps/blog", odd) }
  end
  assert Cybertrain::Dev::Rebuilder.new("/apps/blog", "blog").command.include?("spin build 'blog' -- --incremental; }"), "an ordinary target still works"
end

# Two layers on a bad name: Application#serve (a development boot) prints
# `error: <Application.name_problem>` and exits 1 before it builds the
# Rebuilder, so a developer sees a boot failure line, not a backtrace; the
# Rebuilder still raises for direct callers (above). serve itself cannot be
# driven here (it would bind a socket and exit the test process), so this
# tests the text it prints: Application.name_problem, the one thing serve
# asks, with the same refusals as the Rebuilder.
test "Application.name_problem is the text a development boot prints for a bad name" do
  assert_equal "", Cybertrain::Application.name_problem("blog")
  assert_equal "", Cybertrain::Application.name_problem("my-app")
  assert_equal "application name \"-x\" cannot start with '-' (spin would read it as an option)",
               Cybertrain::Application.name_problem("-x")
  assert_equal "application name \"\" cannot be empty", Cybertrain::Application.name_problem("")
  assert_equal "application name \"a/b\" cannot contain '/'", Cybertrain::Application.name_problem("a/b")
  ["-x", "a/b", "..", ".", "a b", ""].each do |odd|
    refute Cybertrain::Application.name_problem(odd).empty?, "#{odd.inspect} should be reported"
    assert_raises("ArgumentError") { Cybertrain::Dev::Rebuilder.new("/apps/blog", odd) }
  end
end

test "production refuses to boot without embedded views" do
  c = Cybertrain::Config.new
  c.env = "production"
  c.secret_key_base = "production-secret"
  none = { "" => "" }
  none.delete("")
  assert Cybertrain::Application.embedded_views_missing?(c, none)
  some = { "pages/index.html.erb" => "<p>hi</p>\n" }
  refute Cybertrain::Application.embedded_views_missing?(c, some)
  # An environment of the application's own is held to the same.
  c.env = "staging"
  assert Cybertrain::Application.embedded_views_missing?(c, none)
  refute Cybertrain::Application.embedded_views_missing?(c, some)
  c.env = "development"
  refute Cybertrain::Application.embedded_views_missing?(c, none)
end

test "production and staging boot on the embedded table, development on app/views" do
  s = Cybertrain::Config.new
  s.env = "staging"
  s.database_path = ":memory:"
  s.secret_key_base = "staging-secret"
  s.log_level = :none
  table = { "pages/staging.html.erb" => "<p>embedded</p>\n" }
  staging = Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" }, views: table, config: s)
  staging.boot
  assert Cybertrain::Views.engine.exists?("pages/staging")
  refute Cybertrain::Views.engine.exists?("layouts/application")
  assert_includes stack_names(staging), "Cybertrain::ErrorPages"
  c = Cybertrain::Config.new
  c.env = "production"
  c.database_path = ":memory:"
  c.secret_key_base = "production-secret"
  c.log_level = :none
  some = { "pages/index.html.erb" => "<p>embedded</p>\n" }
  Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" }, views: some, config: c).boot
  assert Cybertrain::Views.engine.exists?("pages/index")
  refute Cybertrain::Views.engine.exists?("layouts/application")
  d = Cybertrain::Config.new
  d.env = "development"
  d.database_path = ":memory:"
  d.secret_key_base = "dev-secret"
  d.log_level = :none
  d.views_root = "test/fixtures/views"
  Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" }, views: some, config: d).boot
  assert Cybertrain::Views.engine.exists?("layouts/application")
  refute Cybertrain::Views.engine.exists?("pages/index")
  APP.boot # Views/logger are process-wide (spikes/NOTES.md rule 18); restore APP's own config for the tests below.
end

test "boot connects the database, configures views and resolves the secret" do
  assert Cybertrain::DB.connected?
  refute Cybertrain::Views.engine.nil?
  assert_equal "layouts/site", Cybertrain::Views.layout_name
  assert_equal :warn, Cybertrain.logger.level
  assert_equal 64, Cybertrain.config.secret_key_base.length
end

test "boot installs the locale settings" do
  c = Cybertrain.config
  # test environment: the defaults reach I18n, and missing keys are marked
  APP.boot
  assert_equal :en, I18n.default_locale
  assert_equal [:en], I18n.available_locales
  assert_equal "translation missing: en.no.such_key", I18n.t("no.such_key")

  c.i18n_default_locale = :ja
  c.i18n_available_locales = [:ja, :en]
  APP.boot
  assert_equal :ja, I18n.default_locale
  assert_equal [:ja, :en], I18n.available_locales
  assert_equal true, I18n.locale_available?("en")
  assert_equal false, I18n.locale_available?("fr")
  assert_equal :ja, I18n.locale
  assert_equal "translation missing: ja.no.such_key", I18n.t("no.such_key")

  c.i18n_raise_on_missing = true
  APP.boot
  assert_raises("I18n::MissingTranslationData") { I18n.t("no.such_key") }

  # production does not mark a missing key; it answers the humanised segment
  c.i18n_raise_on_missing = false
  prod = Cybertrain::Config.new
  prod.env = "production"
  prod.database_path = ":memory:"
  prod.secret_key_base = "production-secret"
  prod.log_level = :none
  prod.i18n_default_locale = :ja
  prod.i18n_available_locales = [:ja]
  some = { "pages/index.html.erb" => "<p>embedded</p>\n" }
  Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" }, views: some, config: prod).boot
  assert_equal "Such key", I18n.t("no.such_key")
  assert_equal [:ja], I18n.available_locales

  c.i18n_default_locale = :en
  c.i18n_available_locales = []
  APP.boot
  assert_equal :en, I18n.default_locale
  assert_equal [:en], I18n.available_locales
  assert_equal "translation missing: en.no.such_key", I18n.t("no.such_key")
end

# Boots APP with config.time_zone set to name for the block, then puts
# the name back and boots again, also when an assertion in it fails
# (spikes/NOTES.md rule 103's save-yield-ensure in a module function).
module BootZone
  def self.during(name)
    c = Cybertrain.config
    saved = c.time_zone
    c.time_zone = name
    APP.boot
    _value = yield
    nil
  ensure
    Cybertrain.config.time_zone = saved
    APP.boot
  end
end

test "boot installs the zone" do
  c = Cybertrain.config
  assert_equal "UTC", Time.zone.zone_name
  BootZone.during("Asia/Tokyo") do
    assert_equal "Asia/Tokyo", Time.zone.zone_name
    assert_equal "Asia/Tokyo", Cybertrain::Clock.zone.zone_name
    # Boundaries and Date.current follow it: midnight of 12 November in Tokyo.
    assert_equal Time.utc(2026, 11, 11, 15), Time.utc(2026, 11, 11, 20).beginning_of_day
    travel_to(Time.utc(2026, 11, 11, 20)) { assert_equal Date.new(2026, 11, 12), Date.current }
  end
  assert_equal "UTC", Time.zone.zone_name
  # A name the system zoneinfo does not have is what boot stops on.
  stopped = Cybertrain::Config.new
  stopped.time_zone = "Mars/Base"
  assert_equal "time_zone \"Mars/Base\" is not a known time zone", stopped.validation_error
  assert_equal "UTC", c.time_zone
end

test "a GET renders a template inside the layout" do
  res = CLIENT.get("/")
  assert_response res, :ok
  assert_includes res.body, "<title>Site</title>"
  assert_includes res.body, "<h1>Home</h1>"
  assert_equal 64, page_token(res.body).length
end

test "a POST without the CSRF token is forbidden" do
  assert_response CLIENT.post("/notes", { "title" => "x" }), :forbidden
end

test "a POST with the token from the page passes" do
  token = page_token(CLIENT.get("/").body)
  res = CLIENT.post("/notes", { "title" => "hello", "authenticity_token" => token })
  assert_response res, :created
  assert_equal "created hello", res.body
end

test "a POST under csrf_exempt_prefixes passes without a token; the rest of the app is still checked" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.csrf_exempt_prefixes = ["/api/"]
  c.allowed_hosts << "www.example.com" # Test::Client's explicit test hostname.
  c.secret_key_base = "api-secret"
  api_app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: c)
  client = Cybertrain::Test::Client.new(api_app)
  res = client.request("POST", "/api/notes?title=gz", "{}", { "content-type" => "application/json" })
  assert_response res, :created
  assert_equal "created gz", res.body
  assert_response client.post("/notes", { "title" => "x" }), :forbidden
  assert_response CLIENT.request("POST", "/api/notes", "{}", { "content-type" => "application/json" }), :forbidden
end

test "a gzip body under the exempt prefix is inflated by the installed inflater; over its ceiling it is a 400" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.csrf_exempt_prefixes = ["/api/"]
  c.allowed_hosts << "www.example.com" # Test::Client's explicit test hostname.
  c.secret_key_base = "api-secret"
  api_app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: c)
  client = Cybertrain::Test::Client.new(api_app)
  small = Zlib.gzip("a" * 100)
  # Not application/json: the Router would parse a JSON body into params
  # (JsonBody), and these bytes are not JSON.
  res = client.request("POST", "/api/upload", small, { "content-type" => "application/octet-stream", "content-encoding" => "gzip" })
  assert_response res, :created
  assert_equal "got 100 bytes", res.body
  big = Zlib.gzip("a" * 101)
  res = client.request("POST", "/api/upload", big, { "content-type" => "application/octet-stream", "content-encoding" => "gzip" })
  assert_response res, :bad_request
  assert_includes res.body, "inflates to more than 100 bytes"
  res = client.request("POST", "/api/upload", "not gzip at all, but long enough to try", { "content-encoding" => "gzip" })
  assert_response res, :bad_request
  assert_includes res.body, "not gzip data"
end

test "a _method=delete POST reaches the DELETE route" do
  token = page_token(CLIENT.get("/").body)
  res = CLIENT.post("/notes/7", { "_method" => "delete", "authenticity_token" => token })
  assert_response res, :ok
  assert_equal "destroyed 7", res.body
end

test "the session cookie round trips" do
  client = Cybertrain::Test::Client.new(APP)
  assert_equal "visits=1", client.get("/visit").body
  assert client.cookies.key?("_cybertrain_session")
  assert_equal "visits=2", client.get("/visit").body
  assert_equal "visits=3", client.get("/visit").body
  assert_equal "visits=1", Cybertrain::Test::Client.new(APP).get("/visit").body
end

test "a static file is served from the public root" do
  res = CLIENT.get("/robots.txt")
  assert_response res, :ok
  assert_equal "User-agent: *\n", res.body
  assert_response CLIENT.get("/missing.txt"), :not_found
end

ROUTE_NAMES = []

# A url_resolver returned from a method (the shape Gen::Routes-backed apps
# should pass until the keyword-lambda issue above is fixed) reaches the
# templates' path helpers with its arguments intact.
def notes_resolver
  lambda do |name, args, options|
    ROUTE_NAMES << name
    case name
    when "notes_path" then "/notes"
    else "/unknown/#{name}"
    end
  end
end

test "path helpers in templates call the url_resolver" do
  app = Cybertrain::Application.new(router: router, url_resolver: notes_resolver).boot
  res = Cybertrain::Test::Client.new(app).get("/links")
  assert_response res, :ok
  assert_includes res.body, "<a href=\"/notes\">Notes</a>"
  assert_equal ["notes_path"], ROUTE_NAMES
end

# The exact shape the Application usage comment documents: a
# Gen::Routes-style module whose url_resolver is a method-returned lambda.
module FakeGenRoutes
  NAMES = []

  def self.path_for(name, args, options = {})
    NAMES << name
    name == "notes_path" ? "/gen/notes" : "/gen/unknown"
  end

  def self.url_resolver = ->(name, args, options) { path_for(name, args, options) }
end

test "a method-returned Gen::Routes-style url_resolver keeps its route names" do
  app = Cybertrain::Application.new(router: router, url_resolver: FakeGenRoutes.url_resolver).boot
  res = Cybertrain::Test::Client.new(app).get("/links")
  assert_response res, :ok
  assert_includes res.body, "<a href=\"/gen/notes\">Notes</a>"
  assert_equal ["notes_path"], FakeGenRoutes::NAMES
end

test "max_body_bytes reaches the server: a longer Content-Length is 413 before the body is read" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.max_body_bytes = 16
  c.secret_key_base = "small-secret"
  small_app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: c)
  server = small_app.server
  server.start
  sock = TCPSocket.new("127.0.0.1", server.port)
  sock.write("POST /api/notes HTTP/1.1\r\nHost: localhost\r\nContent-Length: 17\r\nConnection: close\r\n\r\n")
  raw = +""
  while true
    break if sock.wait_readable(5).nil?
    begin
      raw << sock.readpartial(4096)
    rescue EOFError
      break
    end
  end
  sock.close
  server.stop
  assert_includes raw, "HTTP/1.1 413"
end

# The status line a request answers whose head announces `length` bytes and
# whose body, when the server asks for it by reading on, is `body`.
def limited_status(port, target, length, body)
  sock = TCPSocket.new("127.0.0.1", port)
  sock.write("POST #{target} HTTP/1.1\r\nHost: localhost\r\nContent-Length: #{length}\r\nConnection: close\r\n\r\n#{body}")
  raw = +""
  while true
    break if sock.wait_readable(5).nil?
    begin
      raw << sock.readpartial(4096)
    rescue EOFError
      break
    end
  end
  sock.close
  raw.split("\r\n")[0].to_s
end

test "body_limits reaches the server: every spelling the router takes to a route has that route's limit" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.csrf = false
  c.max_body_bytes = 16
  c.body_limits = { "/api/notes" => 4, "/api/upload/" => 32 }
  c.secret_key_base = "small-secret"
  limited_app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: c)
  server = limited_app.server
  server.start
  port = server.port
  ["/api/notes", "/api/notes/", "//api//notes", "/%61pi/note%73", "/api/notes.json", "/api/notes?title=x"].each do |target|
    # within the limit the router does take it to the route ...
    assert_equal "HTTP/1.1 201 Created", limited_status(port, target, 4, "abcd")
    # ... and past it the body is not read
    assert_equal "HTTP/1.1 413 Content Too Large", limited_status(port, target, 5, "")
  end
  # read as /api/notes too, though this router has no route that does
  assert_equal "HTTP/1.1 413 Content Too Large", limited_status(port, "/api%2Fnotes", 5, "")
  # what the router does not take there has max_body_bytes
  ["/api/notesy", "/./api/notes", "http://localhost/api/notes"].each do |target|
    assert_equal "HTTP/1.1 404 Not Found", limited_status(port, target, 16, "a" * 16)
    assert_equal "HTTP/1.1 413 Content Too Large", limited_status(port, target, 17, "")
  end
  # a limit above max_body_bytes
  assert_equal "HTTP/1.1 201 Created", limited_status(port, "/api/upload", 32, "a" * 32)
  assert_equal "HTTP/1.1 413 Content Too Large", limited_status(port, "/api/upload", 33, "")
  # an extension does not carry it along (test/body_limits_routes.rb)
  assert_equal "HTTP/1.1 413 Content Too Large", limited_status(port, "/api/upload.json", 17, "")
  server.stop
end

test "max_connections reaches the server: a connection past it is 503" do
  c = Cybertrain::Config.new
  c.log_level = :none
  c.max_connections = 1
  c.secret_key_base = "small-secret"
  capped_app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: c)
  # The server takes the logger it is built with: the cap's warning goes
  # to the sink, not the snapshot.
  saved = Cybertrain.logger
  sink = StringIO.new
  Cybertrain.logger = Cybertrain::Logger.new(sink)
  server = capped_app.server
  Cybertrain.logger = saved
  server.start
  held = TCPSocket.new("127.0.0.1", server.port)
  tries = 0
  while server.open_connections < 1 && tries < 200
    sleep 0.01
    tries += 1
  end
  sock = TCPSocket.new("127.0.0.1", server.port)
  raw = +""
  while true
    break if sock.wait_readable(5).nil?
    begin
      raw << sock.readpartial(4096)
    rescue EOFError, Errno::ECONNRESET
      break
    end
  end
  sock.close
  held.close
  server.stop
  assert_includes raw, "HTTP/1.1 503"
  assert_logged sink.string, "WARN", "max_connections (1) reached"
end

# The stack is built only to look at the Server's settings: no boot, no bind.
def reuse_port_app(env)
  c = Cybertrain::Config.new
  c.env = env
  c.reuse_port = true
  c.secret_key_base = "reuse-port-secret"
  Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" }, config: c)
end

test "reuse_port reaches the server outside development" do
  assert reuse_port_app("production").server.reuse_port
  assert reuse_port_app("test").server.reuse_port
end

test "development warns once and ignores reuse_port" do
  saved = Cybertrain.logger
  sink = StringIO.new
  Cybertrain.logger = Cybertrain::Logger.new(sink)
  app = reuse_port_app("development")
  first = app.server
  app.server
  Cybertrain.logger = saved
  refute first.reuse_port
  assert_logged sink.string, "WARN", "reuse_port is ignored in development"
  assert_equal 1, sink.string.split("reuse_port is ignored").size - 1
end

test "every request starts at the default locale, also one no controller action answers" do
  I18n.available_locales = [:en, :ja]
  # What a previous request on this thread (a keep-alive connection) left.
  I18n.locale = :ja
  assert_equal "en can't be blank", CLIENT.get("/locale").body
  assert_equal :en, I18n.locale
  # The server's entry, ContextHandler (around the stack, not through
  # Application#call), clears it the same way.
  I18n.locale = :ja
  handler = Cybertrain::ContextHandler.new(APP.stack)
  res = handler.call(Cybertrain::Request.new("GET", "/locale", { "host" => "www.example.com" }, ""))
  assert_equal "en can't be blank", res.body
  assert_equal :en, I18n.locale
  I18n.available_locales = [:en]
end

test "the server listens on the configured host and port" do
  server = APP.server
  assert_equal "127.0.0.1", server.host
  server.start
  sock = TCPSocket.new("127.0.0.1", server.port)
  sock.write("GET /robots.txt HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
  raw = +""
  while true
    break if sock.wait_readable(5).nil?
    begin
      raw << sock.readpartial(4096)
    rescue EOFError
      break
    end
  end
  sock.close
  server.stop
  assert_includes raw, "HTTP/1.1 200 OK"
  assert_includes raw, "User-agent: *"
end

# The length field of the frame header at the start of `buf`.
def h2c_length(buf)
  (buf.getbyte(0) << 16) | (buf.getbyte(1) << 8) | buf.getbyte(2)
end

# An Application with its own Config, http2 as given, for the server tests
# that need one of their own (APP's server is started once, below).
def h2c_app(http2, router)
  c = Cybertrain::Config.new
  c.log_level = :none
  c.http2 = http2
  c.secret_key_base = "small-secret"
  Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: c)
end

# GET `path` over HTTP/2 with prior knowledge (the preface, an empty
# SETTINGS, one HEADERS on stream 1) and what stream 1 got: its header
# fields as "name: value" lines, ":status" first, then a blank line and the
# body; "" when nothing ended the stream within 5 s. SETTINGS are
# acknowledged and the rest of stream 0 is skipped.
def h2c_get(port, path)
  h2 = SpinelHttp::Http2Session
  sock = TCPSocket.new("127.0.0.1", port)
  block = SpinelHttp::HpackEncoder.new.hpack_encode([":method", "GET", ":scheme", "http", ":path", path, ":authority", "localhost"])
  sock.write(h2::PREFACE + h2.frame(h2::SETTINGS, 0, 0, "") + h2.frame(h2::HEADERS, 5, 1, block))
  decoder = SpinelHttp::HpackDecoder.new(4096)
  buf = +""
  head = +""
  body = +""
  done = false
  until done
    while buf.bytesize < 9 || buf.bytesize < 9 + h2c_length(buf)
      if sock.wait_readable(5).nil?
        sock.close
        return ""
      end
      begin
        buf << sock.readpartial(65_536)
      rescue EOFError, Errno::ECONNRESET
        sock.close
        return ""
      end
    end
    len = h2c_length(buf)
    type = buf.getbyte(3)
    flags = buf.getbyte(4)
    stream = h2.u31(buf, 5)
    payload = buf.byteslice(9, len)
    buf = buf.byteslice(9 + len, buf.bytesize - 9 - len)
    if stream == 0
      sock.write(h2.frame(h2::SETTINGS, 1, 0, "")) if type == h2::SETTINGS && (flags & 1) == 0
      next
    end
    if type == h2::HEADERS
      fields = decoder.hpack_decode(payload, 1_000_000)
      i = 0
      while i < fields.size
        head << fields[i] << ": " << fields[i + 1] << "\n"
        i += 2
      end
    elsif type == h2::DATA
      body << payload
    end
    done = (flags & 1) != 0 || type == h2::RST_STREAM
  end
  sock.close
  "#{head}\n#{body}"
end

test "http2 reaches the server: a request over HTTP/2 goes through the stack" do
  server = h2c_app(true, router).server
  server.start
  got = h2c_get(server.port, "/locale")
  server.stop
  assert got.start_with?(":status: 200\n"), got
  assert got.end_with?("\n\nen can't be blank"), got
  refute got.include?("connection: "), got
end

test "http2 = false reaches the server: the HTTP/2 preface is answered 400" do
  server = h2c_app(false, router).server
  server.start
  sock = TCPSocket.new("127.0.0.1", server.port)
  sock.write(SpinelHttp::Http2Session::PREFACE)
  raw = +""
  while true
    break if sock.wait_readable(5).nil?
    begin
      raw << sock.readpartial(4096)
    rescue EOFError, Errno::ECONNRESET
      break
    end
  end
  sock.close
  server.stop
  assert_includes raw, "HTTP/1.1 400"
end

Cybertrain::Test.run!
