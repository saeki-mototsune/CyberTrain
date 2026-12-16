# The built-in health check (Config#health_path, Cybertrain::HealthCheck,
# issue #76) through a booted Application and Cybertrain::Test::Client:
# 200 ok with no-store and no cookie, before a public/ file of the same
# name and before a login before_action; 503 "database unavailable" when
# the pool is closed or gone; 503 "worker stale" when the running
# Scheduler's last tick is old; the application's Config#health_checks
# (issue #293); off when health_path is "". Every
# middleware the program requires is exercised (spikes/NOTES.md rule 36).
#
# It links SQLite through FFI, so it cannot run under CRuby: its snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23).
require "stringio"
require "cybertrain"
require "cybertrain/application"
require "cybertrain/test"
require "cybertrain/test/client"
require_relative "support/file_tree"

ROOT = "tmp/health_test"

FileTree.remove(ROOT)
Dir.mkdir("tmp") unless Dir.exist?("tmp")
Dir.mkdir(ROOT)
Dir.mkdir("#{ROOT}/public")
# A static file at the health path's name: the check answers first.
File.write("#{ROOT}/public/up", "static file\n")
at_exit { FileTree.remove(ROOT) }

ENV.delete("CYBERTRAIN_HEALTH_PATH")
ENV["CYBERTRAIN_ENV"] = "test"

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

# The feeds this binary registers, as the WebSocket service lists them in
# an application (this program does not link the WebSocket client): only
# rows of these names count in the feed check.
FEED_NAMES = ["trades"]

class ListedFeeds < Cybertrain::Background::Service
  def service_name
    "listed feeds"
  end

  def service_feed_names
    FEED_NAMES
  end
end

Cybertrain::Background.register(ListedFeeds.new)

# What the login filter saw, read back by the tests (a constant: NOTES
# rule 64).
TRAIL = Array.new(0) { "" }

class HealthApplicationController < Cybertrain::Controller
  # The filter generated authentication puts here: everything redirects to
  # the sign-in page.
  before_action { |c| c.require_login }

  def require_login
    TRAIL << request.path
    redirect_to "/login"
  end
end

class HealthPagesController < HealthApplicationController
  def controller_path = "pages"
  def index
    render plain: "home"
  end
end

def build_config(health_path)
  c = Cybertrain::Config.new
  c.env = "test"
  c.database_path = ":memory:"
  c.pool_size = 1
  c.public_root = "#{ROOT}/public"
  c.secret_key_base = "health-test-secret"
  c.log_level = :info
  c.health_path = health_path
  # Assigned, as config/app.rb does to keep forgery protection on in the
  # test environment, where boot turns it off otherwise (docs/design.md D133).
  c.csrf = true
  c
end

ROUTER = Cybertrain::Router.new
ROUTER.get("/", "root") { |ctx| HealthPagesController.new(ctx).process(:index) { |c| c.index } }
# A route on the health path too: the check answers before the router.
ROUTER.get("/up", "up") { |ctx| HealthPagesController.new(ctx).process(:index) { |c| c.index } }

def build_app(config)
  Cybertrain::Application.new(router: ROUTER, url_resolver: ->(name, args, options) { "/" }, config: config)
end

APP = build_app(build_config("/up"))
APP.boot
CLIENT = Cybertrain::Test::Client.new(APP)

def stack_names(app)
  names = Array.new(0) { "" }
  node = app.stack
  until node.nil?
    names << node.class.name
    node = node.app
  end
  names
end

def trail_text
  TRAIL.join(",")
end

test "the check sits inside RequestLogger and before Static" do
  # Before any poll the unreadable-table flag is a false, not a nil (NOTES
  # rule 7's typed initial value).
  assert_equal false, Cybertrain::HealthCheck.feed_read_warned?
  assert_equal ["Cybertrain::RequestId", "Cybertrain::RequestLogger", "Cybertrain::Stream::Endpoint", "Cybertrain::HealthCheck", "Cybertrain::Static", "Cybertrain::MethodOverride",
                "Cybertrain::SessionStore", "Cybertrain::CsrfProtection", "Cybertrain::Router"], stack_names(APP)
end

test "GET /up answers 200 ok, text/plain, no-store, without a cookie or the login filter" do
  res = CLIENT.get("/up")
  assert_equal 200, res.status
  assert_equal "ok", res.body
  assert_equal "text/plain; charset=utf-8", res.header("Content-Type").to_s
  assert_equal "no-store", res.header("Cache-Control").to_s
  assert res.cookies.empty?
  assert_equal "", trail_text
end

test "the login filter does run for every other page" do
  res = CLIENT.get("/")
  assert_equal 302, res.status
  assert_equal "/login", res.header("Location").to_s
  assert_equal "/", trail_text
end

test "HEAD /up answers too; a query string does not matter; other paths and methods pass" do
  assert_equal 200, CLIENT.request("HEAD", "/up").status
  assert_equal "ok", CLIENT.get("/up?probe=1").body
  assert_equal 404, CLIENT.get("/up/more").status
  assert_equal 404, CLIENT.get("/upx").status
  assert_equal 403, CLIENT.post("/up").status
end

def lines_in(text)
  n = 0
  at = text.index("\n")
  until at.nil?
    n += 1
    at = text.index("\n", at + 1)
  end
  n
end

test "each poll is the normal two request log lines" do
  before = LOG.string.size
  CLIENT.get("/up")
  logged = LOG.string
  poll = logged[before, logged.size - before].to_s
  assert_includes poll, "Started GET \"/up\" for"
  assert_includes poll, "Completed 200 in"
  assert_equal 2, lines_in(poll)
end

test "503 database unavailable once the pool is closed or gone" do
  Cybertrain::DB.pool.close_all
  closed = CLIENT.get("/up")
  Cybertrain::DB.disconnect
  gone = CLIENT.get("/up")
  Cybertrain::DB.connect(":memory:", size: 1)
  back = CLIENT.get("/up")
  assert_equal 503, closed.status
  assert_equal "database unavailable", closed.body
  assert_equal "no-store", closed.header("Cache-Control").to_s
  assert_equal 503, gone.status
  assert_equal "database unavailable", gone.body
  assert_equal 200, back.status
end

test "health_path \"\" turns the check off: the rest of the stack answers /up" do
  off = build_app(build_config(""))
  assert_equal ["Cybertrain::RequestId", "Cybertrain::RequestLogger", "Cybertrain::Stream::Endpoint", "Cybertrain::Static", "Cybertrain::MethodOverride",
                "Cybertrain::SessionStore", "Cybertrain::CsrfProtection", "Cybertrain::Router"], stack_names(off)
  res = Cybertrain::Test::Client.new(off).get("/up")
  assert_equal 200, res.status
  assert_equal "static file\n", res.body
end

test "another path, from CYBERTRAIN_HEALTH_PATH; an empty variable turns it off" do
  ENV["CYBERTRAIN_HEALTH_PATH"] = "/healthz"
  moved = Cybertrain::Config.new
  ENV["CYBERTRAIN_HEALTH_PATH"] = ""
  disabled = Cybertrain::Config.new
  ENV.delete("CYBERTRAIN_HEALTH_PATH")
  assert_equal "/healthz", moved.health_path
  assert_equal "", disabled.health_path
  assert_equal "/up", Cybertrain::Config.new.health_path
  assert_equal 300, moved.health_worker_stale
end

test "boot refuses a path without a leading slash and a stale limit below 1" do
  c = build_config("up")
  assert_includes c.health_error, "health_path must start with"
  c.health_path = ""
  assert_equal "", c.health_error
  c.health_path = "/up"
  assert_equal "", c.health_error
  c.health_worker_stale = 0
  assert_includes c.health_error, "health_worker_stale must be at least 1"
end

test "not stale while the scheduler is not running, whatever its last tick" do
  Cybertrain::Scheduler.run_due(1000)
  refute Cybertrain::Scheduler.running?
  assert_equal "ok", CLIENT.get("/up").body
end

def plant_feed(name, started_ago, activity_ago, updated_ago)
  now = Time.now.to_i
  activity = activity_ago < 0 ? 0 : now - activity_ago
  Cybertrain::WebSocket::FeedTable.upsert_feed(name, "host:1", true, now - started_ago, activity, 0, now - updated_ago)
end

def clear_feeds
  Cybertrain::WebSocket::FeedTable.ensure_installed
  Cybertrain::DB.with { |c| c.execute("DELETE FROM cybertrain_feeds") }
  nil
end

test "a fresh feed row gives 200; no rows gives 200" do
  clear_feeds
  assert_equal "ok", CLIENT.get("/up").body
  plant_feed("trades", 1000, 5, 5)
  assert_equal "ok", CLIENT.get("/up").body
end

test "a stale publisher row gives 503 feed stale" do
  clear_feeds
  plant_feed("trades", 1000, 5, 200)
  res = CLIENT.get("/up")
  assert_equal 503, res.status
  assert_equal "feed stale", res.body
end

test "a silent feed under a fresh publisher gives 503" do
  clear_feeds
  plant_feed("trades", 1000, 200, 5)
  assert_equal "feed stale", CLIENT.get("/up").body
end

test "a never-active feed past the threshold (NULL last_activity_at, old started_at) gives 503" do
  clear_feeds
  plant_feed("trades", 200, -1, 5)
  assert_equal "feed stale", CLIENT.get("/up").body
  clear_feeds
  plant_feed("trades", 100, -1, 5)
  assert_equal "ok", CLIENT.get("/up").body
end

test "a stale row of a feed no subscription registers (renamed or removed) does not count" do
  clear_feeds
  plant_feed("gone", 1000, 500, 500)
  assert_equal "ok", CLIENT.get("/up").body
  plant_feed("trades", 1000, 500, 500)
  assert_equal "feed stale", CLIENT.get("/up").body
  clear_feeds
end

test "health_feeds false gives 200 with a stale row; CYBERTRAIN_HEALTH_FEEDS=0 sets it" do
  clear_feeds
  plant_feed("trades", 1000, 500, 500)
  c = build_config("/up")
  c.health_feeds = false
  off = Cybertrain::Test::Client.new(build_app(c))
  assert_equal "ok", off.get("/up").body
  assert_equal "feed stale", CLIENT.get("/up").body
  ENV["CYBERTRAIN_HEALTH_FEEDS"] = "0"
  disabled = Cybertrain::Config.new
  ENV.delete("CYBERTRAIN_HEALTH_FEEDS")
  assert_equal false, disabled.health_feeds
  assert_equal true, Cybertrain::Config.new.health_feeds
  assert_equal 180, Cybertrain::Config.new.health_feed_stale
  clear_feeds
end

test "an unreadable status table fails open: 200, one WARN line until it reads again" do
  clear_feeds
  Cybertrain::DB.with { |c| c.execute("DROP TABLE cybertrain_feeds") }
  before = LOG.string.size
  assert_equal 200, CLIENT.get("/up").status
  assert_equal 200, CLIENT.get("/up").status
  logged = LOG.string
  text = logged[before, logged.size - before].to_s
  assert_includes text, "health: the feed status table cannot be read"
  assert_equal 1, text.scan("the feed status table cannot be read").size
  Cybertrain::WebSocket::FeedTable.install!
  plant_feed("trades", 1000, 500, 500)
  assert_equal "feed stale", CLIENT.get("/up").body
  clear_feeds
end

test "boot refuses a health_feed_stale below 1" do
  c = build_config("/up")
  c.health_feed_stale = 0
  assert_includes c.health_error, "health_feed_stale must be at least 1"
end

# The application's own checks (Config#health_checks, issue #293). What
# they answer and how often they ran is module state (NOTES rule 64).
module AppHealth
  @problem = ""
  @calls = 0

  def self.problem = @problem

  def self.problem=(text)
    @problem = text
  end

  def self.calls = @calls

  def self.check
    @calls += 1
    @problem
  end

  def self.raising
    @calls += 1
    raise ArgumentError, "redis://user:secret@cache:6379 refused"
  end

  def self.slow
    @calls += 1
    sleep 1
    "too late"
  end
end

def checked_client(kind, timeout)
  c = build_config("/up")
  c.health_check_timeout = timeout
  c.health_checks << -> { "" }
  if kind == "raising"
    c.health_checks << -> { AppHealth.raising }
  elsif kind == "slow"
    c.health_checks << -> { AppHealth.slow }
  else
    c.health_checks << -> { AppHealth.check }
  end
  Cybertrain::Test::Client.new(build_app(c))
end

test "health_checks: \"\" keeps 200 ok, a String is the 503's body" do
  client = checked_client("check", 0.5)
  AppHealth.problem = ""
  assert_equal "ok", client.get("/up").body
  AppHealth.problem = "redis unreachable"
  res = client.get("/up")
  assert_equal 503, res.status
  assert_equal "redis unreachable", res.body
  assert_equal "text/plain; charset=utf-8", res.header("Content-Type").to_s
  assert_equal "no-store", res.header("Cache-Control").to_s
  assert_equal 2, AppHealth.calls
  AppHealth.problem = ""
  assert_equal 200, client.get("/up").status
end

test "health_checks run after the built-in checks: a database down answers first" do
  client = checked_client("check", 0.5)
  AppHealth.problem = "redis unreachable"
  before = AppHealth.calls
  Cybertrain::DB.pool.close_all
  down = client.get("/up")
  Cybertrain::DB.connect(":memory:", size: 1)
  assert_equal "database unavailable", down.body
  assert_equal before, AppHealth.calls
  assert_equal "redis unreachable", client.get("/up").body
  AppHealth.problem = ""
end

test "a check that raises answers 503 health check raised, without its message" do
  client = checked_client("raising", 0.5)
  res = client.get("/up")
  assert_equal 503, res.status
  assert_equal "health check raised", res.body
  refute res.body.include?("secret")
  assert_equal 200, CLIENT.get("/up").status
  assert_equal "health check raised", client.get("/up").body
end

test "a check past health_check_timeout answers 503 health check timed out" do
  client = checked_client("slow", 0.1)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  res = client.get("/up")
  waited = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  assert_equal 503, res.status
  assert_equal "health check timed out", res.body
  assert waited < 0.9
end

test "at most MAX_RUNNING_CHECKS checks run at once; a poll past that starts none" do
  client = checked_client("slow", 0.05)
  # The slow check of the test before may still be running.
  sleep 1.1
  assert_equal 0, Cybertrain::HealthCheck.running_checks
  limit = Cybertrain::HealthCheck::MAX_RUNNING_CHECKS
  i = 0
  while i < limit
    assert_equal "health check timed out", client.get("/up").body
    i += 1
  end
  assert_equal limit, Cybertrain::HealthCheck.running_checks
  started = AppHealth.calls
  full = client.get("/up")
  assert_equal 503, full.status
  assert_equal "health check timed out", full.body
  sleep 1.2
  # The poll past the limit started no check, and every slot came back.
  assert_equal started, AppHealth.calls
  assert_equal 0, Cybertrain::HealthCheck.running_checks
  client.get("/up")
  assert_equal started + 1, AppHealth.calls
  sleep 1.1
  assert_equal 0, Cybertrain::HealthCheck.running_checks
end

test "a poll with checks is still the two request log lines" do
  client = checked_client("check", 0.5)
  AppHealth.problem = "redis unreachable"
  before = LOG.string.size
  client.get("/up")
  logged = LOG.string
  poll = logged[before, logged.size - before].to_s
  assert_includes poll, "Completed 503 in"
  assert_equal 2, lines_in(poll)
  AppHealth.problem = ""
end

test "health_checks is empty and health_check_timeout 0.5 by default; boot refuses a timeout not above 0" do
  c = Cybertrain::Config.new
  assert_equal 0, c.health_checks.size
  assert_equal 0.5, c.health_check_timeout
  c.health_check_timeout = 2
  assert_equal 2.0, c.health_check_timeout
  c = build_config("/up")
  c.health_check_timeout = 0
  assert_includes c.health_error, "health_check_timeout must be more than 0"
end

# Last: the scheduler thread keeps running until the program exits (it
# sleeps a scheduler_interval of an hour between ticks).
test "503 worker stale when the running scheduler's last tick is older than health_worker_stale" do
  Cybertrain::Scheduler.every(3600, "health test task") { TRAIL << "task" }
  c = build_config("/up")
  c.scheduler_interval = 3600
  assert Cybertrain::Scheduler.start!(c)
  sleep 0.2 # the thread's first tick
  assert_equal "ok", CLIENT.get("/up").body
  now = Time.now.to_i
  Cybertrain::Scheduler.run_due(now - 301)
  stale = CLIENT.get("/up")
  assert_equal 503, stale.status
  assert_equal "worker stale", stale.body
  Cybertrain::Scheduler.run_due(now - 299)
  assert_equal "ok", CLIENT.get("/up").body
  Cybertrain::Scheduler.stop!
  Cybertrain::Scheduler.run_due(now - 1000)
  assert_equal "ok", CLIENT.get("/up").body
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- boots an app that then requires CYBERTRAIN_ENCRYPTION_KEY, because other tests' models encrypt a column (D143)
