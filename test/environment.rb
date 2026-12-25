require "cybertrain/test"
require "cybertrain/core/common"

# Cybertrain.env, Config#local? and config/environments/*.rb, loaded as an
# application does: config/app.rb requires gen/environments.rb, which runs
# the file of the current environment alone (docs/design.md D236). The
# fixture's test.rb raises, so reading every file would stop this program.
# cybertrain-test: standalone -- the fixture's gen/environments.rb declares the environments, and a program that declares any refuses to start a test that sets none of them (D143)
ENV["CYBERTRAIN_ENV"] = "staging"
require_relative "fixtures/environments_app/config/app"

def config_in(env)
  saved = ENV["CYBERTRAIN_ENV"].to_s
  ENV["CYBERTRAIN_ENV"] = env
  config = Cybertrain::Config.new
  ENV["CYBERTRAIN_ENV"] = saved
  config
end

test "the environment's file runs after config/app.rb, and what it sets wins" do
  assert_equal "_from_staging", Cybertrain.config.session_cookie_name
  # staging.rb requires production.rb, whose other settings stay.
  assert_equal 8, Cybertrain.config.max_page
end

test "Cybertrain.env is the name and answers Rails' questions" do
  env = Cybertrain.env
  assert env == "staging"
  assert "staging" == env
  assert ["qa", "staging"].include?(env)
  assert_equal "env: staging", "env: #{env}"
  assert env.staging?
  refute env.production?
  refute env.development?
  refute env.test?
  refute env.local?
end

test "Cybertrain.env follows the configuration" do
  saved = Cybertrain.config.env
  Cybertrain.config.env = "test"
  assert Cybertrain.env.test?
  assert Cybertrain.env.local?
  refute Cybertrain.env.staging?
  Cybertrain.config.env = "development"
  assert Cybertrain.env.development?
  assert Cybertrain.env.local?
  Cybertrain.config.env = "production"
  assert Cybertrain.env.production?
  refute Cybertrain.env.local?
  Cybertrain.config.env = saved
end

test "an environment that is not development or test has production's defaults" do
  staging = config_in("staging")
  refute staging.production?
  refute staging.local?
  assert staging.session_secure
  assert staging.perform_caching
  assert_equal "storage/staging.sqlite3", staging.database_path
  staging.secret_key_base = ""
  staging.secret_key_path = "tmp/never_written_by_staging"
  assert_raises("RuntimeError") { staging.resolve_secret! }
  refute File.exist?("tmp/never_written_by_staging")
  ["development", "test"].each do |name|
    local = config_in(name)
    assert local.local?
    refute local.session_secure
    refute local.perform_caching
  end
end

test "an empty CYBERTRAIN_ENV counts as unset" do
  assert_equal "development", config_in("").env
end

test "the message for an environment without a file names the ones there are" do
  assert_equal "CYBERTRAIN_ENV is \"stagin\", but config/environments/stagin.rb does not exist " \
               "(the environments are production, staging)",
               Cybertrain::Environment.missing_file("stagin", ["production", "staging"])
end
