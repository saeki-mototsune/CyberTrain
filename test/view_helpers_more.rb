require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/session"
require "cybertrain/http/query"

# The view helpers of D150 through templates: the text helpers' keywords,
# mail_to, cycle, link_to_if and the FormBuilder's fields_for, collection
# check boxes and radio buttons and the date selects. cybertrain/model
# links SQLite through FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).

class ViewHelpersMoreEvent < Cybertrain::Model
  def initialize(id, title, starts_on, starts_at, tag_ids)
    super()
    set_id(id)
    mark_persisted!
    @title = title
    @starts_on = starts_on
    @starts_at = starts_at
    @tag_ids = tag_ids
  end

  def model_name = "Event"

  def read_attribute(name)
    case name
    when :id then @id
    when :title then @title
    when :starts_on then @starts_on
    when :starts_at then @starts_at
    when :tag_ids then @tag_ids
    else nil
    end
  end

  # What a model that accepts nested attributes for has_many :places and
  # has_one :venue answers (D151; generated in an app).
  def nested_kind__nested(name)
    case name
    when "places" then 2
    when "venue" then 1
    else 0
    end
  end

  def nested_records__nested(name)
    case name
    when "places" then [Place.new(4, "Kyoto"), Place.new(5, "Nara")]
    when "venue" then [Place.new(6, "Osaka")]
    else nil
    end
  end
end

class Place < Cybertrain::Model
  def initialize(id, city)
    super()
    set_id(id)
    mark_persisted!
    @city = city
  end

  def model_name = "Place"

  def read_attribute(name)
    case name
    when :id then @id
    when :city then @city
    else nil
    end
  end
end

class ViewHelpersMoreTag < Cybertrain::Model
  def initialize(id, name)
    super()
    set_id(id)
    mark_persisted!
    @name = name
  end

  def model_name = "Tag"

  def read_attribute(name)
    case name
    when :id then @id
    when :name then @name
    else nil
    end
  end
end

Cybertrain::Views.url_resolver = lambda do |name, args, options|
  case name
  when "events_path" then "/events"
  when "event_path" then "/events/#{args[0]}"
  else raise "no route #{name}"
  end
end

def helpers
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/events", { "host" => "example.test" }, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "T0K" })
  Cybertrain::Template::Helpers.new(Cybertrain::Controller.new(ctx))
end

def render(src, event)
  env = {}
  env["event"] = event
  env["place"] = Place.new(4, "Kyoto & Nara")
  env["tags"] = [ViewHelpersMoreTag.new(1, "Ruby"), ViewHelpersMoreTag.new(2, "C <3>")]
  env["body"] = "One\ntwo\n\n<script>x</script><b onclick=\"y\">three</b>"
  template = Cybertrain::Template::Template.parse(src, "events/_form")
  Cybertrain::Template::Interpreter.new(helpers).render(template, env)
end

def event = ViewHelpersMoreEvent.new(3, "Party", "2026-03-07", nil, ["2"])

FORM_OPEN = "<form action=\"/x\" accept-charset=\"UTF-8\" method=\"get\">"

def field(src)
  html = render("<%= form_with model: event, url: '/x', method: :get do |f| %><%= #{src} %><% end %>", event)
  raise "not a field form: #{html}" unless html.start_with?(FORM_OPEN) && html.end_with?("</form>")

  html[FORM_OPEN.length, html.length - FORM_OPEN.length - 7]
end

test "sanitize, strip_tags and simple_format in a template" do
  assert_equal "<b>three</b>", render("<%= sanitize '<b onclick=\"y\">three</b><script>x</script>' %>", event)
  assert_equal "<i>a</i>b", render("<%= sanitize '<i title=\"t\">a</i><b>b</b>', tags: ['i'], attributes: [] %>", event)
  assert_equal "Kyoto", render("<%= strip_tags '<p>Kyoto</p>' %>", event)
  assert_equal "<p class=\"lead\">One\n<br />two</p>\n\n<p class=\"lead\"><b>three</b></p>",
               render("<%= simple_format body, class: 'lead' %>", event)
  assert_equal "<div>a</div>", render("<%= simple_format 'a', {}, wrapper_tag: 'div' %>", event)
end

# Each raises in place of leaving the option out.
test "what the text helpers refuse" do
  ["truncate body, lenght: 5", "truncate body, { \"length\" => 5 }", "pluralize 2, 'a', many: 'b'", "pluralize 2",
   "strip_tags body, tags: ['a']", "strip_links body, 1", "sanitize body, scrubber: 1", "simple_format body, wrapper_tag: 'div'",
   "simple_format body, { sanitize: false }", "simple_format body, {}, class: 'x'", "simple_format body, 'x'",
   "simple_format body, {}, wrapper_tag: 'p onclick=x'", "simple_format body, {}, sanitize_options: { simple: 1 }",
   "content_for :a, flush: true", "content_for :a, 'b', fresh: true", "provide", "provide :a, 'b', flush: true", "capture", "concat",
   "concat 1, 2", "j body, 1", "u body, a: 1", "raw body, a: 1", "h body, a: 1", "cycle", "cycle [], name: 'a'", "cycle 'a', nme: 'b'",
   "current_cycle 'a', 'b'", "reset_cycle name: 'a'", "distance_of_time_in_words", "distance_of_time_in_words 'x'",
   "time_ago_in_words 1, 2", "time_ago_in_words 1, seconds: true", "safe_join 'a'"].each do |call|
    message = ""
    begin
      render("<%= #{call} %>", event)
      message = "#{call} raised nothing"
    rescue Cybertrain::Template::RuntimeError, Cybertrain::Template::SyntaxError => e
      # The refusal names the helper, or the option that came as text.
      said = e.message.include?(call[/\w+/].to_s) || e.message.include?("for 'sanitize'") || e.message.include?("must not come from text")
      message = said ? "" : "#{call}: #{e.message}"
    end
    assert_equal "", message
  end
end

test "highlight, excerpt, word_wrap and truncate's neighbours" do
  assert_equal "a <mark>Party</mark>", render("<%= highlight 'a Party', 'party' %>", event)
  assert_equal "a <strong>P</strong>arty", render("<%= highlight 'a Party', ['p'], highlighter: '<strong>\\1</strong>' %>", event)
  assert_equal "a &lt;b&gt;", render("<%= excerpt 'a <b>', 'a', radius: 5 %>", event)
  assert_equal "", render("<%= excerpt 'abc', 'z' %>", event)
  assert_equal "ab\ncd", render("<%= word_wrap 'ab cd', line_width: 2 %>", event)
end

test "mail_to" do
  assert_equal "<a href=\"mailto:me@x.test\">me@x.test</a>", render("<%= mail_to 'me@x.test' %>", event)
  assert_equal "<a href=\"mailto:me@x.test?cc=a%40x.test&amp;subject=Hi%20there\" class=\"m\">Mail &lt;me&gt;</a>",
               render("<%= mail_to 'me@x.test', 'Mail <me>', subject: 'Hi there', cc: 'a@x.test', class: 'm' %>", event)
end

test "cycle, current_cycle and reset_cycle" do
  src = "<% [1, 2, 3].each do |i| %><%= cycle('odd', 'even') %>,<% end %><%= current_cycle %>|" \
        "<%= cycle('a', 'b', name: 'x') %><%= cycle('a', 'b', name: 'x') %><% reset_cycle('x') %><%= cycle('a', 'b', name: 'x') %>"
  assert_equal "odd,even,odd,odd|aba", render(src, event)
end

test "link_to_if, link_to_unless and link_to_unless_current" do
  assert_equal "<a href=\"/events/3\">Show</a>", render("<%= link_to_if true, 'Show', event_path(3) %>", event)
  assert_equal "Show &lt;", render("<%= link_to_if false, 'Show <', event_path(3) %>", event)
  assert_equal "<a href=\"/events/3\" class=\"x\">S</a>", render("<%= link_to_unless false, 'S', event_path(3), class: 'x' %>", event)
  assert_equal "All", render("<%= link_to_unless_current 'All', events_path %>", event)
  assert_equal "<a href=\"/events/3\">One</a>", render("<%= link_to_unless_current 'One', event_path(3) %>", event)
end

test "fields_for names the fields under the form's scope" do
  html = field("f.fields_for :place, place do |pf| %><%= pf.text_field :city %><% end")
  assert_equal "<input type=\"text\" name=\"event[place][city]\" id=\"event_place_city\" value=\"Kyoto &amp; Nara\">", html
  html = field("f.fields_for :place do |pf| %><%= pf.text_field :city %><% end")
  assert_equal "<input type=\"text\" name=\"event[place][city]\" id=\"event_place_city\">", html
  html = render("<%= fields_for :person, place do |pf| %><%= pf.text_field :city %><% end %>", event)
  assert_equal "<input type=\"text\" name=\"person[city]\" id=\"person_city\" value=\"Kyoto &amp; Nara\">", html
end

test "fields_for an association with nested attributes: one indexed builder per record, and its id" do
  html = field("f.fields_for :places do |pf| %><%= pf.text_field :city %><% end")
  expected = "<input type=\"text\" name=\"event[places_attributes][0][city]\" id=\"event_places_attributes_0_city\" " \
             "value=\"Kyoto\"><input type=\"hidden\" name=\"event[places_attributes][0][id]\" " \
             "id=\"event_places_attributes_0_id\" value=\"4\" autocomplete=\"off\">" \
             "<input type=\"text\" name=\"event[places_attributes][1][city]\" id=\"event_places_attributes_1_city\" " \
             "value=\"Nara\"><input type=\"hidden\" name=\"event[places_attributes][1][id]\" " \
             "id=\"event_places_attributes_1_id\" value=\"5\" autocomplete=\"off\">"
  assert_equal expected, html
  html = field("f.fields_for :venue do |pf| %><%= pf.text_field :city %><% end")
  expected = "<input type=\"text\" name=\"event[venue_attributes][city]\" id=\"event_venue_attributes_city\" " \
             "value=\"Osaka\"><input type=\"hidden\" name=\"event[venue_attributes][id]\" " \
             "id=\"event_venue_attributes_id\" value=\"6\" autocomplete=\"off\">"
  assert_equal expected, html
  html = field("f.fields_for :places, place do |pf| %><%= pf.text_field :city %><% end")
  assert_includes html, "name=\"event[places_attributes][0][city]\""
end

test "collection_check_boxes and collection_radio_buttons" do
  html = field("f.collection_check_boxes :tag_ids, tags, :id, :name")
  expected = "<input type=\"hidden\" name=\"event[tag_ids][]\" value=\"\" autocomplete=\"off\">" \
             "<input type=\"checkbox\" value=\"1\" name=\"event[tag_ids][]\" id=\"event_tag_ids_1\"><label for=\"event_tag_ids_1\">Ruby</label>" \
             "<input type=\"checkbox\" value=\"2\" name=\"event[tag_ids][]\" id=\"event_tag_ids_2\" checked=\"checked\"><label for=\"event_tag_ids_2\">C &lt;3&gt;</label>"
  assert_equal expected, html
  html = field("f.collection_radio_buttons :tag_ids, tags, :id, :name, checked: 1, include_hidden: false")
  expected = "<input type=\"radio\" value=\"1\" name=\"event[tag_ids]\" id=\"event_tag_ids_1\" checked=\"checked\"><label for=\"event_tag_ids_1\">Ruby</label>" \
             "<input type=\"radio\" value=\"2\" name=\"event[tag_ids]\" id=\"event_tag_ids_2\"><label for=\"event_tag_ids_2\">C &lt;3&gt;</label>"
  assert_equal expected, html
end

test "date_select, datetime_select and time_select" do
  html = field("f.date_select :starts_on, start_year: 2025, end_year: 2027")
  assert_includes html, "<select id=\"event_starts_on_1i\" name=\"event[starts_on(1i)]\">\n<option value=\"2025\">2025</option>\n<option value=\"2026\" selected=\"selected\">2026</option>\n<option value=\"2027\">2027</option>\n</select>"
  assert_includes html, "<select id=\"event_starts_on_2i\" name=\"event[starts_on(2i)]\">\n<option value=\"1\">January</option>\n<option value=\"2\">February</option>\n<option value=\"3\" selected=\"selected\">March</option>"
  assert_includes html, "<option value=\"7\" selected=\"selected\">7</option>"
  html = field("f.date_select :starts_on, use_month_numbers: true, discard_day: true, include_blank: true")
  assert_includes html, "<option value=\"\" label=\" \"></option>\n<option value=\"1\">1</option>"
  assert_includes html, "<input type=\"hidden\" name=\"event[starts_on(3i)]\" id=\"event_starts_on_3i\" value=\"1\" autocomplete=\"off\">"
  assert_includes html, "<option value=\"2021\">2021</option>"
  html = field("f.datetime_select :starts_on, minute_step: 15")
  assert_includes html, "</select>\n &mdash; <select id=\"event_starts_on_4i\" name=\"event[starts_on(4i)]\">\n<option value=\"00\" selected=\"selected\">00</option>"
  assert_includes html, "</select>\n : <select id=\"event_starts_on_5i\" name=\"event[starts_on(5i)]\">\n<option value=\"00\" selected=\"selected\">00</option>\n<option value=\"15\">15</option>\n<option value=\"30\">30</option>\n<option value=\"45\">45</option>\n</select>"
  html = field("f.time_select :starts_on")
  assert_equal true, html.start_with?("<input type=\"hidden\" name=\"event[starts_on(1i)]\" id=\"event_starts_on_1i\" value=\"2026\" autocomplete=\"off\">\n")
  msg = assert_raises("Cybertrain::Template::RuntimeError") { field("f.date_select :starts_on, order: [:day]") }
  assert_includes msg, "date_select does not take order:"
end

Cybertrain::Test.run!
