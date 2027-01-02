require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/session"

# The asset, media and head tags of templates with what
# test/fixtures/rails_views has not: the digests of app/assets, records, the
# routes of the application, the request with its nonce and its token, and what
# a client may have sent (docs/design.md D271). The HTML is what Rails 8.1
# writes unless a test says otherwise.
class AssetPost < Cybertrain::Model
  def initialize
    super
    set_id(7)
    mark_persisted!
  end

  def model_name = "Post"
end

# An attachment, as cybertrain/storage has it.
class AssetAvatar < Cybertrain::Model
  def model_name = "Avatar"
  def blob_path__storage(_disposition) = "/rails/blobs/x/me.png"
end

class AssetOpenController < Cybertrain::Controller
  skip_forgery_protection
end

# The helpers of an application, as gen/helpers.rb writes them: it has a route
# named like the address of an audio file.
class AssetHelpers < Cybertrain::Template::Helpers
  def asset_route__routes?(name) = ["audio_path", "audio_url"].include?(name)
end

def asset_digest(name)
  case name
  when "logo.png" then "/assets/logo-1a2b3c4d.png"
  when "icons.svg" then "/assets/icons-1a2b3c4d.svg"
  when "a.js" then "/assets/a-1a2b3c4d.js"
  when "a.css" then "/assets/a-1a2b3c4d.css"
  when "b.css" then "/assets/b-1a2b3c4d.css"
  when "a.mp4" then "/assets/a-1a2b3c4d.mp4"
  else ""
  end
end

# The names of routes that were asked for. An unknown one raises, which an
# asset's address is not to cost.
ASKED_ROUTES = [""]
ASKED_ROUTES.clear

def asset_routes(name, args, options)
  ASKED_ROUTES << name
  path = case name
         when "post_path", "post_url" then "/posts/#{Cybertrain::Gen.param(args[0])}"
         when "audio_path" then "/audio/#{Cybertrain::Gen.param(args[0])}"
         else raise ArgumentError, "unknown route helper '#{name}'"
         end
  Cybertrain::Gen.with_options(path, options)
end

Cybertrain::Assets.install(->(name) { asset_digest(name) }, "{}", Array.new(0) { "" })
Cybertrain::Views.url_resolver = ->(name, args, options) { asset_routes(name, args, options) }
Cybertrain::Gen.action_route__routes("cybertrain/posts#index", "/posts")

def assets_with(helpers, src)
  env = {}
  env["post"] = AssetPost.new
  env["avatar"] = AssetAvatar.new
  env["sent"] = { "host" => "evil.example", "class" => "c" }
  env["cased"] = { "SRC" => "/evil.js", "Nonce" => true, "HREF" => "/evil.css" }
  env["bad"] = { "x\" onload=\"a" => 1 }
  Cybertrain::Template::Interpreter.new(helpers).render(Cybertrain::Template::Template.parse(src, "t"), env)
end

def assets(src) = assets_with(AssetHelpers.new(nil), src)

def assets_error(src)
  message = assert_raises("Cybertrain::Template::RuntimeError") { assets(src) }
  message.delete_prefix("t:1: ")
end

def asset_context
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/posts", { "host" => "app.test:3000" }, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "tok" })
  ctx
end

def asset_page = AssetHelpers.new(Cybertrain::Controller.new(asset_context))

# A page under a policy, and its nonce.
def asset_policy_page
  ctx = asset_context
  policy = Cybertrain::ContentSecurityPolicy.new
  policy.script_src :self
  ctx.csp_policy = policy
  [AssetHelpers.new(Cybertrain::Controller.new(ctx)), ctx.csp_nonce]
end

test "a name is a file of app/assets, with its query and its fragment" do
  assert_equal "/assets/icons-1a2b3c4d.svg#home", assets("<%= asset_path \"icons.svg#home\" %>")
  assert_equal "/assets/logo-1a2b3c4d.png?v=1", assets("<%= image_path \"logo.png?v=1\" %>")
  assert_equal "/assets/a-1a2b3c4d.js /assets/a-1a2b3c4d.css", assets("<%= javascript_path \"a\" %> <%= path_to_stylesheet :a %>")
  assert_equal "<video src=\"/assets/a-1a2b3c4d.mp4\" poster=\"/assets/logo-1a2b3c4d.png\"></video>",
               assets("<%= video_tag \"a.mp4\", poster: \"logo.png\" %>")
  assert_equal "<link rel=\"preload\" href=\"/assets/a-1a2b3c4d.js\" as=\"script\" type=\"text/javascript\">",
               assets("<%= preload_link_tag \"a.js\" %>")
  assert_includes assets_error("<%= image_path \"none.png\" %>"), "asset \"none.png\" is not in app/assets"
end

test "skip_pipeline: is a file of public/, in the directory of its type" do
  assert_equal "/images/none.png", assets("<%= image_path \"none.png\", skip_pipeline: true %>")
  assert_equal "<img src=\"/images/none.png\">", assets("<%= image_tag \"none.png\", skip_pipeline: true %>")
  # Rails looks for the image among the assets.
  assert_equal "<picture><img src=\"/images/none.png\"></picture>", assets("<%= picture_tag \"none.png\", skip_pipeline: true %>")
end

test "the source of an image is a record too" do
  assert_equal "<img src=\"/rails/blobs/x/me.png\" alt=\"me\">", assets("<%= image_tag avatar, alt: \"me\" %>")
  assert_equal "<img src=\"/a.png\" srcset=\"/rails/blobs/x/me.png 2x\">", assets("<%= image_tag \"/a.png\", srcset: [[avatar, \"2x\"]] %>")
  assert_equal "<picture><source srcset=\"/rails/blobs/x/me.png\"><source srcset=\"/b.png\" type=\"image/png\"><img src=\"/b.png\"></picture>",
               assets("<%= picture_tag avatar, \"/b.png\" %>")
  assert_equal "<img src=\"http://app.test:3000/posts/7\">", assets_with(asset_page, "<%= image_tag post %>")
  assert_includes assets_error("<%= image_tag 3 %>"), "can't resolve image into URL: "
  ["image_tag nil", "asset_path nil", "video_tag nil", "image_tag \"/a.png\", srcset: [[nil, 2]]"].each do |call|
    assert_equal "nil is not a valid asset source", assets_error("<%= #{call} %>")
  end
end

test "a route of the application has its name before an asset" do
  assert_equal "/audio/a.mp3 /a.mp3", assets("<%= audio_path \"a.mp3\" %> <%= path_to_audio \"/a.mp3\" %>")
  # One that no route has is not asked for.
  ASKED_ROUTES.clear
  assert_equal "/a.png /b.png", assets("<%= image_path \"/a.png\" %> <%= asset_path \"/b.png\" %>")
  assert_equal [], ASKED_ROUTES
  assert_equal "unknown route helper 'photo_path'", assets_error("<%= photo_path \"/a.png\" %>")
  assert_equal "method method", assets("<%= defined?(image_url) %> <%= defined?(path_to_image) %>")
end

test "integrity: true, the hash of a file in Propshaft, is refused, and text is an attribute" do
  ["stylesheet_link_tag \"/a\"", "javascript_include_tag \"/a\"", "preload_link_tag \"/a.js\""].each do |call|
    name = call.split(" ")[0].to_s
    refused = "#{name} does not support integrity: true (no hash of the file is worked out): " \
              "write the hash, integrity: \"sha384-...\""
    assert_equal refused, assets_error("<%= #{call}, integrity: true %>")
    assert_equal refused, assets_error("<%= #{call}, \"Integrity\" => true %>")
    assert_includes assets("<%= #{call}, integrity: \"sha384-x\" %>"), " integrity=\"sha384-x\""
    refute assets("<%= #{call}, integrity: nil %>").include?("integrity")
  end
  assert_equal "<script src=\"/a.js\"></script>", assets("<%= javascript_include_tag \"/a\", integrity: false %>")
end

test "an address with a host: the request's, or host: and protocol:" do
  page = asset_page
  {
    "image_url \"/a.png\"" => "http://app.test:3000/a.png",
    "asset_url \"/a.png?x=1\"" => "http://app.test:3000/a.png?x=1",
    "image_path \"/a.png\", protocol: :request" => "http://app.test:3000/a.png",
    "image_path \"/a.png\", host: \"cdn.test\"" => "http://cdn.test/a.png",
    "image_url \"/a.png\", host: \"cdn.test\", protocol: \"https\"" => "http://cdn.test/a.png",
    "image_path \"/a.png\", host: \"cdn.test\", protocol: \"https\"" => "https://cdn.test/a.png",
    "image_path \"/a.png\", host: \"cdn.test\", protocol: :relative" => "//cdn.test/a.png",
    "image_path \"/a.png\", host: \"//cdn.test/\"" => "//cdn.test/a.png",
    "image_url \"\"" => "",
    "image_url \"https://x.test/a\"" => "https://x.test/a",
    "javascript_include_tag \"/a\", protocol: :request" => "<script src=\"http://app.test:3000/a.js\"></script>"
  }.each { |call, html| assert_equal html, assets_with(page, "<%= #{call} %>") }
  # Without a request, in a mail, as the other addresses there.
  assert_equal "#{Cybertrain.url_root}/a.png", assets("<%= image_url \"/a.png\" %>")
  assert_includes assets_error("<%= image_path \"/a.png\", host: \"a%d.test\" %>"), "host: does not support %d"
end

test "nonce: true is the request's nonce, and nothing without a policy" do
  page, n = asset_policy_page
  saved = Cybertrain.config.content_security_policy_nonce_directives
  Cybertrain.config.content_security_policy_nonce_directives = %w[script-src style-src]
  {
    "stylesheet_link_tag \"/a\", \"/b\", nonce: true" =>
      "<link rel=\"stylesheet\" href=\"/a.css\" nonce=\"#{n}\">\n<link rel=\"stylesheet\" href=\"/b.css\" nonce=\"#{n}\">",
    "javascript_tag \"x\", nonce: true" => "<script nonce=\"#{n}\">\n//<![CDATA[\nx\n//]]>\n</script>",
    "javascript_tag({ \"Nonce\" => true }) { \"x\" }" => "<script nonce=\"#{n}\">\n//<![CDATA[\nx\n//]]>\n</script>",
    "preload_link_tag \"/a.js\"" => "<link rel=\"preload\" href=\"/a.js\" as=\"script\" type=\"text/javascript\" nonce=\"#{n}\">",
    "preload_link_tag \"/a.css\", nonce: \"x\"" => "<link rel=\"preload\" href=\"/a.css\" as=\"style\" type=\"text/css\" nonce=\"#{n}\">",
    "preload_link_tag \"/a.png\"" => "<link rel=\"preload\" href=\"/a.png\" as=\"image\" type=\"image/png\">",
    "csp_meta_tag property: \"x\", name: \"y\"" => "<meta property=\"x\" name=\"csp-nonce\" content=\"#{n}\">"
  }.each { |call, html| assert_equal html, assets_with(page, "<%= #{call} %>") }
  assert_equal "<link rel=\"preload\" href=\"/a.js\" as=\"script\" type=\"text/javascript\">",
               assets_with(asset_page, "<%= preload_link_tag \"/a.js\", nonce: true %>")
  assert_equal "", assets_with(asset_page, "<%= csp_meta_tag property: \"x\" %>")
ensure
  Cybertrain.config.content_security_policy_nonce_directives = saved
end

test "an attribute is written once, in whatever case its name is given" do
  page, n = asset_policy_page
  assert_equal "<script src=\"/evil.js\" nonce=\"#{n}\" href=\"/evil.css\"></script>",
               assets_with(page, "<%= javascript_include_tag \"/a\", cased %>")
  assert_equal "<img src=\"/a.png\" nonce=\"x\">", assets("<%= image_tag \"/a.png\", { \"SRC\" => \"/b.png\", \"nonce\" => \"x\" } %>")
  assert_equal "<video src=\"/a.mp4\"></video>", assets("<%= video_tag \"/a.mp4\", { \"Src\" => \"/b.mp4\" } %>")
  assert_equal "<link rel=\"x\" type=\"image/x-icon\" href=\"/b.ico\">",
               assets("<%= favicon_link_tag \"/a.ico\", { \"REL\" => \"x\", \"Href\" => \"/b.ico\" } %>")
  ["image_tag", "video_tag", "audio_tag", "picture_tag", "favicon_link_tag", "preload_link_tag", "javascript_include_tag"].each do |name|
    assert_equal "invalid attribute name 'x\" onload=\"a'", assets_error("<%= #{name} \"/a\", bad %>")
  end
end

test "text names an attribute of an asset's tag and never its host" do
  refused = "the option host must not come from text: write 'host: value', with a Symbol"
  ["image_path", "path_to_image", "url_to_asset", "stylesheet_link_tag", "javascript_include_tag"].each do |name|
    assert_equal refused, assets_error("<%= #{name} \"/a\", sent %>")
    assert_equal refused, assets_error("<%= #{name} \"/a\", **sent %>")
  end
  assert_equal "<img src=\"/a.png\" host=\"evil.example\" class=\"c\">", assets("<%= image_tag \"/a.png\", **sent %>")
  # An address made of text has no host of its own either.
  assert_equal "<link rel=\"alternate\" type=\"application/rss+xml\" title=\"RSS\" " \
               "href=\"http://app.test:3000/posts?host=evil.example\">",
               assets_with(asset_page, "<%= auto_discovery_link_tag :rss, { controller: :posts, action: :index, \"host\" => \"evil.example\" } %>")
end

test "auto_discovery_link_tag takes an action, with the host" do
  page = asset_page
  html = "<link rel=\"alternate\" type=\"application/atom+xml\" title=\"ATOM\" href=\"http://app.test:3000/posts\">"
  assert_equal html, assets_with(page, "<%= auto_discovery_link_tag :atom, controller: :posts, action: :index %>")
  assert_equal html.sub("ATOM", "News"), assets_with(page, "<%= auto_discovery_link_tag :atom, { controller: :posts, action: :index }, title: \"News\" %>")
  assert_includes assets_error("<%= auto_discovery_link_tag :xml, \"/a\" %>"), "needs type:, the MIME type, for xml"
  # Rails drops it.
  assert_includes assets_error("<%= auto_discovery_link_tag :rss, \"/a\", class: \"x\" %>"), "unknown keyword 'class'"
  assert_includes assets_error("<%= auto_discovery_link_tag :rss, \"/a\", \"x\" %>"), "takes its attributes as a Hash, got x"
  assert_includes assets_error("<%= auto_discovery_link_tag title: \"x\" %>"), "takes :rss, :atom or :json before an address"
end

test "what has no meaning here, or is no argument, is refused" do
  {
    "image_tag \"/a.png\", size: 3, width: 4" => "image_tag takes size:, or width: and height:, not both",
    "image_tag \"/a.png\", \"/b.png\"" => "wrong number of arguments for 'image_tag' (given 2, expected 1)",
    "image_path \"/a.png\", alt: \"x\"" => "unknown keyword 'alt' for 'image_path'",
    "video_tag" => "video_tag needs a source",
    "audio_tag []" => "audio_tag needs a source",
    "picture_tag class: \"x\"" => "picture_tag needs a source, or a block",
    "picture_tag \"/a.png\", image: \"x\"" => "picture_tag takes the attributes of its image as a Hash, got image: x",
    "stylesheet_link_tag :app" => "stylesheet_link_tag does not support :app, all the stylesheets: name each",
    "stylesheet_link_tag \"/a\", preload_links_header: true" =>
      "stylesheet_link_tag does not support preload_links_header: (no Link header is sent)",
    "csrf_meta_tags \"x\"" => "wrong number of arguments for 'csrf_meta_tags' (given 1, expected 0)",
    "csrf_meta_tag id: \"x\"" => "'csrf_meta_tag' takes no keyword arguments (given id)"
  }.each { |call, message| assert_includes assets_error("<%= #{call} %>"), message }
end

test "csrf_meta_tags has the token where an action skips the check, as in Rails" do
  tags = "<meta name=\"csrf-param\" content=\"authenticity_token\">\n<meta name=\"csrf-token\" content=\"tok\">"
  assert_equal tags, assets_with(asset_page, "<%= csrf_meta_tags %>")
  assert_equal tags, assets_with(asset_page, "<%= csrf_meta_tag %>")
  open = AssetHelpers.new(AssetOpenController.new(asset_context))
  assert_equal tags, assets_with(open, "<%= csrf_meta_tags %>")
end

Cybertrain::Test.run!
