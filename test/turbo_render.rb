require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/app"
require "cybertrain/test/client"

# What the framework itself does for Turbo, without the package
# cybertrain-hotwire: turbo_frame_tag in a template, and
# `render turbo_stream:` of elements the application builds (a SafeString
# or an Array of them). The builders and the broadcasts are the package's.
# cybertrain/model links SQLite through FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).

class TurboRenderArticle < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted!
  end

  def model_name = "Article"
end

def turbo_inline(src)
  template = Cybertrain::Template::Template.parse(src, "articles/inline")
  env = { "__template_dir" => [nil, 0, 0.0, "", true][3] }
  env["__template_dir"] = "articles"
  env["article"] = TurboRenderArticle.new(3)
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

def turbo_inline_error(src)
  msg = ""
  begin
    turbo_inline(src)
  rescue StandardError => e
    msg = e.message
  end
  msg
end

test "turbo_frame_tag with a record and options" do
  html = turbo_inline("<%= turbo_frame_tag article, src: \"/x?a=1&b=2\", loading: \"lazy\", target: \"_top\" do %><b>in</b><% end %>")
  assert_equal "<turbo-frame id=\"article_3\" src=\"/x?a=1&amp;b=2\" loading=\"lazy\" target=\"_top\"><b>in</b></turbo-frame>", html
  # A String id, no options: no attributes but the id, and no block.
  assert_equal "<turbo-frame id=\"tray\"></turbo-frame>", turbo_inline("<%= turbo_frame_tag \"tray\" %>")
  # Attributes are escaped once: a SafeString goes in as it is.
  assert_equal "<turbo-frame id=\"a&quot;b\" src=\"&amp;\"></turbo-frame>", turbo_inline("<%= turbo_frame_tag \"a\\\"b\", src: raw(\"&amp;\") %>")
  # class: and data: as on any tag.
  assert_equal "<turbo-frame id=\"t\" class=\"c\" data-turbo-action=\"advance\"></turbo-frame>",
               turbo_inline("<%= turbo_frame_tag \"t\", class: \"c\", data: { turbo_action: \"advance\" } %>")
  # Any other attribute too; test/rails_views.rb compares them with turbo-rails.
  assert_equal "<turbo-frame id=\"watch_article_3\" refresh=\"morph\"></turbo-frame>",
               turbo_inline("<%= turbo_frame_tag article, :watch, refresh: :morph %>")
end

test "ids that turbo_frame_tag refuses" do
  place = "articles/inline:1:"
  assert_equal "#{place} turbo_frame_tag needs an id: a record, or a name", turbo_inline_error("<%= turbo_frame_tag %>")
  assert_equal "#{place} turbo_frame_tag takes its id as the first argument, not as id:",
               turbo_inline_error("<%= turbo_frame_tag \"a\", id: \"b\" %>")
  assert_equal "#{place} wrong number of arguments for 'turbo_frame_tag' (given 3, expected 1..2)",
               turbo_inline_error("<%= turbo_frame_tag article, :a, :b %>")
  first = "#{place} turbo_frame_tag takes a record as its first argument, and then a prefix: turbo_frame_tag post, :comments"
  assert_equal first, turbo_inline_error("<%= turbo_frame_tag \"a\", article %>")
  assert_equal first, turbo_inline_error("<%= turbo_frame_tag [article, :a] %>")
  assert_equal "#{place} turbo_frame_tag takes its attributes without braces: turbo_frame_tag \"tray\", class: \"x\"",
               turbo_inline_error("<%= turbo_frame_tag \"a\", { class: \"b\" } %>")
  assert_equal "#{place} invalid attribute name 'a b'", turbo_inline_error("<%= turbo_frame_tag \"a\", \"a b\": 1 %>")
end

class TurboRenderController < Cybertrain::Controller
  def controller_path = "articles"

  def element(action, target)
    Cybertrain::SafeString.new("<turbo-stream action=\"#{action}\" target=\"#{target}\"></turbo-stream>")
  end

  def several
    render turbo_stream: [element("remove", "a"), element("remove", "b")]
  end

  def one
    render turbo_stream: element("remove", "c"), status: :created
  end

  def plain
    render turbo_stream: "<turbo-stream></turbo-stream>"
  end
end

def turbo_render_app
  router = Cybertrain::Router.new
  router.add("GET", "/several", "") { |ctx| TurboRenderController.new(ctx).process(:several) { |c| c.several } }
  router.add("GET", "/one", "") { |ctx| TurboRenderController.new(ctx).process(:one) { |c| c.one } }
  Cybertrain::App.new(router, public_root: "test/no_such_public_dir", logging: false)
end

def turbo_render_controller
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/x", { "host" => "example.test" }, ""))
  TurboRenderController.new(ctx)
end

test "render turbo_stream: joins its elements, sets the content type and takes a status" do
  client = Cybertrain::Test::Client.new(turbo_render_app)
  res = client.get("/several")
  assert_equal 200, res.status
  assert_equal "text/vnd.turbo-stream.html; charset=utf-8", res.header("content-type")
  assert_equal "<turbo-stream action=\"remove\" target=\"a\"></turbo-stream>" \
               "<turbo-stream action=\"remove\" target=\"b\"></turbo-stream>", res.body
  one = client.get("/one")
  assert_equal 201, one.status
  assert_equal "text/vnd.turbo-stream.html; charset=utf-8", one.header("content-type")
  assert_equal "<turbo-stream action=\"remove\" target=\"c\"></turbo-stream>", one.body
end

test "render turbo_stream: refuses a plain String" do
  msg = ""
  begin
    turbo_render_controller.plain
  rescue ArgumentError => e
    msg = e.message
  end
  assert_equal "render turbo_stream: takes a SafeString or an Array of them (turbo_stream.replace and the others build them), got String", msg
end

test "a turbo_stream response carries the headers every response does" do
  c = turbo_render_controller
  c.several
  wire = c.response.to_http.downcase
  assert_includes wire, "content-type: text/vnd.turbo-stream.html; charset=utf-8\r\n"
  assert_includes wire, "permissions-policy: camera=(), microphone=(), geolocation=()\r\n"
  assert_includes wire, "x-content-type-options: nosniff\r\n"
end

Cybertrain::Test.run!
