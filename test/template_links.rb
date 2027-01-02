require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/session"
require "cybertrain/form_object"
require "cybertrain/http/query"

# The links and one-button forms of templates with what
# test/fixtures/rails_views has not: records, the routes of the application,
# the request, the session's token and what a client may have sent
# (docs/design.md D271). The HTML is what Rails 8.1 writes unless a test says
# otherwise.
class LinkPost < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted! if id > 0
  end

  # As destroy leaves it.
  def gone!
    @persisted = false
    @destroyed__record = true
  end

  def model_name = "Post"
  def to_s = "Post <#{id}>"

  def read_attribute(name)
    name == :id ? @id : nil
  end
end

class LinkSearch < Cybertrain::FormObject
  def model_name = "Search"
end

def link_routes(name, args, options)
  ids = args.map { |arg| Cybertrain::Gen.param(arg) }
  path = case name
         when "posts_path" then "/posts"
         when "searches_path" then "/searches"
         when "post_path" then "/posts/#{ids[0]}"
         when "edit_post_path" then "/posts/#{ids[0]}/edit"
         when "admin_post_path" then "/admin/posts/#{ids[0]}"
         when "post_posts_path" then "/posts/#{ids[0]}/posts"
         else raise ArgumentError, "unknown route helper '#{name}'"
         end
  Cybertrain::Gen.with_options(path, options)
end

Cybertrain::Views.url_resolver = ->(name, args, options) { link_routes(name, args, options) }
Cybertrain::Gen.action_route__routes("cybertrain/controller#index", "/start")
Cybertrain::Gen.action_route__routes("posts#index", "/posts")
Cybertrain::Gen.action_route__routes("posts#show", "/posts/:id")

def gone_post
  post = LinkPost.new(7)
  post.gone!
  post
end

def link_env
  env = {}
  env["post"] = LinkPost.new(7)
  env["draft"] = LinkPost.new(0)
  env["gone"] = gone_post
  env["search"] = LinkSearch.new
  env["sent"] = { "method" => "delete", "host" => "evil.example", "class" => "c" }
  env["asked"] = Cybertrain::Params.of_hash({ "action" => "index", "controller" => "posts", "host" => "evil.example" })
  env["allowed"] = Cybertrain::Params.of_hash({ "action" => "index", "controller" => "posts", "host" => "evil.example" }).permit!
  env
end

def links_with(helpers, src)
  template = Cybertrain::Template::Template.parse(src, "t")
  Cybertrain::Template::Interpreter.new(helpers).render(template, link_env)
end

# A page whose request had this query string.
def asked_page(query)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/posts?#{query}", { "host" => "example.test" }, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "tok" })
  ctx.params = Cybertrain::Query.parse(query)
  Cybertrain::Template::Helpers.new(Cybertrain::Controller.new(ctx))
end

def links(src) = links_with(Cybertrain::Template::Helpers.new(nil), src)

def links_error(src)
  assert_raises("Cybertrain::Template::RuntimeError") { links(src) }
end

# The helpers of a request with a session.
def link_page(headers = {})
  sent = { "host" => "example.test" }
  headers.each { |name, value| sent[name] = value }
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/posts?page=2", sent, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "tok" })
  Cybertrain::Template::Helpers.new(Cybertrain::Controller.new(ctx))
end

def from_text(name)
  "t:1: the option #{name} must not come from text: write '#{name}: value', with a Symbol"
end

LINK_TOKEN = "<input type=\"hidden\" name=\"authenticity_token\" value=\"tok\">"

test "the address of a link is a record, a list, an action or the request's page" do
  assert_equal "<a href=\"/posts/7\">Post &lt;7&gt;</a>", links("<%= link_to post %>")
  assert_equal "<a href=\"/posts/7\">Post &lt;7&gt;</a>", links("<%= link_to post, {} %>")
  assert_equal "<a href=\"/posts/7\" class=\"c\">x</a>", links("<%= link_to post, class: \"c\" do %>x<% end %>")
  assert_equal "<a href=\"/posts/7/edit\">x</a>", links("<%= link_to \"x\", [:edit, post] %>")
  assert_equal "<a href=\"/posts/7/posts\">x</a>", links("<%= link_to \"x\", [post, draft] %>")
  assert_equal "<a href=\"/admin/posts/7\" class=\"c\">x</a>", links("<%= link_to [:admin, post], class: \"c\" do %>x<% end %>")
  assert_equal "<a href=\"/searches\">x</a>", links("<%= link_to \"x\", search %>")
  assert_equal "<a href=\"/posts/3?page=2\" class=\"c\">x</a>",
               links("<%= link_to \"x\", { controller: :posts, action: :show, id: 3, page: 2 }, class: \"c\" %>")
  assert_equal "<a href=\"/posts?page=2\">x</a>", links("<%= link_to \"x\", controller: :posts, action: :index, page: 2 %>")
  assert_equal "<a href=\"/posts\">x</a>", links("<%= link_to controller: :posts do %>x<% end %>")
  assert_equal "<a href=\"/posts\" data-remote=\"true\">x</a>", links("<%= link_to \"x\", { controller: :posts, remote: true } %>")
  assert_equal "<a href=\"/start\">x</a><a href=\"/start\" class=\"c\">y</a><a href=\"/start\">z</a>",
               links_with(link_page, "<%= link_to \"x\" %><%= link_to \"y\", nil, class: \"c\" %><%= link_to do %>z<% end %>")
end

test "a record without a row is its collection" do
  assert_equal "<a href=\"/posts\">x</a><a href=\"/posts?page=2\">y</a>",
               links("<%= link_to \"x\", draft %><%= link_to \"y\", polymorphic_path(draft, page: 2) %>")
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/posts\"><button type=\"submit\">x</button></form>",
               links("<%= button_to \"x\", draft %>")
  # Rails asks persisted?, which a destroyed record is not either.
  assert_equal "<a href=\"/posts\">x</a><a href=\"/posts/7/posts\">y</a>",
               links("<%= link_to \"x\", gone %><%= link_to \"y\", [post, gone] %>")
  assert_equal "/posts", Cybertrain::Template::Helpers.new(nil).record_path__render(LinkPost.new(0))
end

test "a record without a row has no page to edit, as in Rails" do
  message = assert_raises(StandardError) { links("<%= edit_polymorphic_path(draft) %>") }
  assert_includes message, "edit_posts_path"
  assert_equal "/posts/7/edit", links("<%= edit_polymorphic_path(post) %>")
end

test "data_confirm: is data-confirm on a link and on a button" do
  assert_equal "<a href=\"/\" data-confirm=\"Sure?\">x</a>", links("<%= link_to \"x\", \"/\", data_confirm: \"Sure?\" %>")
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/\"><button data-confirm=\"Sure?\" type=\"submit\">x</button></form>",
               links("<%= button_to \"x\", \"/\", data_confirm: \"Sure?\" %>")
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/\"><button type=\"submit\">x</button></form>",
               links("<%= button_to \"x\", \"/\", data_confirm: nil %>")
end

test ":back is the page before, when the browser names a web address" do
  src = "<%= link_to \"x\", :back %>"
  assert_equal "<a href=\"https://a.example/?b&amp;c\">x</a>", links_with(link_page({ "referer" => "https://a.example/?b&c" }), src)
  ["javascript:alert(1)", " javascript:alert(1)", "java\tscript:x", "data:text/html,x", "//a.example", ""].each do |from|
    assert_equal "<a href=\"javascript:history.back()\">x</a>", links_with(link_page({ "referer" => from }), src)
  end
end

test "the conditions take what link_to takes" do
  assert_equal "<a href=\"/posts/7\">x</a>", links("<%= link_to_if true, \"x\", post %>")
  assert_equal "<a href=\"/posts\">x</a>", links("<%= link_to_unless false, \"x\", controller: :posts %>")
  assert_equal "Post &lt;7&gt;", links("<%= link_to_if false, post %>")
  page = link_page
  assert_equal "x", links_with(page, "<%= link_to_unless_current \"x\", posts_path, class: \"c\" %>")
  assert_equal "x", links_with(page, "<%= link_to_unless_current \"x\", { controller: \"/posts\" } %>")
  assert_equal "<i>x</i>", links_with(page, "<%= link_to_unless_current(\"x\", posts_path) { |name| tag.i(name) } %>")
  assert_equal "<a href=\"/posts/7\" rel=\"up\">x</a>", links_with(page, "<%= link_to_unless_current \"x\", post, rel: \"up\" %>")
end

test "an argument too many, or one of another kind, is refused" do
  wrong = "t:1: wrong number of arguments for 'link_to'"
  named = "it takes a name, an address and attributes"
  assert_equal "#{wrong} (given 0): #{named}", links_error("<%= link_to %>")
  assert_equal "#{wrong} (given 4): #{named}", links_error("<%= link_to \"x\", \"/\", { class: \"a\" }, id: \"b\" %>")
  assert_equal "#{wrong} (given 3): it takes an address and its attributes, with a block for the text",
               links_error("<%= link_to \"x\", \"/\", class: \"a\" do %>y<% end %>")
  assert_equal "t:1: link_to takes its attributes as a Hash, got /", links_error("<%= link_to \"x\", \"/\" do %>y<% end %>")
  assert_equal "t:1: button_to takes its attributes as a Hash, got post", links_error("<%= button_to \"x\", \"/\", :post %>")
  assert_equal "t:1: button_to takes the attributes of its form as a Hash, got form: f", links_error("<%= button_to \"x\", \"/\", form: \"f\" %>")
  assert_equal "t:1: wrong number of arguments for 'mail_to' (given 3, expected 1..2)",
               links_error("<%= mail_to \"a\", \"b\", { class: \"c\" }, id: \"d\" %>")
  assert_equal "t:1: wrong number of arguments for 'link_to_if' (given 1)", links_error("<%= link_to_if true %>")
end

test "method: of button_to is the record's own, else post, and no browser sends another" do
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/posts/7\"><input type=\"hidden\" name=\"_method\" value=\"patch\">" \
               "<button type=\"submit\">x</button></form>", links("<%= button_to \"x\", post %>")
  assert_equal links("<%= button_to \"x\", \"/admin/posts/7\", method: :patch %>"), links("<%= button_to \"x\", [:admin, post] %>")
  assert_equal links("<%= button_to \"x\", \"/posts\" %>"), links("<%= button_to \"x\", { controller: :posts } %>")
  assert_equal links("<%= button_to \"x\", \"/searches\" %>"), links("<%= button_to \"x\", search %>")
  assert_equal links("<%= button_to \"x\", \"/posts/7\", method: :delete %>"), links("<%= button_to post, method: \"DELETE\" do %>x<% end %>")
  # Rails writes `class` twice here.
  assert_equal "<form class=\"a\" method=\"post\" action=\"/\"><button type=\"submit\">x</button></form>",
               links("<%= button_to \"x\", \"/\", form: { \"class\" => \"a\", method: \"get\", \"action\" => \"/b\" }, form_class: \"c\" %>")
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/\"><button type=\"submit\">x</button>" \
               "<input type=\"hidden\" name=\"id\" value=\"7\"></form>", links("<%= button_to \"x\", \"/\", params: { id: post } %>")
  assert_equal "t:1: unable to convert unpermitted parameters to hash", links_error("<%= button_to \"x\", \"/\", params: asked %>")
end

test "the session's token is in a form of this site alone" do
  page = link_page
  button = "<button type=\"submit\">x</button>"
  ["/go", "", "?a=//b.example", "go", "#x", "https://example.test/a", "http://EXAMPLE.test:81/"].each do |url|
    assert_equal "<form class=\"button_to\" method=\"post\" action=\"#{url}\">#{button}#{LINK_TOKEN}</form>",
                 links_with(page, "<%= button_to \"x\", \"#{url}\" %>")
  end
  ["https://other.example/", "//other.example/", "/\\\\other.example", "\\\\\\\\other.example", " https://other.example",
   "https://example.test@other.example/", "https://example.test.other.example/", "https:other.example", "javascript:x()",
   "ht\ttps://other.example"].each do |url|
    refute links_with(page, "<%= button_to \"x\", \"#{url}\" %><%= form_with(url: \"#{url}\") do |f| %><% end %>").include?("tok"), url
  end
  refute links_with(page, "<%= button_to \"x\", raw(\"&#47;&#47;other.example/\") %>").include?("tok")
  assert_includes links_with(page, "<%= button_to \"x\", raw(\"/a?b&amp;c\") %>"), "action=\"/a?b&amp;c\">#{button}#{LINK_TOKEN}"
  refute links_with(page, "<%= button_to \"x\", \"/\", authenticity_token: false %><%= button_to \"x\", \"/\", method: :get %>").include?("tok")
  assert_includes links_with(page, "<%= button_to \"x\", \"/\", authenticity_token: true, method: :delete %>"), "#{button}#{LINK_TOKEN}"
  # formaction: is where the button posts instead.
  refute links_with(page, "<%= button_to \"x\", \"/\", formaction: \"https://other.example/\" %>").include?("tok")
  refute links_with(page, "<%= button_to \"x\", \"https://other.example/\", formaction: \"/\" %>").include?("tok")
  assert_includes links_with(page, "<%= button_to \"x\", \"/\", formaction: \"/b\" %>"), LINK_TOKEN
  # The names of attributes have no case in HTML.
  refute links_with(page, "<%= button_to \"x\", \"/\", **{ \"formAction\" => \"https://other.example/\" } %>").include?("tok")
  refute links_with(page, "<%= button_to \"x\", \"/\", { \"FORMACTION\" => \"//other.example/\" } %>").include?("tok")
  refute links_with(page, "<%= button_to \"x\", \"/\", formaction: \"/b\", \"formAction\" => \"//other.example/\" %>").include?("tok")
  refute links_with(page, "<%= button_to \"x\", \"/\", \"formAction\" => \"//other.example/\", formaction: \"/b\" %>").include?("tok")
  assert_equal links_with(page, "<%= button_to \"x\", \"/\" %>"),
               links_with(page, "<%= button_to \"x\", \"/\", form: { \"ACTION\" => \"https://other.example/\", \"Method\" => \"get\" } %>")
  assert_includes links_with(page, "<%= button_to \"x\", \"/\", form: { \"CLASS\" => \"c\" } %>"), "<form class=\"c\" method"
  assert_equal "<form class=\"button_to\" method=\"post\">#{button}#{LINK_TOKEN}</form>",
               links_with(page, "<%= button_to \"x\", false, form: { \"Action\" => \"https://other.example/\" } %>")
  # Of this site, and still without a token: see own_token__links.
  [" /x", "/x\\\\y", "https://www.example.test/"].each do |url|
    refute links_with(page, "<%= button_to \"x\", \"#{url}\" %>").include?("tok"), url
  end
  # One that the template gives goes where the template says.
  assert_includes links_with(page, "<%= button_to \"x\", \"https://other.example/\", authenticity_token: \"own\\\"\" %>"),
                  "name=\"authenticity_token\" value=\"own&quot;\">"
end

test "the token follows the address as it is written, whatever value it was" do
  page = link_page
  elsewhere = [
    "[\"https://other.example/\"]", "[[\"https://other.example/\"]]", "[raw(\"https://other.example/\")]", "[nil, \"//other.example/\"]",
    "[\"https:\", \"//other.example/\"]", "[:\"//other.example/\"]", "/https:\\/\\/other.example/", "[\"/\\\\other.example/\"]",
    "raw(\"&#47;&#47;other.example/\")", "raw(\"/&#47;other.example/\")", "[raw(\"/&sol;other.example/\")]", "raw(\"/&#x2f;other.example/\")",
    "raw(\"https&colon;//other.example/\")", "[raw(\"/&Tab;/other.example/\")]"
  ]
  elsewhere.each do |value|
    html = links_with(page, "<%= button_to \"x\", \"/\", formaction: #{value} %>")
    assert_includes html, " formaction=\""
    refute html.include?("tok"), html
    refute links_with(page, "<%= button_to \"x\", \"/\", \"formAction\" => #{value} %>").include?("tok"), value
    refute links_with(page, "<%= button_to \"x\", \"/\", { \"FORMACTION\" => #{value}, formaction: \"/b\" } %>").include?("tok"), value
  end
  assert_includes links_with(page, "<%= button_to \"x\", \"/\", formaction: [\"https://other.example/\"] %>"),
                  "<button formaction=\"https://other.example/\" type=\"submit\">x</button></form>"
  ["[\"/b\"]", "[[\"/b\"], \"c\"]", "[raw(\"/b?c&amp;d\")]", "raw(\"/b&amp;c\")", "\"/b&c'd\"", "\"/b?c=&#47;&d\"", "/go/", ":go",
   "[\"https://example.test/a\"]", "false", "nil", "[]"].each do |value|
    assert_includes links_with(page, "<%= button_to \"x\", \"/\", formaction: #{value} %>"), LINK_TOKEN
  end
  # No other key of the form: is an address, and a list is no address of its own.
  assert_includes links_with(page, "<%= button_to \"x\", \"/b\", form: { \"Action\" => [\"https://other.example/\"], action: [\"//other.example/\"] } %>"),
                  "<form class=\"button_to\" method=\"post\" action=\"/b\"><button"
  ["button_to \"x\", [\"https://other.example/\"]", "form_with(url: [\"https://other.example/\"]) { |f| }"].each do |call|
    shown = assert_raises("Cybertrain::Template::RuntimeError") { links_with(page, "<%= #{call} %>") }
    assert_equal "t:1: url_for expects records in a nested route", shown
  end
  refute links_with(page, "<%= form_with(url: raw(\"//other.example/\")) do |f| %><% end %>").include?("tok")
  # form_with keeps the entities of an address marked as HTML, as Rails does.
  assert_equal "<form action=\"&#47;&#47;a\" accept-charset=\"UTF-8\" method=\"post\"></form>",
               links_with(page, "<%= form_with(url: raw(\"&#47;&#47;a\")) do |f| %><% end %>")
  refute page.button_to_path("x", "/", { formaction: ["https://other.example/"] }).to_s.include?("tok")
  refute page.button_to_path("x", "https://other.example/", { id: "i" }).to_s.include?("tok")
  assert_includes page.button_to_path("x", "/", { formaction: ["/b"] }).to_s, LINK_TOKEN
end

test "a list that a client sent as an address gets no token" do
  src = "<%= button_to \"x\", \"/\", formaction: params[:to] %>"
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/\"><button formaction=\"https://evil.example/\" type=\"submit\">x</button></form>",
               links_with(asked_page("to[]=https://evil.example/"), src)
  refute links_with(asked_page("to=https://evil.example/"), src).include?("tok")
  assert_includes links_with(asked_page("to[]=/b"), src), LINK_TOKEN
end

test "an attribute with two ways to name it is written once" do
  both = "data_confirm: \"a\", \"data-confirm\" => \"b\""
  assert_equal "<a href=\"/\" data-confirm=\"a\">x</a>", links("<%= link_to \"x\", \"/\", #{both} %>")
  button = "<form class=\"button_to\" method=\"post\" action=\"/\"><button data-confirm=\"a\" type=\"submit\">x</button></form>"
  assert_equal button, links("<%= button_to \"x\", \"/\", #{both} %>")
  assert_equal button, links("<%= button_to \"x\", \"/\", \"data-confirm\" => \"b\", data_confirm: \"a\" %>")
  assert_equal button, links("<%= button_to \"x\", \"/\", data_confirm: nil, \"data-confirm\" => \"a\" %>")
  form = "<form class=\"button_to\" method=\"post\" action=\"/\" data-remote=\"true\"><button type=\"submit\">x</button></form>"
  assert_equal form, links("<%= button_to \"x\", \"/\", remote: true, form: { data: { remote: true } } %>")
  assert_equal form, links("<%= button_to \"x\", \"/\", remote: true, form: { \"data\" => { \"remote\" => false } } %>")
  assert_equal form, links("<%= button_to \"x\", \"/\", form: { data: { remote: true } } %>")
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/\" data-a-b=\"1\" data-remote=\"true\"><button type=\"submit\">x</button></form>",
               links("<%= button_to \"x\", \"/\", remote: true, form: { data: { a_b: 1, remote: true } } %>")
  assert_equal "<form class=\"button_to\" method=\"post\" action=\"/posts\"><button data-remote=\"true\" type=\"submit\">x</button></form>",
               links("<%= button_to \"x\", { controller: :posts, remote: true }, data: { remote: true } %>")
end

test "text names an attribute and no option of a link or a button" do
  assert_equal from_text("method"), links_error("<%= link_to \"x\", \"/\", sent %>")
  assert_equal from_text("method"), links_error("<%= link_to \"x\", \"/\", **sent %>")
  assert_equal from_text("method"), links_error("<%= link_to \"/\", **sent do %>x<% end %>")
  assert_equal from_text("method"), links_error("<% k = \"method\" %><%= link_to \"x\", \"/\", { \"\#{k}\": \"delete\" } %>")
  assert_equal from_text("method"), links_error("<%= link_to_if true, \"x\", \"/\", **sent %>")
  %w[method remote params form form_class authenticity_token].each do |name|
    assert_equal from_text(name), links_error("<% o = { \"#{name}\" => \"x\" } %><%= button_to \"x\", \"/\", o %>")
    assert_equal from_text(name), links_error("<% o = { \"#{name}\" => \"x\" } %><%= button_to \"/\", **o do %>x<% end %>")
  end
  assert_equal "<a href=\"/\" form=\"x\" host=\"h\">x</a>", links("<% o = { \"form\" => \"x\", \"host\" => \"h\" } %><%= link_to \"x\", \"/\", **o %>")
  # Where the keywords are the address, they have the rule of one.
  assert_equal from_text("host"), links_error("<% o = { \"host\" => \"evil.example\" } %><%= link_to \"x\", **o %>")
  assert_equal from_text("class"), links_error("<% a = [\"/\"] %><% o = { \"class\" => \"c\" } %><%= link_to \"x\", *a, **o %>")
  assert_equal "<a href=\"/\" class=\"c\">x</a>", links("<% a = [\"/\"] %><%= link_to \"x\", *a, class: \"c\" %>")
end

test "the parameters of a request are an address once they are permitted, without a host" do
  assert_equal "<a href=\"/posts?host=evil.example\">x</a>", links("<%= link_to \"x\", allowed %>")
  assert_equal "t:1: url_for takes no parameters of the request: name the ones to keep with permit", links_error("<%= link_to \"x\", asked %>")
end

test "link_to_path and button_to_path take the same options" do
  helpers = Cybertrain::Template::Helpers.new(nil)
  assert_equal "<a href=\"/a\" target=\"_blank\" rel=\"nofollow\" data-method=\"put\">x</a>",
               helpers.link_to_path("x", "/a", { target: "_blank", method: :put }).to_s
  assert_equal "<form class=\"c\" method=\"post\" action=\"/a\"><button id=\"i\" type=\"submit\">x</button></form>",
               helpers.button_to_path("x", "/a", { id: "i", form_class: "c" }).to_s
end

Cybertrain::Test.run!
