require "tmpdir"
require "stringio"
require "cybertrain/core"
require "cybertrain/test"
require "cybertrain/test/client"
require_relative "support/file_tree"

# The core alone (`require "cybertrain/core"`, docs/design.md D85):
# it compiles without jobs, the scheduler, the lease, cron, the jobs page,
# the worker role, Turbo Streams, the feeds, the mailer, the cache or rate
# limiting; an application built on it boots in-process and serves a page
# and `/up` (no worker or feed staleness to report, no stream endpoint);
# `worker`, `jobs` and `feeds` say which require they need instead of
# "Unknown command", and `help` lists none of them; a stream helper in a
# template is an undefined helper. No feature is registered. Runs from a fresh
# temp directory (boot may write tmp/secret_key there). It links SQLite
# through FFI, so its snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
#
# A boot that is refused exits 1 (fail_boot), so the telemetry DSN case and
# the case of a subsystem that refuses the routes run this program again as a
# child (as test/boot_encryption.rb does) and read its stdout and exit status.
CHILD_FLAG = "CYBERTRAIN_FEATURES_CORE_CHILD"

# Refuses an application whose agent_path is a route's, as the package
# cybertrain-agent does. Only the child registers it.
class FeaturesCoreRoutesFeature < Cybertrain::Feature
  def feature_name
    "routes_test"
  end

  def feature_route_problem(router, config)
    router.routes.any? { |route| route.path_pattern == config.agent_path } ? "agent_path is a route's" : ""
  end
end

if ENV[CHILD_FLAG] == "1"
  conf = Cybertrain::Config.new
  conf.database_path = ":memory:"
  conf.secret_key_base = "features-core-secret"
  conf.log_level = :none
  conf.telemetry_dsn = ENV["CT_TEST_DSN"].to_s
  conf.agent_path = "/mcp"
  Cybertrain::Features.register_feature(FeaturesCoreRoutesFeature.new)
  child_router = Cybertrain::Router.new
  child_router.get(ENV["CT_TEST_ROUTE"].to_s) { |ctx| ctx.response.body = "" }
  Cybertrain::Application.new(router: child_router, url_resolver: ->(name, args, options) { "/" }, name: "shop",
                              config: conf).boot
  puts "booted"
  exit(0)
end

# Read before the chdir below: the child is this program, run again.
PROGRAM = File.expand_path($0)
ROOT_DIR = File.expand_path("..", __dir__)
TMP = Dir.mktmpdir("cybertrain-features-core")
Dir.chdir(TMP)
Dir.mkdir("public")

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

class FeaturesCorePagesController < Cybertrain::Controller
  def controller_path = "pages"
  def index
    render plain: "home"
  end
end

def build_config
  c = Cybertrain::Config.new
  c.env = "test"
  c.database_path = ":memory:"
  c.pool_size = 1
  c.public_root = "public"
  c.secret_key_base = "features-core-secret"
  c.log_level = :info
  c
end

ROUTER = Cybertrain::Router.new
ROUTER.get("/", "root") { |ctx| FeaturesCorePagesController.new(ctx).process(:index) { |c| c.index } }

APP = Cybertrain::Application.new(router: ROUTER, url_resolver: ->(name, args, options) { "/" }, config: build_config)
APP.boot
CLIENT = Cybertrain::Test::Client.new(APP)

def run(argv)
  Cybertrain::Main.run("blog", argv, router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" }, views: Cybertrain::Application.no_views)
end

test "no feature is registered, and none runs periodic work" do
  refute Cybertrain::Features.feature_loaded?("jobs")
  refute Cybertrain::Features.feature_loaded?("streams")
  refute Cybertrain::Features.feature_loaded?("feeds")
  assert_equal 0, Cybertrain::Features.feature_count
  refute Cybertrain::Features.periodic_scheduler?
end

test "an application on the core boots and serves a page" do
  res = CLIENT.get("/")
  assert_equal 200, res.status
  assert_equal "home", res.body
end

test "/up answers ok: with no jobs there is no worker to be stale" do
  res = CLIENT.get("/up")
  assert_equal 200, res.status
  assert_equal "ok", res.body
end

test "the stack has no stream endpoint: its path goes to the router" do
  names = Array.new(0) { "" }
  node = APP.stack
  until node.nil?
    names << node.class.name
    node = node.app
  end
  assert_nil names.join(",").index("Stream")
  assert_equal 404, CLIENT.get("/cybertrain/stream?s=x").status
end

test "a stream helper in a template is an undefined helper" do
  template = Cybertrain::Template::Template.parse("<%= turbo_stream_from \"alerts\" %>", "pages/inline")
  env = { "__template_dir" => [nil, 0, 0.0, "", true][3] }
  env["__template_dir"] = "pages"
  msg = ""
  begin
    Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
  rescue StandardError => e
    msg = e.message
  end
  assert_equal "pages/inline:1: undefined helper 'turbo_stream_from'", msg
end

test "worker says which require it needs and exits 1" do
  assert_equal 1, run(["worker"])
end

test "jobs says which require it needs and exits 1" do
  assert_equal 1, run(["jobs", "list"])
end

test "feeds says which require it needs and exits 1" do
  assert_equal 1, run(["feeds"])
  assert_equal 1, run(["feeds", "status"])
end

test "help lists neither worker, jobs nor feeds" do
  assert_equal 0, run(["help"])
  usage = Cybertrain::Main.usage("blog")
  assert_nil usage.index("./blog worker")
  assert_nil usage.index("./blog jobs")
  assert_nil usage.index("./blog feeds")
  assert_includes usage, "./blog migrate"
end

test "an unknown word is still unknown" do
  assert_equal 1, run(["nosuch"])
end

# Runs this program as the child above with `dsn` assigned and `route`
# drawn; [exit status, stdout]. The child's own working directory is this one (TMP).
def boot_child(dsn, route = "/")
  out_path = File.join(TMP, "child-stdout.log")
  ENV[CHILD_FLAG] = "1"
  ENV["CT_TEST_DSN"] = dsn
  ENV["CT_TEST_ROUTE"] = route
  pid = 0
  if RUBY_ENGINE == "ruby"
    pid = Process.spawn("ruby", "-I", ROOT_DIR, PROGRAM, out: out_path)
  else
    pid = Process.spawn(PROGRAM, out: out_path)
  end
  ENV.delete(CHILD_FLAG)
  ENV.delete("CT_TEST_DSN")
  ENV.delete("CT_TEST_ROUTE")
  status = Process.waitpid2(pid)[1].exitstatus.to_i
  text = File.read(out_path)
  File.delete(out_path)
  [status.to_s, text]
end

test "the core links no error sender" do
  assert_equal "", Cybertrain.error.sender.sender_name
  refute Cybertrain.error.sender.sends?
end

test "a telemetry DSN without the sender's line refuses boot, naming the line" do
  message = "error: CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: " \
            "add require \"cybertrain/telemetry\" to bin/shop.rb\n"
  assert_equal ["1", message], boot_child("https://k@h/1")
  assert_equal ["0", "booted\n"], boot_child("")
end

test "a subsystem that refuses the routes refuses boot" do
  assert_equal ["1", "error: agent_path is a route's\n"], boot_child("", "/mcp")
end

Cybertrain::Test.run!
