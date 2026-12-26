require "stringio"
require "cybertrain/core"
require "cybertrain/test"
require "cybertrain/test/client"

# A subsystem that is not the framework's: a feature registered from
# outside, as the package cybertrain-hotwire does. Its endpoint
# (Feature#feature_middleware) sits outside HealthCheck and inside
# RequestLogger, before the session; its template helpers
# (Feature#feature_helper) answer a value or a HelperObject the template
# calls methods on, with or without a block; and a helper no feature
# answers stays undefined. cybertrain/core links SQLite through FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

class FeaturesPackageEndpoint < Cybertrain::Middleware
  def initialize(app, path)
    super(app)
    @path = path
  end

  def call(ctx)
    if ctx.request.path == @path
      ctx.response.status = 200
      ctx.response.body = "endpoint"
      return nil
    end
    @app.call(ctx)
    nil
  end
end

# What the helper `badge` answers.
class FeaturesPackageBadge < Cybertrain::Template::HelperObject
  def helper_object_call(name_sym, args, kwargs)
    Cybertrain::SafeString.new("<i>#{name_sym} #{args.size} #{kwargs.size}</i>")
  end

  def helper_object_call_with_block(name_sym, args, kwargs, content)
    Cybertrain::SafeString.new("<i>#{name_sym} #{args.size} #{kwargs.size} #{content}</i>")
  end
end

class FeaturesPackageFeature < Cybertrain::Feature
  def feature_name
    "package"
  end

  def feature_rank
    30
  end

  def feature_middleware(app, config)
    return nil if config.stream_path.empty?

    FeaturesPackageEndpoint.new(app, config.stream_path)
  end

  def feature_helper?(name)
    case name
    when "badge", "mark" then true
    else false
    end
  end

  def feature_helper(helpers, name, args, kwargs, block, interp, env)
    case name
    when "badge" then FeaturesPackageBadge.new
    when "mark" then Cybertrain::SafeString.new("<b>#{args.size}</b>")
    end
  end
end

Cybertrain::Features.register_feature(FeaturesPackageFeature.new)

def package_app(stream_path)
  c = Cybertrain::Config.new
  c.env = "test"
  c.database_path = ":memory:"
  c.secret_key_base = "features-package-secret"
  c.log_level = :info
  c.stream_path = stream_path
  Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" }, config: c)
end

def package_stack(app)
  names = Array.new(0) { "" }
  node = app.stack
  until node.nil?
    names << node.class.name
    node = node.app
  end
  names.join(",")
end

def package_inline(src)
  template = Cybertrain::Template::Template.parse(src, "pages/inline")
  env = { "__template_dir" => [nil, 0, 0.0, "", true][3] }
  env["__template_dir"] = "pages"
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

test "a feature's endpoint sits between RequestLogger and HealthCheck, and answers" do
  Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
  app = package_app("/package")
  assert_equal "Cybertrain::RequestId,Cybertrain::RequestLogger,FeaturesPackageEndpoint,Cybertrain::HealthCheck,Cybertrain::Static," \
               "Cybertrain::MethodOverride,Cybertrain::SessionStore,Cybertrain::CsrfProtection,Cybertrain::Router", package_stack(app)
  res = Cybertrain::Test::Client.new(app).get("/package")
  assert_equal 200, res.status
  assert_equal "endpoint", res.body
end

test "a feature that answers no middleware adds none" do
  assert_nil package_stack(package_app("")).index("FeaturesPackageEndpoint")
end

test "a feature's helpers answer a value, or an object the template calls with or without a block" do
  assert_equal "<b>2</b>", package_inline("<%= mark 1, 2 %>")
  assert_equal "<i>show 1 1</i>", package_inline("<%= badge.show \"x\", size: 2 %>")
  assert_equal "<i>show 1 0 in 3</i>", package_inline("<%= badge.show \"x\" do %>in <%= 1 + 2 %><% end %>")
end

test "a helper no feature answers is undefined" do
  msg = ""
  begin
    package_inline("<%= turbo_stream_from \"alerts\" %>")
  rescue StandardError => e
    msg = e.message
  end
  assert_equal "pages/inline:1: undefined helper 'turbo_stream_from'", msg
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- it registers a feature, which every stack of a bundled program would then hold (D143)
