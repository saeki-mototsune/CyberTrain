# A server another test suite drives (a Rails application's specs through
# cybertrain-rails; docs/design.md D133), through a booted Application and
# Cybertrain::Test::Client: booted in the test environment, forgery
# protection is off unless the config assigned `csrf`, and on in
# development; with test_clock (CYBERTRAIN_TEST_CLOCK), TestClock sits
# outermost and runs a request whose X-Cybertrain-Test-Time header holds
# epoch seconds at that instant, ignoring a malformed value; boot's
# validation refuses test_clock outside the test environment.
#
# It links SQLite through FFI, so it cannot run under CRuby: its snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23).
require "stringio"
require "cybertrain"
require "cybertrain/application"
require "cybertrain/test"
require "cybertrain/test/client"

ENV.delete("CYBERTRAIN_TEST_CLOCK")
ENV["CYBERTRAIN_ENV"] = "test"

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

class DrivenServerNotesController < Cybertrain::Controller
  def controller_path = "notes"
  def create
    render plain: "created", status: :created
  end

  def now
    render plain: Time.current.to_i.to_s
  end
end

ROUTER = Cybertrain::Router.new
ROUTER.post("/notes", "notes") { |ctx| DrivenServerNotesController.new(ctx).process(:create) { |c| c.create } }
ROUTER.get("/now", "now") { |ctx| DrivenServerNotesController.new(ctx).process(:now) { |c| c.now } }

def build_config(env)
  c = Cybertrain::Config.new
  c.env = env
  c.database_path = ":memory:"
  c.pool_size = 1
  c.secret_key_base = "driven-server-secret"
  c.log_level = :none
  c.static_files = false
  c
end

# A booted Application on `config`; the caller shuts it down.
def boot_app(config)
  Cybertrain::Application.new(router: ROUTER, url_resolver: ->(name, args, options) { "/" }, config: config).boot
end

def stack_names(app)
  names = Array.new(0) { "" }
  node = app.stack
  until node.nil?
    names << node.class.name
    node = node.app
  end
  names
end

# 2026-01-01 00:00:00 UTC.
NEW_YEAR = 1_767_225_600
TIME_HEADER = "X-Cybertrain-Test-Time"

test "booted in test without csrf assigned, a POST without a token passes" do
  c = build_config("test")
  refute c.csrf_given?
  app = boot_app(c)
  refute c.csrf
  refute c.csrf_given?
  refute stack_names(app).include?("Cybertrain::CsrfProtection")
  res = Cybertrain::Test::Client.new(app).post("/notes", { "title" => "x" })
  assert_equal 201, res.status
  assert_equal "created", res.body
  app.shutdown
end

test "booted in test with csrf = true assigned, a POST without a token is 403" do
  c = build_config("test")
  c.csrf = true
  app = boot_app(c)
  assert c.csrf
  assert stack_names(app).include?("Cybertrain::CsrfProtection")
  assert_equal 403, Cybertrain::Test::Client.new(app).post("/notes", { "title" => "x" }).status
  app.shutdown
end

test "booted in development, forgery protection stays on" do
  c = build_config("development")
  app = boot_app(c)
  assert c.csrf
  refute c.csrf_given?
  assert_equal 403, Cybertrain::Test::Client.new(app).post("/notes", { "title" => "x" }, { "host" => "localhost" }).status
  app.shutdown
end

test "test_clock is off by default and read from CYBERTRAIN_TEST_CLOCK" do
  refute Cybertrain::Config.new.test_clock
  ENV["CYBERTRAIN_TEST_CLOCK"] = "1"
  on = Cybertrain::Config.new.test_clock
  ENV["CYBERTRAIN_TEST_CLOCK"] = "true"
  also_on = Cybertrain::Config.new.test_clock
  ENV["CYBERTRAIN_TEST_CLOCK"] = "yes"
  not_on = Cybertrain::Config.new.test_clock
  ENV.delete("CYBERTRAIN_TEST_CLOCK")
  assert on
  assert also_on
  refute not_on
end

test "boot's validation refuses test_clock outside the test environment" do
  c = build_config("test")
  c.test_clock = true
  assert_equal "", c.test_clock_error
  assert_equal "", c.validation_error
  c.env = "development"
  assert_equal "CYBERTRAIN_TEST_CLOCK / test_clock is for the test environment only (env is \"development\")",
               c.validation_error
  c.env = "production"
  assert_equal "CYBERTRAIN_TEST_CLOCK / test_clock is for the test environment only (env is \"production\")",
               c.test_clock_error
  c.test_clock = false
  assert_equal "", c.test_clock_error
end

test "without test_clock the stack has no TestClock and the header is ignored" do
  app = boot_app(build_config("test"))
  assert_equal "Cybertrain::RequestId", stack_names(app)[0]
  res = Cybertrain::Test::Client.new(app).get("/now", { TIME_HEADER => NEW_YEAR.to_s })
  assert res.body.to_i > NEW_YEAR
  app.shutdown
end

test "with test_clock, TestClock is outermost and the header sets Time.current for the request" do
  c = build_config("test")
  c.test_clock = true
  app = boot_app(c)
  names = stack_names(app)
  assert_equal "Cybertrain::TestClock", names[0]
  assert_equal "Cybertrain::RequestId", names[1]
  client = Cybertrain::Test::Client.new(app)
  assert_equal NEW_YEAR.to_s, client.get("/now", { TIME_HEADER => NEW_YEAR.to_s }).body
  assert_equal "0", client.get("/now", { "x-cybertrain-test-time" => "0" }).body
  refute Cybertrain::Clock.travelling?
  real = client.get("/now").body.to_i
  assert real > NEW_YEAR
  app.shutdown
end

test "a malformed header runs the request at the clock's time" do
  c = build_config("test")
  c.test_clock = true
  app = boot_app(c)
  client = Cybertrain::Test::Client.new(app)
  ["", "abc", "-5", "1.5", " 1767225600", "1767225600 ", "1e9", "1234567890123",
   "1767225600, 1767225600"].each do |bad|
    assert_equal(-1, Cybertrain::TestClock.seconds_from(bad))
    assert client.get("/now", { TIME_HEADER => bad }).body.to_i > NEW_YEAR
  end
  assert_equal 123_456_789_012, Cybertrain::TestClock.seconds_from("123456789012")
  # Inside an outer travel, a request without a usable header runs at it,
  # and one with a header returns the clock to it afterwards.
  outer = Time.utc(2030, 6, 1)
  travel_to(outer) do
    assert_equal outer.to_i.to_s, client.get("/now", { TIME_HEADER => "nope" }).body
    assert_equal NEW_YEAR.to_s, client.get("/now", { TIME_HEADER => NEW_YEAR.to_s }).body
    assert_equal outer.to_i, Time.current.to_i
  end
  refute Cybertrain::Clock.travelling?
  app.shutdown
end

Cybertrain::Test.run!
