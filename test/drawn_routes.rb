require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/middleware/health_check"
# cybertrain-test: standalone -- its gen/routes.rb defines the Gen::Routes that other fixtures define too (D143)
require_relative "fixtures/drawn_routes/gen/routes"

# A server's side of the single routes, patterns and blocks of
# test/fixtures/drawn_routes/config/routes.rb (docs/design.md D272): what
# each route takes, the parameters it gives, and the paths its helpers write.

# As config/routes.rb of the fixture defines them; an application has them
# in a file that both load.
class LevelConstraint
  def initialize(name, low:)
    @name = name
    @low = low
  end

  def matches?(request) = request.header(@name).to_i >= @low
end

module Openings
  def self.open?(request) = request.header("x-open") == "yes"
end

class Mover
  def initialize(place) = (@place = place)
  def call(params, _request) = "/#{@place}/#{params[:id]}.#{params[:format]}"
end

class DrawnController < Cybertrain::Controller
  def index = render(plain: "index")
  def nick = render(plain: "nick #{params[:nick]}")
  def picture = render(plain: "picture #{params[:nick]} #{params[:id]}")
  def archive = render(plain: "archive #{params[:year]} #{params[:month]}")
  def list = render(plain: "list #{params[:page]} #{params[:kind]} #{params[:q]}")
  def about = render(plain: "about #{params[:locale].inspect}")
  def edit_file = render(plain: "edit #{params[:path]}")
  def file = render(plain: "file #{params[:path]}")
  def always = render(plain: "always #{params[:format]}")
  def report = render(plain: "report #{params[:format]}")
  def any = render(plain: "any #{request.request_method}")
  def some = render(plain: "some #{request.request_method}")
  def inside = render(plain: "inside")
  def level = render(plain: "level")
  def open = render(plain: "open")
  def beta = render(plain: "beta")
  def even = render(plain: "even #{params[:id]}")
end

class DrawnArticle < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted! if id > 0
  end

  def model_name = "DrawnArticle"

  def read_attribute(name)
    case name
    when :id then @id
    end
  end
end

class DrawnArticlesController < Cybertrain::Controller
  def index = redirect_to(DrawnArticle.new(4))

  def show
    one = DrawnArticle.new(4)
    lines = [drawn_article_path(one), drawn_article_path(one, locale: "en"), drawn_article_path(one, locale: nil),
             drawn_article_url(one), drawn_articles_path, about_path, url_for(action: :index), url_for(one),
             url_for(action: :show), polymorphic_path(one, locale: "en"), edit_polymorphic_path(one, locale: nil)]
    render(plain: lines.join("\n"))
  end

  def edit = render(:edit, layout: false, locals: { "article" => DrawnArticle.new(4) })
end

class DrawnHelpers < Cybertrain::Template::Helpers
  include ::Gen::UrlHelpers

  def url_base__routes = request_base__routes
  def recall__routes = request_recall__routes
  def path_of(record) = url_for(record)
end

class Helpers
  include ::Gen::UrlHelpers
end

Cybertrain::Views.configure("test/fixtures/views/drawn_routes", cache: true)
Cybertrain::Views.url_resolver = Gen::Routes.url_resolver
Cybertrain::Views.helpers_builder = lambda { |controller| DrawnHelpers.new(controller) }

def client
  Cybertrain::Test::Client.new(Gen::Routes.build(Cybertrain::Router.new))
end

def asked(path, headers = {})
  response = client.get(path, headers)
  location = response.header("Location").to_s
  location.empty? ? "#{response.status} #{response.body}" : "#{response.status} #{location}"
end

test "text beside a segment" do
  assert_equal "200 nick ann_1", asked("/@ann_1")
  assert_equal "200 nick ann", asked("/%40ann")
  assert_equal "404", asked("/@Ann")[0, 3]
  assert_equal "404", asked("/@")[0, 3]
  assert_equal "200 picture ann ab", asked("/@ann/ab.png")
  assert_equal "200 picture \u00e9 a/b", asked("/@%C3%A9/a%2Fb.png")
  assert_equal "404", asked("/@ann/a.gif")[0, 3]
  assert_equal "200 archive 2024 05", asked("/archive/2024-05")
  assert_equal "404", asked("/archive/2024-5")[0, 3]
end

test "optional parts, and defaults a query does not change" do
  assert_equal "200 list 1 all ", asked("/list")
  assert_equal "200 list 7 all ", asked("/list/7")
  assert_equal "200 list 1 all x", asked("/list?kind=mine&page=9&q=x")
  assert_equal "200 about nil", asked("/about")
  assert_equal "200 about \"ja\"", asked("/ja/about")
  assert_equal "404", asked("/fr/about")[0, 3]
end

test "globs before other text, and the first route drawn wins" do
  assert_equal "200 edit a/b", asked("/files/a/b/edit")
  assert_equal "200 edit edit", asked("/files/edit/edit")
  assert_equal "200 file edit", asked("/files/edit")
  assert_equal "200 file a/b", asked("/files/a/b.txt")
end

test "an extension that is asked for, or given" do
  assert_equal "200 always csv", asked("/always.csv")
  assert_equal "404", asked("/always")[0, 3]
  assert_equal "200 report json", asked("/report")
  assert_equal "200 report json", asked("/report.json?format=xml")
  assert_equal "404", asked("/report.xml")[0, 3]
end

test "match: every verb, or some" do
  c = client
  assert_equal %w[GET POST PATCH PUT DELETE].map { |verb| "any #{verb}" },
               [c.get("/any"), c.post("/any"), c.patch("/any"), c.put("/any"), c.delete("/any")].map(&:body)
  assert_equal "some GET", c.get("/some").body
  assert_equal "some POST", c.post("/some").body
  assert_equal 404, c.delete("/some").status
end

test "what is asked of the request" do
  assert_equal "404", asked("/inside")[0, 3]
  assert_equal ["404", "200"], [asked("/level", { "x-level" => "2" })[0, 3], asked("/level", { "x-level" => "3" })[0, 3]]
  assert_equal ["404", "200"], [asked("/open")[0, 3], asked("/open", { "x-open" => "yes" })[0, 3]]
  assert_equal ["404", "200"], [asked("/beta")[0, 3], asked("/beta", { "x-beta" => "1" })[0, 3]]
  assert_equal ["404", "200"], [asked("/keyed/3")[0, 3], asked("/keyed/3?key=3&id=4")[0, 3]]
  assert_equal "404", asked("/signed_in")[0, 3]
  assert_equal ["404", "200"], [asked("/even/3")[0, 3], asked("/even/4")[0, 3]]
end

test "redirects: of segments, of parts and by a block" do
  puts asked("/posts/5"), asked("/posts/a%2Fb%3Fc"), asked("/gone/a/b"), asked("/wide?q=1"), asked("/by/ANN")
  # No value of a request is another host.
  puts asked("/gone/%2F%2Fevil.example")
  puts assert_raises("Cybertrain::UnsafeRedirectError") { asked("/by/x%0D%0AX-Y:1") }
end

test "a redirect knows the extension and the defaults" do
  puts asked("/typed/1.json"), asked("/typed/1"), asked("/told/1.json"), asked("/moved/7.csv")
  assert_equal ["200", "404", "404"], [asked("/kind/2.json")[0, 3], asked("/kind/2")[0, 3], asked("/kind/2.xml")[0, 3]]
end

test "a redirect to another scheme or host keeps the port only where it is one's own" do
  plain = { "Host" => "www.example.com" }
  puts asked("/secure?x=1", plain), asked("/secure", { "Host" => "localhost:3000" })
  puts asked("/hosted?x=1", plain), asked("/hosted", { "Host" => "localhost:3000" })
end

test "a block leaves the host by a whole address only" do
  puts asked("/whole/ann"), asked("/raw/a/b"), asked("/ja/old/x")
  ["/raw/%2Fevil.example", "/raw/%5Cevil.example", "/raw/%09%2Fevil.example", "/old/evil.example", "/whole/evil%5C"].each do |path|
    puts assert_raises("Cybertrain::UnsafeRedirectError") { asked(path) }
  end
end

test "HEAD where a constraint asks for GET" do
  statuses = %w[GET HEAD POST].map do |verb|
    ctx = Cybertrain::Context.new(Cybertrain::Request.new(verb, "/verb", {}, "", "127.0.0.1"))
    Gen::Routes.build(Cybertrain::Router.new).call(ctx)
    ctx.response.status
  end
  assert_equal [200, 200, 404], statuses
end

test "several globs of a long path" do
  assert_equal "200 file a", asked("/pair/a/x/b/x/c/y")
  assert_equal "404", asked("/pair#{"/x" * 3000}")[0, 3]
  assert_equal "200 file x", asked("/pair#{"/x" * 3000}/y")
end

test "the health check by Rails' name" do
  assert_equal "503 database unavailable", asked("/up")
end

test "the helpers write what the routes take" do
  h = Helpers.new
  puts h.nick_path("ann"), h.nick_path(nick: "ann", page: 2), h.nick_url("ann"), h.picture_path("\u00e9", "a/b?c")
  puts h.archive_path(2024, "05"), h.list_path, h.list_path(3), h.list_path(page: 3, q: "a b"), h.about_path, h.about_path("ja")
  puts h.edit_file_path("a/b c"), h.always_path(:csv), h.homepage_url, h.profile_path("ann", tab: "all"), h.profile_url("ann")
  puts h.rails_health_check_path
  puts assert_raises("ArgumentError") { h.nick_path }
  puts assert_raises("ArgumentError") { h.nick_path("Ann") }
  puts assert_raises("ArgumentError") { h.archive_path(2024) }
end

test "a part of the path that the request's own page fills" do
  puts asked("/ja/drawn_articles/9"), asked("/drawn_articles/9")
  puts asked("/ja/drawn_articles"), asked("/drawn_articles")
  puts asked("/ja/drawn_articles/9/edit"), asked("/drawn_articles/9/edit")
  # No request: a mail, a job, the console.
  assert_equal ["/drawn_articles/4", "/ja/drawn_articles/4"],
               [Helpers.new.drawn_article_path(4), Helpers.new.drawn_article_path(4, locale: "ja")]
  assert_equal "/drawn_articles/4", DrawnHelpers.new(nil).path_of(DrawnArticle.new(4))
end

test "a url by its action" do
  Gen::Routes.build(Cybertrain::Router.new)
  one = { "nick" => "x", "id" => "7" }
  puts Cybertrain::Gen.action_path__routes({ action: "picture", id: 9, size: "big" }, "drawn", "picture", one)
  puts Cybertrain::Gen.action_path__routes({ action: "list" }, "drawn", "index", one)
  puts Cybertrain::Gen.action_path__routes({ action: "list", page: 4 }, "drawn", "index", one)
  puts Cybertrain::Gen.action_path__routes({ action: "about", locale: "en" }, "drawn", "index", one)
  puts Cybertrain::Gen.action_path__routes({ action: "nick", nick: "ann" }, "drawn", "index", one)
  puts Cybertrain::Gen.action_path__routes({ controller: "drawn", action: "archive", year: "2024", month: "05" }, "x", "y", one)
  puts assert_raises("ArgumentError") { Cybertrain::Gen.action_path__routes({ action: "archive" }, "drawn", "index", one) }
end

Cybertrain::Test.run!
