require "cybertrain/test"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require "stringio"
require "cybertrain/cli"
require "cybertrain/cli/oauth"

# `cybertrain generate oauth` (docs/design.md D255): what it writes, edits,
# leaves alone and refuses. That the result compiles and works is
# script/oauth-e2e's to show. In script/test-cruby because only the command
# Ruby runs has this generator.

REPO = File.expand_path("../..", __dir__)

FILES = {
  "spin.toml" => "[package]\nname = \"shop\"\n\n[dependencies]\ncybertrain = { path = \"..\" }\n",
  "bin/shop.rb" => "require \"cybertrain/core\"\nrequire_relative \"../config/app\"\n",
  "bin/db.rb" => "require \"cybertrain/core\"\nrequire_relative \"../config/app\"\n",
  "config/app.rb" => "# Settings.\nCybertrain.configure do |c|\n  c.setting_string :base_url, env: \"SHOP_BASE_URL\", default: \"\"\nend\n",
  "config/routes.rb" => "Cybertrain::Routes.draw do\n  resource :session\nend\n",
  "app/models/user.rb" => "# A user.\nclass User\n  MIN = 8\nend\n",
  "app/controllers/concerns/authentication.rb" => "module Authentication\nend\n",
  "app/controllers/passwords_controller.rb" => "class PasswordsController\nend\n",
  "app/controllers/registrations_controller.rb" => "class RegistrationsController\nend\n",
  "app/views/sessions/new.html.erb" => "<h1>x</h1>\n\n<%= form_with(url: a) do |f| %>\n  <% if b %>\n  <% end %>\n<% end %>\n",
  "app/views/accounts/edit.html.erb" => "<h1><%= t(\".title\") %></h1>\n\n<p>x</p>\n"
}.freeze

# What the block prints.
def capture
  before = $stdout
  $stdout = StringIO.new
  yield
  $stdout.string
ensure
  $stdout = before
end

# An application's directory with FILES in it.
class Shop
  def initialize(root)
    @root = root
    FILES.each { |path, text| put(path, text) }
  end

  attr_reader :root

  def put(path, text)
    full = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text)
  end

  def delete(path) = File.delete(File.join(@root, path))
  def read(path) = File.read(File.join(@root, path))
  def exist?(path) = File.exist?(File.join(@root, path))
  def glob(pattern) = Dir.glob(pattern, base: @root).select { |path| File.file?(File.join(@root, path)) }.sort
  def snapshot = glob("**/*").to_h { |path| [path, read(path)] }

  # Runs the generator and answers what it printed.
  def generate(*args, force: false)
    capture { Cybertrain::Generators::OauthGenerator.new(@root, args, force: force).generate }
  end

  # The message it refuses with, having changed nothing.
  def refusal(*args)
    before = snapshot
    generate(*args)
    "not refused"
  rescue Cybertrain::CLI::InvalidArgument => e
    before == snapshot ? e.message : "changed the application: #{e.message}"
  end
end

def shop
  Dir.mktmpdir("oauth-generator") { |dir| yield Shop.new(File.realpath(dir)) }
end

test "it connects the files it writes" do
  shop do |app|
    out = app.generate("x", "line")
    assert_includes out, "/auth/line/callback"
    assert_match(/^spinel-oauth = \{ git = ".*\/spinel-oauth", ref = "v0\.1\.0" \}$/, app.read("spin.toml"))
    assert_match(/^spinel-oauth-line = /, app.read("spin.toml"))
    refute app.read("spin.toml").include?("facebook")
    config = app.read("config/app.rb")
    assert config.start_with?("require_relative \"../lib/oauth_providers\"\n\n# Settings.\n")
    assert_includes config, "c.setting_string :x_client_secret, env: \"X_CLIENT_SECRET\", default: \"\", secret: true\n"
    assert_includes app.read("app/models/user.rb"), "class User\n  # The accounts"
    assert app.read("app/views/sessions/new.html.erb").end_with?("<% end %>\n\n<%= render \"oauth/sign_in\" %>\n")
    assert_includes app.read("app/controllers/oauth_controller.rb"), "set SHOP_BASE_URL to"
    assert_equal 1, app.glob("db/migrate/*_create_identities.rb").size
  end
end

test "no template mark is left" do
  shop do |app|
    [true, false].each do |sign_up|
      app.delete("app/controllers/registrations_controller.rb") unless sign_up
      app.generate("x", force: true)
      app.snapshot.each { |path, text| refute(text.match?(/@[A-Z_]{2,}( \w+)?@/), path) }
    end
  end
end

test "run again it changes nothing" do
  shop do |app|
    app.generate("x")
    before = app.snapshot
    app.generate("x")
    assert_equal before, app.snapshot
  end
end

test "run again with another provider it adds that one" do
  shop do |app|
    app.generate("x")
    app.put("app/views/connections/index.html.erb", "<p>連携</p>\n")
    app.generate("facebook")
    assert_equal "<p>連携</p>\n", app.read("app/views/connections/index.html.erb")
    providers = app.read("lib/oauth_providers.rb")
    assert providers.index("XProvider.new") < providers.index("FacebookProvider.new")
    assert_equal 1, app.read("config/app.rb").scan("x_client_id").size
    assert_includes app.read("config/app.rb"), "facebook_client_id"
  end
end

test "an edited providers file stays and the lines are printed" do
  shop do |app|
    app.generate("x")
    app.put("lib/oauth_providers.rb", "#{app.read("lib/oauth_providers.rb")}# mine\n")
    out = app.generate("line")
    refute app.read("lib/oauth_providers.rb").include?("LineProvider")
    assert_includes out, "SpinelOauth::LineProvider.new("
  end
end

test "an edit without its place is printed" do
  shop do |app|
    app.put("app/views/sessions/new.html.erb", "<p>mine</p>\n")
    out = app.generate("x")
    assert_equal "<p>mine</p>\n", app.read("app/views/sessions/new.html.erb")
    assert_includes out, "app/views/sessions/new.html.erb: add\n    <%= render \"oauth/sign_in\" %>"
  end
end

test "an application that invites gets no sign up" do
  shop do |app|
    app.delete("app/controllers/registrations_controller.rb")
    app.generate("x")
    refute app.exist?("app/controllers/oauth_emails_controller.rb")
    refute app.read("config/routes.rb").include?("oauth_email")
    refute app.read("app/models/identity.rb").include?("sign_up")
    refute app.read("config/locales/oauth.ja.yml").include?("oauth_emails")
  end
end

test "an application with confirmed addresses" do
  shop do |app|
    app.generate("x")
    refute app.read("app/models/identity.rb").include?("confirmed_at")
    app.put("app/models/user.rb", "class User\n  def confirmed? = true\nend\n")
    app.generate("x", force: true)
    assert_includes app.read("app/models/identity.rb"), "    user.confirmed_at = Time.current\n"
  end
end

test "another one's package" do
  shop do |app|
    app.generate("my_idp", "--package", "git@github.com:me/spinel-oauth-my-idp@v1.0.0")
    assert_includes app.read("spin.toml"), "spinel-oauth-my-idp = { git = \"git@github.com:me/spinel-oauth-my-idp\", ref = \"v1.0.0\" }"
    assert_includes app.read("lib/oauth_providers.rb"), "require \"spinel-oauth-my-idp\"\n"
    assert_includes app.read("lib/oauth_providers.rb"), "SpinelOauth::MyIdpProvider.new(c.string_setting(:my_idp_client_id)"
    assert_includes app.read("config/app.rb"), "env: \"MY_IDP_CLIENT_ID\""
  end
end

test "a file of the application's own is not overwritten" do
  shop do |app|
    app.put("app/controllers/connections_controller.rb", "class ConnectionsController\nend\n")
    assert_includes app.refusal("x"), "app/controllers/connections_controller.rb already exists"
  end
end

test "what it refuses" do
  shop do |app|
    assert_includes app.refusal, "usage:"
    assert_includes app.refusal("github"), "no provider \"github\" (x, facebook, line)"
    assert_includes app.refusal("My", "--package", "https://a.example/b@v1"), "bad provider name"
    assert_includes app.refusal("mine", "--package", "https://a.example/b"), "GIT_URL@REF"
    assert_includes app.refusal("a", "b", "--package", "https://a.example/b@v1"), "usage:"
    app.delete("app/controllers/concerns/authentication.rb")
    assert_includes app.refusal("x"), "generate authentication"
  end
end

test "it finds every place in what new and generate authentication write" do
  [[false, false], [true, false], [false, true]].each do |invite_only, confirmable|
    Dir.mktmpdir("oauth-generated") do |dir|
      out = Dir.chdir(dir) do
        capture do
          Cybertrain::CLI::NewApp.create("shop", "{ path = \"../cybertrain\" }")
          Cybertrain::CLI::Authentication.generate("shop", invite_only, confirmable)
        end
        capture { Cybertrain::Generators::OauthGenerator.new(File.join(dir, "shop"), ["x"]).generate }
      end
      refute out.include?("by hand"), out
      app = File.join(dir, "shop")
      assert_equal !invite_only, File.exist?(File.join(app, "app/controllers/oauth_emails_controller.rb"))
      assert_includes File.read(File.join(app, "app/views/accounts/edit.html.erb")), "oauth/account"
    end
  end
end

test "the command runs it, names it in its help and wants an application" do
  Dir.mktmpdir("oauth-command") do |dir|
    command = lambda do |*args|
      out, status = Open3.capture2e(RbConfig.ruby, "-I#{REPO}", File.join(REPO, "exe/cybertrain"), *args, chdir: dir)
      [out, status.exitstatus]
    end
    out, code = command.call("generate", "oauth", "--help")
    assert_equal 0, code
    assert_equal "usage: cybertrain generate oauth PROVIDER... [--force]\n", out.lines.first
    out, code = command.call("generate", "--help")
    assert_equal 0, code
    assert_includes out, "  oauth           sign-in with X, Facebook, LINE or another provider\n"
    out, code = command.call("generate", "oauth", "x")
    assert_equal ["error: ./config/routes.rb not found: run this inside a cybertrain app\n", 1], [out, code]
  end
end

test "the gem holds every template" do
  held = Gem::Specification.load(File.join(REPO, "cybertrain.gemspec")).files
  there = Dir.glob("cybertrain/cli/oauth/templates/**/*", base: REPO).select { |path| File.file?(File.join(REPO, path)) }
  assert there.size > 10
  assert_equal [], there - held
end

Cybertrain::Test.run!
