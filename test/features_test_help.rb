require "cybertrain/core"
require "cybertrain/test_help"
require "cybertrain/test/bundle"

# The requires of gen/tests.rb for an application on the core alone
# (docs/design.md D219): cybertrain/test_help and the bundle compile without
# jobs, streams, feeds, the mailer, the cache, rate limiting or the
# telemetry sender, and register no feature.

class FeaturesTestHelpController < Cybertrain::Controller
  def controller_path = "pages"
  def index
    render html: Cybertrain::Html.safe("<h1>home</h1>")
  end
end

class FeaturesTestHelpTest < ActionDispatch::IntegrationTest
  def request_and_select
    get "/"
    assert_response :success
    assert_select "h1", text: "home"
  end
end

test "no feature is registered" do
  assert_equal 0, Cybertrain::Features.feature_count
end

test "the reset hooks run and an integration request is answered" do
  router = Cybertrain::Router.new
  router.get("/", "root") { |ctx| FeaturesTestHelpController.new(ctx).process(:index) { |c| c.index } }
  config = Cybertrain::Config.new
  config.env = "test"
  config.database_path = ":memory:"
  config.pool_size = 1
  config.secret_key_base = "features-test-help-secret"
  config.log_level = :none
  app = Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, config: config)
  app.boot
  Cybertrain::Test.app = app
  I18n.available_locales = [:en, :ja]
  I18n.locale = :ja
  t = FeaturesTestHelpTest.new
  assert Cybertrain::Test.before_case(t)
  assert_equal :en, I18n.locale
  t.request_and_select
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- checks that no feature hook is registered, and loads cybertrain/test_help
