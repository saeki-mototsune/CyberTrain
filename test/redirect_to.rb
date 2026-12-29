require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/cache"
require "cybertrain/rails_names"

# Where `redirect_to` goes and what it takes, `url_for`, `polymorphic_url`
# and the host of a `*_url` (docs/design.md D271). The route helpers,
# run_callback and the models are hand-written in the shape the generator
# emits.
#
# cybertrain/controller links SQLite through FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

class RedirectPost < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted! if id > 0
  end

  def model_name = "Post"

  def read_attribute(name)
    case name
    when :id then @id
    end
  end
end

module RedirectRoutes
  def self.build
    Cybertrain::Gen.action_route__routes("redirects#index", "/redirects")
    Cybertrain::Gen.action_route__routes("redirects#show", "/redirects/:id")
    Cybertrain::Gen.action_route__routes("redirects#show", "/users/:user_id/redirects/:id")
    Cybertrain::Gen.action_route__routes("redirects#file", "/files/*path")
    Cybertrain::Gen.action_route__routes("posts#index", "/posts")
    Cybertrain::Gen.action_route__routes("pages#show", "/*path")
    Cybertrain::Gen.action_route__routes("repos#show", "/:owner/:name")
    Cybertrain::Gen.action_route__routes("admin/posts#index", "/admin/posts")
    Cybertrain::Gen.action_route__routes("admin/users#index", "/admin/users")
  end

  def self.path_for(name, args, options = {})
    id = args.empty? ? "" : Cybertrain::Gen.segment(args[0])
    case name
    when "posts_path" then Cybertrain::Gen.with_options("/posts", options)
    when "post_path" then Cybertrain::Gen.with_options("/posts/#{id}", options)
    when "post_url"
      path = Cybertrain::Gen.with_options("/posts/#{id}", options)
      Cybertrain::Gen.full_url__routes(Cybertrain.url_root, path, options)
    when "admin_post_path" then Cybertrain::Gen.with_options("/admin/posts/#{id}", options)
    when "edit_admin_post_path" then Cybertrain::Gen.with_options("/admin/posts/#{id}/edit", options)
    when "edit_post_path" then Cybertrain::Gen.with_options("/posts/#{id}/edit", options)
    when "new_post_path" then Cybertrain::Gen.with_options("/posts/new", options)
    when "new_post_comment_path" then Cybertrain::Gen.with_options("/posts/#{id}/comments/new", options)
    when "help_url" then Cybertrain::Gen.with_options("https://help.example/", options)
    else raise ArgumentError, "unknown route helper '#{name}'"
    end
  end
end

module RedirectUrlHelpers
  def url_base__routes = Cybertrain.url_root
  def posts_path(options = {}) = Cybertrain::Gen.with_options("/posts", options)
  def posts_url(options = {}) = Cybertrain::Gen.full_url__routes(url_base__routes, posts_path(options), options)

  def post_path(post, options = {})
    Cybertrain::Gen.with_options("/posts/#{Cybertrain::Gen.segment(post)}", options)
  end

  def post_url(post, options = {})
    Cybertrain::Gen.full_url__routes(url_base__routes, post_path(post, options), options)
  end
end

class RedirectHelpers < Cybertrain::Template::Helpers
  include RedirectUrlHelpers

  def url_base__routes = request_base__routes

  def view_url(asked) = url_for(asked)

  def three_urls(post) = "#{post_url(post)} #{route("post_url", [post], {})} #{polymorphic_url(post)}"
end

class Cybertrain::Controller
  include RedirectUrlHelpers
end

class RedirectsController < Cybertrain::Controller
  add_flash_types :warning, "info"

  def controller_path = "redirects"

  # Every form, by the name its test gives.
  def go(form)
    post = RedirectPost.new(5)
    case form
    when "record" then redirect_to post
    when "list" then redirect_to [:admin, post]
    when "symbol" then redirect_to :posts
    when "path" then redirect_to posts_path
    when "url" then redirect_to posts_url
    when "path options" then redirect_to posts_path(page: 2, anchor: "top"), status: :see_other
    when "action" then redirect_to action: :show, id: 1
    when "action query" then redirect_to action: :index, page: 2, status: :see_other
    when "action hash" then redirect_to({ action: :index }, notice: "Saved", status: 303)
    when "action string" then redirect_to action: "show", id: post
    when "controller" then redirect_to controller: "posts", action: :index
    when "controller alone" then redirect_to controller: "/posts"
    when "recall" then redirect_to action: :show, format: :json
    when "glob" then redirect_to action: :file, path: "a/b c"
    when "query" then redirect_to "?page=2"
    when "proc" then redirect_to proc { post_url(post) }, status: 303
    when "proc action" then redirect_to -> { { action: :index } }
    when "proc host" then redirect_to -> { "//evil.example" }
    when "empty" then redirect_to ""
    when "status" then redirect_to post, status: 301
    when "notice" then redirect_to post, notice: "Saved"
    when "all" then redirect_to post, notice: "n", alert: "a", warning: "w", info: "i", flash: { error: "e", "count" => 3 }
    when "nil messages" then redirect_to post, notice: nil, alert: false, status: nil
    when "other host" then redirect_to "https://pay.example/x", allow_other_host: true
    when "hash host" then redirect_to action: :index, host: "evil.example"
    when "hash host allowed" then redirect_to({ action: :index, host: "ok.example" }, allow_other_host: true)
    when "hash protocol" then redirect_to action: :index, protocol: "https"
    when "back" then redirect_back fallback_location: post, notice: "n", status: :see_other
    when "back or" then redirect_back_or_to post, alert: "a"
    when "back or action" then redirect_back_or_to({ action: :index }, status: 303)
    when "back any" then redirect_back_or_to "/x", allow_other_host: true
    when "back bad fallback" then redirect_back_or_to "https://evil.example/", allow_other_host: true
    else refusals(form)
    end
  end

  def refusals(form)
    case form
    when ":back" then redirect_to :back
    when "nil" then redirect_to nil
    when "nothing" then redirect_to
    when "number" then redirect_to 5
    when "empty list" then redirect_to []
    when "option" then redirect_to "/x", success: "Saved"
    when "flash text" then redirect_to "/x", flash: "Saved"
    when "no route" then redirect_to action: :nope
    when "no segment" then redirect_to action: :file
    when "trailing" then redirect_to action: :index, trailing_slash: true
    end
  end

  def to(target)
    redirect_to target
  end

  def allowed(target)
    redirect_to target, allow_other_host: true
  end

  def show = render :links, layout: false
  def cached = render :cached, layout: false
  def hosts = render :hosts, layout: false
  def literals = render :literals, layout: false

  def messages
    flash.now[:notice] = "n"
    flash.now[:warning] = "<w>"
    flash.now[:error] = "e"
    render :messages, layout: false
  end

  def urls
    post = RedirectPost.new(5)
    [url_for(post), url_for([:admin, post]), url_for(action: :index), url_for(action: :index, only_path: true),
     url_for("/as/is"), url_for, url_for(action: :index, host: "h.test", port: 8080, protocol: "https://"),
     polymorphic_path(post, format: :json), polymorphic_url([:admin, post]), polymorphic_path(:posts, page: 1),
     post_url(post), post_url(post, only_path: true), post_url(post, port: 81, params: { "a" => 1 })].join("\n")
  end
end

class RedirectsController
  # What Rails' url_for keeps of `status:`, which is redirect_to's alone.
  def statuses = [url_for(action: :index, status: "open", page: 2), url_for(status: "open", only_path: true)].join(" ")

  # The helpers with a request's own parameters: text keys.
  def from_request(asked)
    post = RedirectPost.new(5)
    [posts_url(asked), posts_path(asked), polymorphic_url(post, asked), edit_polymorphic_url(post, asked)].join("\n")
  end

  # A Hash with text keys, as a permitted one's `to_h`.
  def from_hash(asked) = [url_for(asked), RedirectHelpers.new(self).view_url(asked)].join("\n")

  def polymorphic
    post = RedirectPost.new(5)
    [edit_polymorphic_path(post), edit_polymorphic_path([:admin, post], format: :json), new_polymorphic_path(:post),
     new_polymorphic_path(RedirectPost.new(0)), new_polymorphic_path([post, :comment], page: 1),
     edit_polymorphic_url(post, protocol: "https"), new_polymorphic_url(post), polymorphic_path(post, action: :edit),
     polymorphic_url([post, :comment], action: "new", anchor: "c")].join("\n")
  end

  def port = redirect_to(action: :index, port: 81)
  def schemeless = url_for(action: :index, protocol: "//")
  def nothing_asked = posts_path(trailing_slash: false, subdomain: false, page: 1)
end

class RedirectAdminController < RedirectsController
  def controller_path = "admin/posts"
  def relative = redirect_to(controller: "users")
  def own_warning = redirect_to("/x", warning: "inherited")
end

Cybertrain::DB.connect(":memory:", size: 1)
RedirectRoutes.build
Cybertrain::Views.configure("test/fixtures/views/redirects", cache: true)
Cybertrain::Views.url_resolver = lambda { |name, args, options| RedirectRoutes.path_for(name, args, options) }
Cybertrain::Views.helpers_builder = lambda { |controller| RedirectHelpers.new(controller) }

def redirects_context(host = "example.test", referer = "")
  headers = { "host" => host }
  headers["referer"] = referer unless referer.empty?
  request = Cybertrain::Request.new("GET", "/users/3/redirects/9", headers, "")
  ctx = Cybertrain::Context.new(request)
  ctx.route_params = { "user_id" => "3", "id" => "9" }
  ctx.flash = Cybertrain::Flash.new
  ctx
end

def gone(form, referer = "")
  c = RedirectsController.new(redirects_context("example.test", referer))
  c.process(:show) { |x| x.go(form) }
  "#{c.response.status} #{c.response.header("Location")}"
end

def refused(form)
  gone(form)
rescue ArgumentError => e
  e.message
end

# "302 <location>", or "refused" when it is not this site's.
def sent_to(target, host = "example.test")
  c = RedirectsController.new(redirects_context(host))
  c.process(:show) { |x| x.to(target) }
  "#{c.response.status} #{c.response.header("Location")}"
rescue Cybertrain::UnsafeRedirectError
  "refused"
end

# What the next request finds, "name=message" in the order written.
def messages_of(form)
  c = RedirectsController.new(redirects_context)
  c.process(:show) { |x| x.go(form) }
  %w[notice alert warning info error count].map { |name| "#{name}=#{c.flash.queued_value(name)}" }.join(" ")
end

test "redirect_to takes a record, a list, a route's name, a path and a URL" do
  assert_equal "302 /posts/5", gone("record")
  assert_equal "302 /admin/posts/5", gone("list")
  assert_equal "302 /posts", gone("symbol")
  assert_equal "302 /posts", gone("path")
  assert_equal "302 http://example.test/posts", gone("url")
  assert_equal "303 /posts?page=2#top", gone("path options")
  assert_equal "302 /?page=2", gone("query")
  assert_equal "302 /", gone("empty")
  assert_equal "303 http://example.test/posts/5", gone("proc")
  assert_equal "302 /redirects", gone("proc action")
  assert_raises(Cybertrain::UnsafeRedirectError) { gone("proc host") }
end

test "redirect_to takes an action" do
  assert_equal "302 /users/3/redirects/1", gone("action")
  assert_equal "303 /redirects?page=2", gone("action query")
  assert_equal "303 /redirects", gone("action hash")
  assert_equal "302 /users/3/redirects/5", gone("action string")
  assert_equal "302 /posts", gone("controller")
  assert_equal "302 /posts", gone("controller alone")
  assert_equal "302 /users/3/redirects/9.json", gone("recall")
  assert_equal "302 /files/a/b%20c", gone("glob")
  c = RedirectAdminController.new(redirects_context)
  c.process(:index) { |x| x.relative }
  assert_equal "/admin/users", c.response.header("Location")
end

test "redirect_to's status: and messages" do
  assert_equal "301 /posts/5", gone("status")
  assert_equal "302 /posts/5", gone("nil messages")
  assert_equal "notice=Saved alert= warning= info= error= count=", messages_of("notice")
  assert_equal "notice=n alert=a warning=w info=i error=e count=3", messages_of("all")
  assert_equal "notice= alert= warning= info= error= count=", messages_of("nil messages")
  c = RedirectAdminController.new(redirects_context)
  c.process(:index) { |x| x.own_warning }
  assert_equal "inherited", c.flash.queued_value("warning")
end

test "a view reads the types add_flash_types added" do
  c = RedirectsController.new(redirects_context)
  c.process(:messages) { |x| x.messages }
  assert_equal "n|&lt;w&gt;|e\n", c.response.body
end

test "what redirect_to refuses says what to write" do
  [":back", "nil", "nothing", "number", "empty list", "option", "flash text", "no route", "no segment", "trailing"].each do |form|
    puts "refused #{form}: #{refused(form)}"
  end
end

# What sends a browser elsewhere, or may.
ELSEWHERE = [
  "https://evil.example/x", "http://evil.example", "//evil.example/x", "///evil.example", "////evil.example",
  "/\\evil.example", "\\\\evil.example", "/\\/evil.example", "\\/evil.example", "http:evil.example", "https:/evil.example",
  "http:///evil.example", "http:\\\\evil.example", "http:/\\evil.example", "HTTPS://EVIL.example/", "HtTp://evil.example",
  "http://example.test@evil.example/", "http://example.test:80@evil.example/", "http://user@example.test/",
  "http://evil.example\\@example.test/", "http://evil.example#@example.test/", "http://evil.example?@example.test/",
  "http://example.test.evil.example/", "http://example.testevil.example/", "http://evilexample.test/", "http://example.test./",
  "http://example.test%2eevil.example/", "http://example.test%00.evil.example/", "http://ex\u00e4mple.test/",
  "http://example\u3002test/", "http://xn--exmple-cua.test/", "http://example.test:80evil/", "http://example.test:x/",
  "http://[::1]/", "http://[example.test]/", "http://[::1]example.test/", "http://", "https://?x", "//", "//?x", "/\t/evil.example",
  "/\t\\evil.example", "ht\ttp://evil.example", "\t//evil.example", " //evil.example", " https://evil.example", "/x\ty",
  "/\n/evil.example", "http://example.test\n.evil.example", "/x\r\nSet-Cookie: a=b", "\u0000//evil.example", "/\u007f/evil.example",
  "javascript:alert(1)", "JaVaScRiPt:alert(1)", "data:text/html,x", "mailto:a@example.test", "ftp://example.test/",
  "file:///etc/passwd", "x-app://open", "evil.example", "evil.example/x", "@evil.example", ".evil.example", ":80/x",
  "posts/1", "<b>1", "\u3042"
].freeze

test "redirect_to goes to no other host unless allow_other_host: true" do
  ELSEWHERE.each { |target| assert_equal [target, "refused"], [target, sent_to(target)] }
  c = RedirectsController.new(redirects_context)
  ELSEWHERE.each { |target| assert_equal [target, true], [target, c.url_from(target).nil?] }
  assert_raises(ActionController::Redirecting::UnsafeRedirectError) { gone("hash host") }
  assert_equal "302 http://ok.example/redirects", gone("hash host allowed")
  assert_equal "302 https://example.test/redirects", gone("hash protocol")
  assert_equal "302 https://pay.example/x", gone("other host")
end

test "allow_other_host: true sends no line break and no bare word either" do
  ["/x\r\nSet-Cookie: a=b", "https://pay.example/\n", "evil.example", "@evil.example"].each do |target|
    c = RedirectsController.new(redirects_context)
    assert_raises(Cybertrain::UnsafeRedirectError) { c.process(:show) { |x| x.allowed(target) } }
    assert_nil c.response.header("Location")
  end
end

test "redirect_to goes to this host, whatever its port, scheme or letters" do
  ["/", "/x", "/x//y", "/x?to=//evil.example", "/x?a=\\", "/x#\\", "/.//evil.example", "/x:y", "/@evil.example",
   "http://example.test", "https://example.test/x", "http://EXAMPLE.test/", "HTTP://example.test/", "http://example.test:8080/x",
   "http://example.test:/", "http://example.test?x", "http://example.test#x"].each do |target|
    assert_equal "302 #{target}", sent_to(target)
    assert_equal target, RedirectsController.new(redirects_context).url_from(target)
  end
  assert_equal "302 http://example.test/x", sent_to("http://example.test/x", "example.test:3000")
  assert_equal "302 http://[::1]:3000/x", sent_to("http://[::1]:3000/x", "[::1]:3000")
  assert_equal "refused", sent_to("http://[::2]:3000/x", "[::1]:3000")
end

test "a Host header that is no name makes no host this one" do
  assert_equal "refused", sent_to("http://evil.example/@example.test", "evil.example/@example.test")
  assert_equal "refused", sent_to("http://", "")
  assert_equal "refused", sent_to("http:///x", "")
  assert_equal "302 /x", sent_to("/x", "")
end

test "url_from takes text alone" do
  c = RedirectsController.new(redirects_context)
  [nil, "", ["/x"], 5, { "a" => "/x" }].each { |value| assert_nil c.url_from(value) }
end

test "redirect_back_or_to takes redirect_to's options" do
  assert_equal "303 /posts/5", gone("back")
  assert_equal "303 http://example.test/a?b", gone("back", "http://example.test/a?b")
  assert_equal "302 http://example.test:81/a", gone("back or", "http://example.test:81/a")
  assert_equal "303 /redirects", gone("back or action")
  ELSEWHERE.each { |referer| assert_equal [referer, "302 /posts/5"], [referer, gone("back or", referer)] }
  assert_equal "302 /x", gone("back any")
  assert_equal "302 https://other.example/", gone("back any", "https://other.example/")
  assert_raises(Cybertrain::UnsafeRedirectError) { gone("back bad fallback") }
end

test "url_for, polymorphic_url and a *_url answer the request's host in a controller and a view" do
  puts RedirectsController.new(redirects_context("example.test:3000")).urls
  c = RedirectsController.new(redirects_context("example.test:3000"))
  c.process(:show) { |x| x.show }
  puts c.response.body.split(" ")
end

test "a template's *_url changes the request's own address, not the default one" do
  c = RedirectsController.new(redirects_context("req.example:4000"))
  c.process(:show) { |x| x.hosts }
  puts c.response.body
end

# What a client asked with, as an action hands it to a template.
class RedirectsController
  def asked
    { "action" => "index", "host" => "evil.example", "protocol" => "javascript", "port" => "1", "only_path" => false }
  end

  def view_assigns
    { "post" => RedirectPost.new(5), "asked" => asked, "asked_params" => @request.query_parameters }
  end

  def globs = [url_for(controller: "pages", action: :show, path: "/evil.example/x", only_path: true),
               url_for(controller: "pages", action: :show, path: "///evil.example", only_path: true),
               url_for(controller: "repos", action: :show, owner: "", name: "evil.example", only_path: true)].join(" ")
  def no_scheme = url_for(action: :index, protocol: false)
end

test "the Symbols of a Hash written in a template are the options of an address, a client's keys never" do
  c = RedirectsController.new(redirects_context("req.example:4000"))
  c.process(:show) { |x| x.literals }
  puts c.response.body
  # The parts of an address that came as text are parameters of this site.
  c.response.body.split("\n").each do |line|
    refute line.match?(%r{//evil|"javascript:|:1/})
  end
end

test "a segment of a path is no host" do
  c = RedirectsController.new(redirects_context)
  assert_equal "/evil.example/x /evil.example /evil.example", c.globs
  assert_equal "//example.test/redirects", c.no_scheme
end

test "url_for keeps status:, which redirect_to alone takes out" do
  c = RedirectsController.new(redirects_context)
  c.process(:show) { |x| x.render plain: x.statuses }
  assert_equal "http://example.test/redirects?status=open&page=2 /users/3/redirects/9?status=open", c.response.body
end

# What a client may write to choose the address of a link, or to break it.
ASKED = "host=evil.example&protocol=javascript&port=1&only_path=true&domain=x&trailing_slash=&params=1&format=x&anchor=y&page=2"

test "a request's own parameters are query parameters of a helper, never its host" do
  request = Cybertrain::Request.new("GET", "/?#{ASKED}", {}, "")
  c = RedirectsController.new(redirects_context("req.example:4000"))
  puts c.from_request(request.query_parameters)
  asked = { "action" => "index", "host" => "evil.example", "protocol" => "javascript", "port" => "1", "domain" => "x", "page" => "2" }
  puts c.from_hash(asked)
end

test "edit_polymorphic_path, new_polymorphic_path and action:" do
  puts RedirectsController.new(redirects_context("req.example:4000")).polymorphic
end

test "port:, a page's own scheme and options that ask for nothing" do
  c = RedirectsController.new(redirects_context)
  assert_equal "//example.test/redirects", c.schemeless
  assert_equal "/posts?page=1", c.nothing_asked
  c.process(:show) { |x| x.port }
  assert_equal "http://example.test:81/redirects", c.response.header("Location")
end

test "bytes that are no text are no host of this site" do
  ["http://\xff/", "http://example.test\xff/", "//\xff"].each do |target|
    assert_equal "refused", sent_to(target)
    assert_nil RedirectsController.new(redirects_context).url_from(target)
    assert_equal "302 /posts/5", gone("back or", target)
  end
end

test "a cached fragment, and what answers no request, keep Cybertrain.url_root" do
  Cybertrain.config.perform_caching = true
  c = RedirectsController.new(redirects_context("first.example"))
  c.process(:cached) { |x| x.cached }
  assert_equal "http://localhost:3000/posts/5 http://first.example/posts/5\n", c.response.body
  three = "http://localhost:3000/posts/5 http://localhost:3000/posts/5 http://localhost:3000/posts/5"
  assert_equal three, RedirectHelpers.new(nil).three_urls(RedirectPost.new(5))
end

test "a Host header that is no name is in no URL" do
  ["evil.example/@example.test", "a b", "x\"y", "evil.example?x", "u@evil.example", ""].each do |host|
    assert_equal "http://localhost:3000/posts", RedirectsController.new(redirects_context(host)).posts_url
  end
end

test "Cybertrain.url_root, once set, is every URL's, and its host this application's" do
  Cybertrain.url_root = "https://blog.example"
  c = RedirectsController.new(redirects_context("forged.example"))
  assert_equal "https://blog.example/posts", c.posts_url
  assert_equal "https://blog.example/posts/5", c.url_for(RedirectPost.new(5))
  c.process(:show) { |x| x.show }
  refute c.response.body.include?("forged.example")
  assert_equal "302 https://blog.example/posts", gone("url")
  assert_equal "302 https://blog.example/x", sent_to("https://blog.example/x")
  assert_equal "refused", sent_to("https://blog.example.evil.example/x")
end
Cybertrain::Test.run!
