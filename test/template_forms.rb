require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/session"
require "cybertrain/form_object"

# form_with, form_for, form_tag, fields_for and fields with what
# test/fixtures/rails_views has not: the session's token, the page of the
# request, form objects, what a client may have sent (docs/design.md D271) and
# what is refused.
class FormPost < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted! if id > 0
  end

  def model_name = "Post"

  def read_attribute(name)
    name == :id ? @id : nil
  end
end

class FormSearch < Cybertrain::FormObject
  attribute :term, :string
  attr_accessor :words

  def model_name = "Search"
  def call_view_method(name) = name == :term ? @words : nil
end

def form_routes(name, args, options)
  ids = args.map { |arg| Cybertrain::Gen.param(arg) }
  path = case name
         when "posts_path" then "/posts"
         when "searches_path" then "/searches"
         when "post_path" then "/posts/#{ids[0]}"
         else raise ArgumentError, "unknown route helper '#{name}'"
         end
  Cybertrain::Gen.with_options(path, options)
end

Cybertrain::Views.url_resolver = ->(name, args, options) { form_routes(name, args, options) }
Cybertrain::Gen.action_route__routes("cybertrain/controller#index", "/start")
Cybertrain::Gen.action_route__routes("posts#index", "/posts")

def form_page
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/posts?page=2", { "host" => "example.test" }, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "tok" })
  Cybertrain::Template::Helpers.new(Cybertrain::Controller.new(ctx))
end

def forms_with(helpers, src)
  env = {}
  env["post"] = FormPost.new(7)
  env["author"] = FormAuthor.new(3)
  env["search"] = FormSearch.new
  env["sent"] = { "method" => "delete", "class" => "c" }
  env["shown"] = { "class" => "c" }
  env["links"] = ["https://other.example/"]
  template = Cybertrain::Template::Template.parse(src, "t")
  Cybertrain::Template::Interpreter.new(helpers).render(template, env)
end

def forms(src) = forms_with(form_page, src)
def forms_error(src) = assert_raises("RuntimeError") { forms(src) }

FORM_TOKEN = "<input type=\"hidden\" name=\"authenticity_token\" value=\"tok\">"
FORM_END = " accept-charset=\"UTF-8\" method=\"post\">"
# The forms that post to an address, each written with it in the place of URL.
FORM_CALLS = [
  "form_with(url: URL) { |f| }", "form_with(url: URL)", "form_with(model: post, url: URL) { |f| }",
  "form_for(post, url: URL) { |f| }", "form_for(:search, url: URL) { |f| }", "form_tag(URL) { }", "form_tag(URL)",
  "form_tag(URL, method: :delete)"
]

test "the session's token is in a form of this site alone" do
  FORM_CALLS.each do |call|
    ["\"/go\"", "\"\"", "\"?a=//b.example\"", "\"https://example.test/a\"", "raw(\"/b?c&amp;d\")", "false"].each do |url|
      assert_includes forms("<%= #{call.sub("URL", url)} %>"), FORM_TOKEN
    end
    ["\"https://other.example/\"", "\"//other.example/\"", "\"/\\\\\\\\other.example\"", "\" https://other.example\"",
     "\"https:other.example\"", "\"javascript:x()\"", "\"https://example.test@other.example/\"", "raw(\"//other.example/\")",
     "raw(\"&#47;&#47;other.example/\")", "raw(\"/&Tab;/other.example/\")"].each do |url|
      html = forms("<%= #{call.sub("URL", url)} %>")
      assert_includes html, " action=\""
      refute html.include?("tok"), html
    end
    # A list is no address, whatever is in it.
    shown = forms_error("<%= #{call.sub("URL", "links")} %>")
    assert_equal "t:1: url_for expects records in a nested route", shown
  end
end

test "no other option is an address, in any case of its letters" do
  other = "{ \"ACTION\" => \"https://other.example/\", \"Action\" => links, action: \"//other.example/\", \"Method\" => \"get\" }"
  plain = "<form action=\"/go\"#{FORM_END}#{FORM_TOKEN}"
  assert_equal plain, forms("<%= form_with url: \"/go\", html: #{other} %>")
  assert_equal plain, forms("<%= form_tag \"/go\", #{other} %>")
  assert_equal "<form class=\"new_search\" id=\"new_search\" action=\"/go\"#{FORM_END}#{FORM_TOKEN}</form>",
               forms("<%= form_for(search, url: \"/go\", html: #{other}) { |f| } %>")
  # Left out like this, the form posts to the page it is on.
  assert_equal "<form#{FORM_END}#{FORM_TOKEN}", forms("<%= form_tag \"https://other.example/\", action: false %>")
  refute forms("<%= form_with url: \"https://other.example/\", html: { action: \"/go\" } %>").include?("tok")
  refute forms("<%= form_with url: \"https://other.example/\", \"ACTION\" => \"/go\" %>").include?("tok")
  assert_equal plain, forms("<%= form_with url: \"/go\", \"ACTION\" => \"https://other.example/\" %>")
end

test "a GET form has no token, and authenticity_token: is false, true or a token" do
  ["form_with(url: \"/go\", method: :get)", "form_with(url: \"/go\", html: { method: \"GET\" })", "form_tag(\"/go\", method: \"get\")",
   "form_with(url: \"/go\", authenticity_token: false)", "form_tag(\"/go\", authenticity_token: false)",
   "form_for(post, authenticity_token: false) { |f| }", "form_for(post, method: :get) { |f| }",
   "form_with(url: \"/go\", method: :get, authenticity_token: \"tok\")"].each do |call|
    refute forms("<%= #{call} %>").include?("authenticity_token"), call
  end
  assert_includes forms("<%= form_with url: \"/go\", authenticity_token: true %>"), FORM_TOKEN
  refute forms("<%= form_with url: \"https://other.example/\", authenticity_token: true %>").include?("tok")
  assert_includes forms("<%= form_tag \"https://other.example/\", authenticity_token: \"own\\\"\" %>"),
                  "name=\"authenticity_token\" value=\"own&quot;\">"
  # Rails leaves it out with remote:, for JavaScript to add; here a form of
  # this site always has it, or it would fail without that JavaScript.
  assert_includes forms("<%= form_for(post, remote: true) { |f| } %>"), FORM_TOKEN
  refute forms("<%= form_for(post, remote: true, authenticity_token: false) { |f| } %>").include?("tok")
  assert_includes forms("<%= form_for(post, remote: true, authenticity_token: true) { |f| } %>"), FORM_TOKEN
  assert_includes forms("<%= form_with model: post, local: false %>"), FORM_TOKEN
end

test "without an address the form goes to the page it is on" do
  page = "<form action=\"/start\"#{FORM_END}#{FORM_TOKEN}"
  assert_equal page, forms("<%= form_with %>")
  assert_equal page, forms("<%= form_tag %>")
  assert_equal "#{page}<input type=\"text\" name=\"q[a]\" id=\"q_a\"></form>",
               forms("<%= form_for :q do |f| %><%= f.text_field :a %><% end %>")
  assert_equal "<form action=\"/posts\"#{FORM_END}#{FORM_TOKEN}", forms("<%= form_tag controller: \"/posts\", action: :index %>")
  assert_equal "<form class=\"c\" action=\"/posts\"#{FORM_END}#{FORM_TOKEN}",
               forms("<%= form_tag({ controller: \"/posts\", action: :index }, class: \"c\") %>")
end

test "a form object is a record that is new" do
  assert_equal "<form class=\"new_search\" id=\"new_search\" action=\"/searches\"#{FORM_END}#{FORM_TOKEN}" \
               "<input type=\"text\" name=\"search[term]\" id=\"search_term\"></form>",
               forms("<%= form_for search do |f| %><%= f.text_field :term %><% end %>")
  assert_equal "<input type=\"text\" name=\"search[2][term]\" id=\"search_2_term\">",
               forms("<%= fields model: search, index: 2 do |f| %><%= f.text_field :term %><% end %>")
end

test "an attribute is written once, and any other keyword is one" do
  assert_equal "<form target=\"_blank\" action=\"/go\"#{FORM_END}#{FORM_TOKEN}", forms("<%= form_with url: \"/go\", target: \"_blank\" %>")
  assert_equal "<form data-a=\"1\" enctype=\"multipart/form-data\" data-remote=\"true\" action=\"/go\"#{FORM_END}#{FORM_TOKEN}",
               forms("<%= form_tag \"/go\", remote: true, multipart: true, \"Enctype\" => \"text/plain\", \"data-remote\" => false, data: { remote: 1, a: 1 } %>")
  assert_equal "<form action=\"/go\"#{FORM_END}#{FORM_TOKEN}", forms("<%= form_tag \"/go\", \"Accept-Charset\" => \"x\" %>")
end

def form_from_text(name)
  "t:1: the option #{name} must not come from text: write '#{name}: value', with a Symbol"
end

test "text names an attribute and no option of a form" do
  ["form_with(url: \"/go\", **sent)", "form_with(url: \"/go\", html: sent)", "form_for(post, sent) { |f| }",
   "form_for(post, **sent) { |f| }", "form_for(post, html: sent) { |f| }", "form_tag(\"/go\", sent)", "form_tag(\"/go\", **sent)"].each do |call|
    assert_equal form_from_text("method"), forms_error("<%= #{call} %>")
    shown = "<%= #{call.gsub("sent", "shown")} %>"
    # The class of form_for is that of html:.
    if call.start_with?("form_for") && !call.include?("html:")
      assert_equal "t:1: form_for takes the class of the form as html: { class: ... }, not class:", forms_error(shown)
    else assert_includes forms(shown), "<form class=\"c\""
    end
  end
end

# A record of two others that it takes nested attributes for.
class FormAuthor < FormPost
  def model_name = "Author"
  def nested_kind__nested(name) = name == "posts" ? 2 : 0
  def nested_records__nested(_name) = [FormPost.new(7), FormPost.new(0)]
end

test "the keywords of f.fields_for for the records of an association" do
  given = ->(keywords) { forms("<%= fields_for :author, author do |f| %><%= f.fields_for(:posts#{keywords}) { |g| g.text_field(:a) } %><% end %>") }
  names = ->(html) { html.scan(/name="([^"]*)"/).flatten }
  assert_equal ["author[posts_attributes][0][a]", "author[posts_attributes][0][id]", "author[posts_attributes][1][a]"], names.call(given.call(""))
  assert_equal ["author[posts_attributes][5][a]", "author[posts_attributes][5][id]", "author[posts_attributes][5][a]"],
               names.call(given.call(", child_index: 5"))
  assert_equal ["author[posts_attributes][k][a]", "author[posts_attributes][k][a]"],
               names.call(given.call(", child_index: -> { \"k\" }, include_id: false"))
  assert_equal ["author[posts_attributes][0][a]", "author[posts_attributes][1][a]"], names.call(given.call(", skip_id: true"))
  assert_equal ["author[posts_attributes][0][2][a]", "author[posts_attributes][0][2][id]", "author[posts_attributes][1][2][a]"],
               names.call(given.call(", { index: 2 }"))
end

test "a name alone reads only a record of its instance variable" do
  page = lambda do |value|
    env = Cybertrain::Cast.empty_hash
    env["@search"] = value
    template = Cybertrain::Template::Template.parse("<%= fields(:search) { |f| f.text_field(:term) } %>", "t")
    Cybertrain::Template::Interpreter.new(form_page).render(template, env)
  end
  search = FormSearch.new
  search.words = "tea"
  plain = "<input type=\"text\" name=\"search[term]\" id=\"search_term\">"
  assert_equal plain.sub(">", " value=\"tea\">"), page.call(search)
  [nil, "text", [search], { "term" => "x" }].each { |value| assert_equal plain, page.call(value) }
end

test "what these helpers refuse" do
  [["form_with(url: \"/go\", builder: 1)", "form_with does not take builder:"],
   ["form_for(post, builder: 1) { |f| }", "form_for does not take builder:"],
   ["form_with(action: \"/go\")", "form_with takes the address as url:, not action:"],
   ["form_with(url: \"/go\", as: :a)", "form_with takes the name of the fields as scope:, not as:"],
   ["form_with(url: \"/go\", remote: true)", "form_with takes local: false, not remote: true"],
   ["form_with(url: \"/go\", remote: false)", "form_with takes local: true, not remote: false"],
   ["form_for(post, scope: :a) { |f| }", "form_for takes the name of the fields as as:, not scope:"],
   ["form_for(:a, model: post) { |f| }", "form_for takes the record as its first argument, not model:"],
   ["form_for(post, local: false) { |f| }", "form_for takes remote: true, not local: false"],
   ["form_for(post, class: \"q\", id: \"z\") { |f| }", "form_for takes the class of the form as html: { class: ... }, not class:"],
   ["form_for(:a, id: \"z\") { |f| }", "form_for takes the id of the form as html: { id: ... }, not id:"],
   ["t(\"a\") { |text, key| text }", "t takes no block: write what goes around the text in the template"],
   ["translate(\"a\") { }", "translate takes no block: write what goes around the text in the template"],
   ["grouped_options_for_select([], 1, selected: 2)", "grouped_options_for_select takes the chosen options once"],
   ["form_with(model: nil)", "form_with got nil for model:, expected a record or false"],
   ["form_with(model: \"post\")", "form_with takes a record or a form object, got post"],
   ["form_with(url: \"/go\", html: \"x\")", "form_with takes html: as a Hash, got x"],
   ["form_with(post)", "wrong number of arguments for 'form_with' (given 1, expected 0)"],
   ["form_for(post)", "form_for needs a block (form_for(...) do |f| ... end)"],
   ["form_for(nil) { |f| }", "form_for got nil, expected a record or a name"],
   ["form_tag(\"/go\", \"x\")", "form_tag takes its attributes as a Hash, got x"],
   ["fields_for(:a, \"b\") { |f| }", "fields_for takes a record or a form object, got b"],
   ["fields_for(\"a[]\") { |f| }", "fields_for needs a record for a name that ends in []: give it one, or set @a"],
   ["form_for(post) { |f| f.fields_for(\"b[]\") { |g| } }", "fields_for needs a record for a name that ends in []"],
   ["form_for(post) { |f| f.fields_for(:b, post, builder: 1) { |g| } }",
    "unknown keyword 'builder' for 'fields_for' (known: index, child_index, namespace, as, include_id, skip_id)"],
   ["fields_for(:a, post, builder: 1) { |f| }",
    "unknown keyword 'builder' for 'fields_for' (known: index, child_index, namespace, as, include_id, skip_id)"],
   ["fields(:a)", "fields needs a block (fields(model: record) do |f| ... end)"]].each do |call, message|
    assert_equal "t:1: #{message}", forms_error("<%= #{call} %>")
  end
end

Cybertrain::Test.run!
