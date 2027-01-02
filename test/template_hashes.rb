require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"

# The keys of a Hash in a template are what was written, or what the
# application put there, as in Ruby: `{ a: 1 }` has a Symbol and
# `{ "a" => 1 }` text. What the client sent is read by either and is text
# (docs/design.md D271). What hashes_render is expected to answer is what
# Rails 8.1 renders.
class HashRecord < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted!
  end

  def model_name = "Comment"

  def read_attribute(name)
    name == :id ? @id : nil
  end
end

class HashHelpers < Cybertrain::Template::Helpers
  def app_helper_call(name, args, kwargs, block, interp, env)
    case name
    when "badge" then return "badge #{kwargs["title"]}"
    when "turbo_stream" then return Cybertrain::Template::HelperObject.new
    end
    super(name, args, kwargs, block, interp, env)
  end
end

HASH_SOURCES = {
  "pages/_q.html.erb" => "<%= a %>,<%= local_assigns[:a] %>,<%= local_assigns[\"a\"].nil? %>",
  "pages/_hands_on.html.erb" => "<%= render \"q\", **local_assigns %>|<%= render \"q\", local_assigns %>",
  "pages/_rest.html.erb" => "<%# locals: (a:, **rest) -%>\n<%= rest[:c] %><%= rest[\"c\"].nil? %><%= tag.p \"x\", **rest %>",
  "pages/_item.html.erb" => "<%= item %><%= a %>"
}
Cybertrain::Views.configure_embedded(HASH_SOURCES)

def hashes_env
  flash = Cybertrain::Flash.new
  flash.now[:notice] = "saved"
  asked = { "a" => "1", "title" => "t", "partial" => "q", "host" => "evil.example" }
  env = Cybertrain::Rendering.page_env({}, {}, flash, Cybertrain::Params.of_hash(asked), "pages")
  env["n"] = [3, 1, 2]
  env["x"] = 5
  env["items"] = ["a", "b"]
  env["asked"] = asked
  env["counts"] = { 1 => 5, nil => 2, "7" => 3 }
  env["sizes"] = { small: 1, large: 2 }
  env["records"] = [HashRecord.new(1), HashRecord.new(2), HashRecord.new(1)]
  env["days"] = [Date.new(2026, 12, 1), Date.new(2026, 12, 2), Date.new(2026, 12, 1)]
  env["safe"] = Cybertrain::SafeString.of("k")
  env
end

def hashes_render(src)
  template = Cybertrain::Template::Template.parse(src, "t")
  Cybertrain::Template::Interpreter.new(HashHelpers.new(nil)).render(template, hashes_env)
end

def hashes_error(src)
  message = ""
  begin
    hashes_render(src)
  rescue Cybertrain::Template::RuntimeError => e
    message = e.message
  end
  message
end

def from_text(name)
  "t:1: the option #{name} must not come from text: write '#{name}: value', with a Symbol"
end

test "a literal's keys are the Symbols and the text that are written" do
  assert_equal "1|true|true|false", hashes_render("<% a = { a: 1 } %><%= a[:a] %>|<%= a[\"a\"].nil? %>|<%= a.key?(:a) %>|<%= a.key?(\"a\") %>")
  assert_equal "1|true|9", hashes_render("<% a = { \"a\" => 1 } %><%= a[\"a\"] %>|<%= a[:a].nil? %>|<%= a.fetch(:a, 9) %>")
  assert_equal "1|true", hashes_render("<% a = { \"a\": 1 } %><%= a[:a] %>|<%= a[\"a\"].nil? %>")
  assert_equal "212", hashes_render("<% a = { a: 1, \"a\" => 2 } %><%= a.size %><%= a[:a] %><%= a[\"a\"] %>")
  assert_equal "true", hashes_render("<%= { a: 1 }.keys.first == :a %>")
  assert_equal "t:1: key not found: \"a\"", hashes_error("<%= { a: 1 }.fetch(\"a\") %>")
end

test "any value is a key" do
  src = "<% a = { \"a\#{x}\": 1, x => 2, nil => 3, 1.5 => 4, [1, 2] => 5, \"s\#{x}\" => 6 } %>"
  assert_equal "1 2 3 4 5 6 true true",
               hashes_render("#{src}<%= a[:a5] %> <%= a[5] %> <%= a[nil] %> <%= a[1.5] %> <%= a[[1, 2]] %> <%= a[\"s5\"] %> " \
                             "<%= a[\"a5\"].nil? %> <%= a[\"5\"].nil? %>")
  assert_equal "11", hashes_render("<% a = { safe => 1 } %><%= a[\"k\"] %><% b = { \"k\" => 1 } %><%= b[safe] %>")
  assert_equal "5 2 true 3", hashes_render("<%= counts[1] %> <%= counts[nil] %> <%= counts[7].nil? %> <%= counts[\"7\"] %>")
end

test "assignments keep the key" do
  assert_equal "3 1 2 4", hashes_render("<% a = {} %><% a[:k] = 1 %><% a[\"k\"] = 2 %><% a[3] = 4 %><%= a.size %> <%= a[:k] %> <%= a[\"k\"] %> <%= a[3] %>")
  assert_equal "25", hashes_render("<% a = { k: 1 } %><% a[:k] += 1 %><% a[:z] ||= 5 %><%= a[:k] %><%= a[:z] %>")
  assert_equal "124", hashes_render("<% a = { a: 1 } %><% b = { **a, \"c\" => 2 } %><%= b[:a] %><%= b[\"c\"] %><% a[\"d\"] = 4 %><%= a[\"d\"] %>")
  assert_equal "2|true", hashes_render("<% a = { a: { b: [1, { c: 2 }] } } %><%= a.dig(:a, :b, 1, :c) %>|<%= a.dig(\"a\", :b).nil? %>")
end

test "group_by, each_with_object, select and the blocks of a Hash keep the keys" do
  assert_equal "31|2|true", hashes_render("<% g = n.group_by { |v| v != 2 } %><%= g[true].join %>|<%= g[false].join %>|<%= g[\"true\"].nil? %>")
  assert_equal "4,2,3,", hashes_render("<% n.group_by { |v| v }.each do |k, v| %><%= k + 1 %>,<% end %>")
  assert_equal "a|b|true", hashes_render("<% g = items.group_by { |v| v == \"a\" ? :first : \"rest\" } %><%= g[:first].join %>|<%= g[\"rest\"].join %>|<%= g[:rest].nil? %>")
  assert_equal "2 2 1", hashes_render("<% g = records.group_by { |r| r } %><%= g.size %> <%= g[records[2]].size %> <%= g[records[1]].size %>")
  assert_equal "2 2", hashes_render("<% g = days.group_by { |d| d } %><%= g.size %> <%= g[days[0]].size %>")
  assert_equal "6true", hashes_render("<% m = n.each_with_object({}) { |v, acc| acc[v] = v * 2 } %><%= m[3] %><%= m[\"3\"].nil? %>")
  assert_equal "12", hashes_render("<% a = { a: 1, \"b\" => 2, c: 9 }.select { |k, v| v < 5 } %><%= a[:a] %><%= a[\"b\"] %>")
  assert_equal "truea", hashes_render("<% { a: 1 }.each do |k, v| %><%= k == :a %><%= k %><% end %>")
end

test "a Hash of the application has the keys it was made with" do
  assert_equal "1true2", hashes_render("<%= sizes[:small] %><%= sizes[\"small\"].nil? %><%= sizes.fetch(:large) %>")
  assert_equal "1true", hashes_render("<%= asked[\"a\"] %><%= asked[:a].nil? %>")
end

test "flash and params are read by Symbol and by text" do
  assert_equal "saved saved true true saved 9", hashes_render("<%= flash[:notice] %> <%= flash[\"notice\"] %> <%= flash.key?(:notice) %> <%= flash.key?(\"notice\") %> <%= flash.fetch(:notice) %> <%= flash.fetch(:alert, 9) %>")
  assert_equal "notice=saved saved true", hashes_render("<% flash.each do |k, v| %><%= k %>=<%= v %><% end %> <%= flash.notice %> <%= flash.keys.first == \"notice\" %>")
  assert_equal "1 1 true true", hashes_render("<%= params[:a] %> <%= params[\"a\"] %> <%= params.key?(:a) %> <%= params.key?(\"a\") %>")
end

test "a helper reads the keys of its options of either kind" do
  assert_equal "<div data-a-b=\"1\" data-c-d=\"2\">x</div>", hashes_render("<%= tag.div \"x\", data: { a_b: 1, \"c_d\" => 2 } %>")
  assert_equal "<a href=\"/y\" data-a-b=\"1\" data-c-d=\"2\">x</a>", hashes_render("<%= link_to \"x\", \"/y\", data: { a_b: 1, \"c_d\" => 2 } %>")
  assert_equal "<div class=\"a b\">x</div>", hashes_render("<%= tag.div \"x\", class: { a: true, \"b\" => true, c: false } %>")
  assert_equal "a b c", hashes_render("<%= class_names(\"a\", { b: true, \"c\" => true }) %>")
  assert_equal "<option value=\"1\">a</option>\n<option selected=\"selected\" value=\"2\">b</option>",
               hashes_render("<%= options_for_select({ a: 1, \"b\" => 2 }, 2) %>")
  assert_equal "1.23 M 1.23 k", hashes_render("<%= number_to_human(1234567, units: { million: \"M\" }) %> <%= number_to_human(1234, units: { \"thousand\" => \"k\" }) %>")
  assert_equal "<p class=\"a\" id=\"b\">x</p>", hashes_render("<% o = { class: \"a\", \"id\" => \"b\" } %><%= content_tag :p, \"x\", **o %>")
end

test "locals are named by either kind, and local_assigns and **rest have Symbols" do
  assert_equal "1,1,true", hashes_render("<%= render \"q\", a: 1 %>")
  assert_equal "1,1,true", hashes_render("<%= render partial: \"q\", locals: { a: 1 } %>")
  assert_equal "1,1,true", hashes_render("<%= render \"q\", { \"a\" => 1 } %>")
  assert_equal "1,1,true", hashes_render("<% l = { \"a\" => 1 } %><%= render \"q\", **l %>")
  assert_equal "1,1,true|1,1,true", hashes_render("<%= render \"hands_on\", a: 1 %>")
  assert_equal "2true<p c=\"2\">x</p>", hashes_render("<%= render \"rest\", a: 1, c: 2 %>")
  assert_equal "a7b7", hashes_render("<%= render partial: \"item\", collection: items, locals: { a: 7 } %>")
end

test "the options of render come from Symbols, never from text" do
  assert_equal "1,1,true", hashes_render("<% o = { partial: \"q\", locals: { a: 1 } } %><%= render(**o) %>")
  assert_equal "1,1,true", hashes_render("<% o = { partial: \"q\", locals: { a: 1 } } %><%= render(o) %>")
  assert_equal from_text("a"), hashes_error("<%= render(**asked) %>")
  assert_equal from_text("a"), hashes_error("<%= render(asked) %>")
  %w[partial component template layout locals collection as spacer_template].each do |name|
    assert_equal from_text(name), hashes_error("<% o = { \"#{name}\" => \"q\" } %><%= render(**o) %>")
    assert_equal from_text(name), hashes_error("<% o = { \"#{name}\" => \"q\" } %><%= render(o) %>")
    assert_equal from_text(name), hashes_error("<% o = { \"#{name}\" => \"q\" } %><%= render(partial: \"q\", **o) %>")
  end
  assert_equal from_text("partial"), hashes_error("<% k = \"partial\" %><%= render(\"\#{k}\": \"q\") %>")
  assert_equal from_text("notice"), hashes_error("<%= render(flash) %>")
  # What a helper answers, turbo_stream, renders too.
  assert_equal from_text("partial"), hashes_error("<% o = { \"partial\" => \"q\" } %><%= turbo_stream.update(\"x\", **o) %>")
  assert_equal "<br class=\"a\">", hashes_render("<% o = { \"class\" => \"a\" } %><%= tag.br(**o) %>")
end

test "the keywords of an application's helper and of form_with come from Symbols" do
  assert_equal "badge t", hashes_render("<% o = { title: \"t\" } %><%= badge(**o) %>")
  assert_equal "badge u", hashes_render("<% k = \"title\" %><%= badge(\"\#{k}\": \"u\") %>")
  assert_equal from_text("title"), hashes_error("<% o = { \"title\" => \"t\" } %><%= badge(**o) %>")
  assert_equal from_text("url"), hashes_error("<% o = { \"url\" => \"//evil.example\" } %><%= form_with(**o) do |f| %><% end %>")
  assert_equal "<form class=\"c\" action=\"/x\" accept-charset=\"UTF-8\" method=\"post\"></form>",
               hashes_render("<% o = { \"class\" => \"c\" } %><%= form_with(url: \"/x\", **o) do |f| %><% end %>")
end

test "a Symbol in a variable is an option of an address, text none" do
  assert_equal "/x.json?page=1", hashes_render("<% o = { \"page\" => 1, format: :json } %><%= url_for(\"/x\", **o) %>")
  assert_equal from_text("host"), hashes_error("<%= posts_path(**asked.select { |k, v| k == \"host\" }) %>")
  assert_equal from_text("host"), hashes_error("<% k = \"host\" %><%= link_to(\"x\", { \"\#{k}\": \"evil.example\" }) %>")
  assert_equal from_text("host"), hashes_error("<% k = \"host\" %><%= form_with(url: nil || { \"\#{k}\": \"evil.example\" }) do |f| %><% end %>")
end

test "the options of a translation come from Symbols" do
  assert_equal "Hi Ann", hashes_render("<% o = { name: \"Ann\", default: \"Hi %{name}\" } %><%= t(\"none\", **o) %>")
  assert_equal from_text("default"), hashes_error("<% o = { \"default\" => \"D\" } %><%= t(\"none\", **o) %>")
end

test "a record within a list or a Hash shows its class and its id alone" do
  one = "#&lt;HashRecord id: 1&gt;"
  assert_equal "{1 =&gt; [#{one}]}", hashes_render("<%= [records[0]].group_by { 1 } %>")
  assert_equal "{#{one} =&gt; {a: [#{one}]}}", hashes_render("<%= { records[0] => { a: [records[0]] } } %>")
  assert_equal "<p>{a: #{one}}</p><p>[[#{one}]]</p>", hashes_render("<%= tag.p({ a: records[0] }) %><%= content_tag :p, [[records[0]]] %>")
  assert_equal "<a href=\"/\">{a: #{one}}</a>{a: #{one}}", hashes_render("<%= link_to({ a: records[0] }, \"/\") %><%= h({ a: records[0] }) %>")
  assert_equal "{a: #{one}}{1 =&gt; [#{one}]}", hashes_render("<%= safe_join([[{ a: records[0] }, [{ 1 => [records[0]] }]]]) %>")
  assert_equal "{&quot;k&quot; =&gt; &quot;k&quot;, &quot;a b&quot;: 1}", hashes_render("<%= { safe => safe, \"a b\": 1 } %>")
end

test "a Symbol made of text names no option of render" do
  assert_equal from_text("partial"), hashes_error("<% k = \"partial\" %><%= render({ \"\#{k}\": \"q\" }) %>")
  assert_equal "1,1,true", hashes_render("<% k = \"a\" %><%= render \"q\", { \"\#{k}\": 1 } %>")
end

test "a collection with no items is nil, and a slot that nothing filled an empty text" do
  assert_equal "none|none|", hashes_render("<%= render(partial: \"item\", collection: []) || \"none\" %>|<%= render([]) || \"none\" %>|<%= render partial: \"item\", collection: [] %>")
  assert_equal "|true|false", hashes_render("<%= yield(:zz) || \"none\" %>|<%= yield(:zz).html_safe? %>|<%= yield(:zz).nil? %>")
  assert_equal "t:1: wrong number of arguments for 'raw' (given 2, expected 1)", hashes_error("<%= raw (\"a\"), 2 %>")
end

Cybertrain::Test.run!
