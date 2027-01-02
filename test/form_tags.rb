require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/session"

# The standalone form tag helpers (V-7): select_tag, options_for_select,
# options_from_collection_for_select, label_tag, text_field_tag,
# hidden_field_tag, check_box_tag, submit_tag. cybertrain/model links SQLite through FFI,
# so this program cannot run under CRuby: its snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).

class FormTagsAuthor < Cybertrain::Model
  def initialize(id, name)
    super()
    set_id(id)
    mark_persisted!
    @name = name
  end

  def model_name = "Author"

  def read_attribute(name)
    case name
    when :id then @id
    when :name then @name
    else nil
    end
  end

  def attribute_or_method?(name)
    case name
    when :id, :name then true
    else false
    end
  end
end

Cybertrain::Views.url_resolver = lambda do |name, args, options|
  raise "no route #{name}"
end

def helpers
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/search", { "host" => "example.test" }, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "T0K" })
  Cybertrain::Template::Helpers.new(Cybertrain::Controller.new(ctx))
end

def render_inline(src)
  env = {}
  env["authors"] = [FormTagsAuthor.new(1, "Ann"), FormTagsAuthor.new(2, "Bo <3>")]
  template = Cybertrain::Template::Template.parse(src, "search/index")
  Cybertrain::Template::Interpreter.new(helpers).render(template, env)
end

test "select_tag with options_for_select" do
  assert_equal "<select name=\"order\" id=\"order\"><option value=\"new\">Newest</option>\n<option selected=\"selected\" value=\"old\">Oldest</option></select>",
               render_inline("<%= select_tag('order', options_for_select([['Newest', 'new'], ['Oldest', 'old']], 'old')) %>")
  # Blank and prompt options come first, without a newline (as Rails' select_tag); multiple: names order[].
  assert_equal "<select name=\"order[]\" id=\"order\" multiple=\"multiple\" class=\"o\"><option value=\"\">Any</option><option value=\"\" label=\" \"></option><option value=\"a\">a</option></select>",
               render_inline("<%= select_tag 'order', options_for_select(['a']), include_blank: true, prompt: 'Any', multiple: true, class: 'o' %>")
  assert_equal "<select name=\"q[order]\" id=\"q_order\"><option value=\"\">None</option></select>",
               render_inline("<%= select_tag 'q[order]', nil, include_blank: 'None' %>")
  # A plain String is escaped; only option tags from the helpers (SafeStrings) pass through.
  assert_equal "<select name=\"x\" id=\"x\">&lt;option&gt;</select>", render_inline("<%= select_tag 'x', '<option>' %>")
end

test "options_for_select takes values, pairs, a Hash and several selected values, compared as strings" do
  assert_equal "<option selected=\"selected\" value=\"1\">1</option>\n<option value=\"2\">2</option>\n<option selected=\"selected\" value=\"&lt;3\">&lt;3</option>",
               render_inline("<%= options_for_select([1, 2, '<3'], ['1', '<3']) %>")
  assert_equal "<option value=\"a\">A</option>\n<option selected=\"selected\" value=\"b&amp;\">B</option>",
               render_inline("<%= options_for_select({ A: 'a', B: 'b&' }, 'b&') %>")
  assert_equal "<option value=\"x\"><b>X</b></option>", render_inline("<%= options_for_select([[raw('<b>X</b>'), 'x']]) %>")
end

test "a SafeString attribute value has its quotes escaped and its entities kept" do
  assert_equal "<option value=\"a&quot; onclick=&quot;x&amp;\">t</option>",
               render_inline("<%= options_for_select([['t', raw('a\" onclick=\"x&amp;')]]) %>")
  assert_equal "<input type=\"text\" name=\"q\" id=\"a&quot;b\" value=\"&quot;&amp;\" class=\"c&quot;\">",
               render_inline("<%= text_field_tag 'q', raw('\"&amp;'), id: raw('a\"b'), class: raw('c\"') %>")
  assert_equal "<a href=\"/x\" class=\"b&quot; onclick=&quot;y\" data-z=\"&quot;\">L</a>",
               render_inline("<%= link_to 'L', '/x', class: raw('b\" onclick=\"y'), data: { z: raw('\"') } %>")
  assert_equal "<input type=\"submit\" name=\"commit\" value=\"&quot;&amp;\" data-disable-with=\"&quot;&amp;\">",
               render_inline("<%= submit_tag raw('\"&amp;') %>")
end

test "options_from_collection_for_select reads each record" do
  assert_equal "<option value=\"1\">Ann</option>\n<option selected=\"selected\" value=\"2\">Bo &lt;3&gt;</option>",
               render_inline("<%= options_from_collection_for_select(authors, :id, :name, 2) %>")
  assert_equal "<option value=\"1\">Ann</option>\n<option value=\"2\">Bo &lt;3&gt;</option>",
               render_inline("<%= options_from_collection_for_select(authors, :id, :name) %>")
  msg = assert_raises("RuntimeError") { render_inline("<%= options_from_collection_for_select(authors, :id, :nope) %>") }
  assert_equal "search/index:1: options_from_collection_for_select: Author has no attribute or view method 'nope'", msg
end

test "label_tag, text_field_tag, hidden_field_tag and submit_tag" do
  assert_equal "<label for=\"term\">Term</label>", render_inline("<%= label_tag(:term) %>")
  assert_equal "<label for=\"q_term\" class=\"l\">Find &lt;it&gt;</label>", render_inline("<%= label_tag 'q[term]', 'Find <it>', class: 'l' %>")
  assert_equal "<input type=\"text\" name=\"term\" id=\"term\" value=\"x\" placeholder=\"Search\">",
               render_inline("<%= text_field_tag(:term, 'x', placeholder: 'Search') %>")
  assert_equal "<input type=\"text\" name=\"q[term]\" id=\"q_term\">", render_inline("<%= text_field_tag 'q[term]' %>")
  assert_equal "<input type=\"text\" name=\"term\" id=\"search\" value=\"&quot;a&quot;\" required=\"required\">",
               render_inline("<%= text_field_tag :term, '\"a\"', id: 'search', required: true %>")
  assert_equal "<input type=\"hidden\" name=\"t\" id=\"t\" value=\"1\">", render_inline("<%= hidden_field_tag(:t, '1') %>")
  assert_equal "<input type=\"submit\" name=\"commit\" value=\"Save changes\" data-disable-with=\"Save changes\">", render_inline("<%= submit_tag %>")
  assert_equal "<input type=\"submit\" name=\"commit\" value=\"Go &lt;\" class=\"b\" data-turbo-submits-with=\"Going\" data-disable-with=\"Go &lt;\">",
               render_inline("<%= submit_tag 'Go <', class: 'b', data: { turbo_submits_with: 'Going' } %>")
end

test "check_box_tag is a box with no hidden field, value 1 unless given" do
  assert_equal "<input type=\"checkbox\" name=\"remember_me\" id=\"remember_me\" value=\"1\">", render_inline("<%= check_box_tag :remember_me %>")
  # Any truthy third argument checks the box.
  assert_equal "<input type=\"checkbox\" name=\"tags[]\" id=\"tag_ruby\" value=\"ruby &amp; c\" checked=\"checked\" class=\"c\">",
               render_inline("<%= check_box_tag 'tags[]', 'ruby & c', true, id: 'tag_ruby', class: 'c' %>")
  assert_equal "<input type=\"checkbox\" name=\"x\" id=\"x\" value=\"1\" checked=\"checked\">", render_inline("<%= check_box_tag :x, '1', 'yes' %>")
  assert_equal "<input type=\"checkbox\" name=\"x\" id=\"x\" value=\"1\" checked=\"checked\">", render_inline("<%= check_box_tag :x, '1', 1 %>")
  assert_equal "<input type=\"checkbox\" name=\"x\" id=\"x\" value=\"1\">", render_inline("<%= check_box_tag :x, '1', nil %>")
  assert_equal "<input type=\"checkbox\" name=\"x\" id=\"x\" value=\"1\">", render_inline("<%= check_box_tag :x, '1', false %>")
  assert_equal "<input type=\"checkbox\" name=\"q[on]\" id=\"q_on\" value=\"yes\">", render_inline("<%= check_box_tag('q[on]', 'yes', false) %>")
  # A nil value writes none (Rails' check_box_tag too).
  assert_equal "<input type=\"checkbox\" name=\"n\" id=\"n\" checked=\"checked\">", render_inline("<%= check_box_tag(:n, nil, true) %>")
  assert_equal "<input type=\"checkbox\" name=\"remember_me\" id=\"remember_me\" value=\"1\"><label for=\"remember_me\">Keep me signed in</label>",
               render_inline("<%= check_box_tag :remember_me %><%= label_tag :remember_me, 'Keep me signed in' %>")
  msg = assert_raises("RuntimeError") { render_inline("<%= check_box_tag %>") }
  assert_equal "search/index:1: wrong number of arguments for 'check_box_tag' (given 0, expected 1..3)", msg
end

test "the tag helpers check their arguments" do
  msg = assert_raises("RuntimeError") { render_inline("<%= options_for_select %>") }
  assert_equal "search/index:1: wrong number of arguments for 'options_for_select' (given 0, expected 1..2)", msg
  msg = assert_raises("RuntimeError") { render_inline("<%= options_for_select(['a'], nil, x: 1) %>") }
  assert_equal "search/index:1: unknown keyword 'x' for 'options_for_select' (known: selected, disabled)", msg
  msg = assert_raises("RuntimeError") { render_inline("<%= select_tag %>") }
  assert_equal "search/index:1: wrong number of arguments for 'select_tag' (given 0, expected 1..2)", msg
  msg = assert_raises("RuntimeError") { render_inline("<%= hidden_field_tag %>") }
  assert_equal "search/index:1: wrong number of arguments for 'hidden_field_tag' (given 0, expected 1..2)", msg
  msg = assert_raises("RuntimeError") { render_inline("<%= submit_tag 'a', 'b' %>") }
  assert_equal "search/index:1: wrong number of arguments for 'submit_tag' (given 2, expected 0..1)", msg
end

# What Rails writes as the text of a Hash, or twice.
test "the attributes without a content before them, and data-disable-with written once" do
  assert_equal "<button name=\"x\" type=\"submit\">Button</button>", render_inline("<%= button_tag name: 'x' %>")
  assert_equal "<fieldset class=\"f\">In</fieldset>", render_inline("<%= field_set_tag class: 'f' do %>In<% end %>")
  assert_equal "<label for=\"a\" class=\"l\">A</label>", render_inline("<%= label_tag :a, class: 'l' %>")
  assert_equal "<input type=\"submit\" name=\"commit\" value=\"Go\" data-disable-with=\"Wait\">",
               render_inline("<%= submit_tag 'Go', data: { 'disable-with': 'Wait' } %>")
end

test "a String of options is escaped behind a blank one too, where Rails writes it as HTML" do
  assert_equal "<select name=\"x\" id=\"x\"><option value=\"\" label=\" \"></option>&lt;option&gt;</select>",
               render_inline("<%= select_tag 'x', '<option>', include_blank: true %>")
end

test "file_field_tag writes where a direct upload goes" do
  assert_equal "<input type=\"file\" name=\"a\" id=\"a\" data-direct-upload-url=\"/rails/active_storage/direct_uploads\">",
               render_inline("<%= file_field_tag :a, direct_upload: true %>")
end

test "option groups of records, and what the collections refuse" do
  assert_equal "<optgroup label=\"G\"><option value=\"1\">Ann</option>\n<option selected=\"selected\" value=\"2\">Bo &lt;3&gt;</option></optgroup>",
               render_inline("<%= option_groups_from_collection_for_select([['G', authors]], :last, :first, :id, :name, 2) %>")
  assert_equal "<option value=\"1\">Ann!</option>\n<option disabled=\"disabled\" value=\"2\">Bo &lt;3&gt;!</option>",
               render_inline("<%= options_from_collection_for_select(authors, :id, ->(a) { a.name + '!' }, disabled: ->(a) { a.id == 2 }) %>")
  msg = assert_raises("UnknownCall") { render_inline("\n<%= options_from_collection_for_select(['a'], :nope, :size) %>") }
  assert_equal "search/index:2: undefined method 'nope' for String", msg
  msg = assert_raises("RuntimeError") { render_inline("<%= options_from_collection_for_select(['a'], 1, :size) %>") }
  assert_equal "search/index:1: a method's name or a lambda is expected, got 1", msg
  msg = assert_raises("RuntimeError") { render_inline("<%= grouped_options_for_select(['a']) %>") }
  assert_equal "search/index:1: grouped_options_for_select takes groups as [label, options], got a", msg
  msg = assert_raises("RuntimeError") { render_inline("<%= options_for_select(['a'], 'a', disabled: 'a') %>") }
  assert_equal "search/index:1: options_for_select takes the chosen options once", msg
end

test "number_field_tag refuses what has no smallest and greatest number" do
  [["1..", "1.."], ["'a'..'b'", "a..b"], ["'1'", "1"]].each do |given, shown|
    msg = assert_raises("RuntimeError") { render_inline("<%= number_field_tag :a, 1, in: (#{given}) %>") }
    assert_equal "search/index:1: number_field_tag takes a Range of numbers with both ends for in:, got #{shown}", msg
  end
  msg = assert_raises("RuntimeError") { render_inline("<%= range_field_tag :a, 1, in: 1...2.5 %>") }
  assert_equal "search/index:1: range_field_tag: in: cannot leave out an end that is no Integer", msg
end

T0 = Time.utc(2026, 9, 25, 14, 30, 5)

def render_time(src)
  env = {}
  env["authors"] = [FormTagsAuthor.new(1, "Ann"), FormTagsAuthor.new(2, "Bo <3>")]
  env["t"] = T0
  env["mixed"] = [T0, [1, 2], "s"]
  template = Cybertrain::Template::Template.parse(src, "search/index")
  Cybertrain::Template::Interpreter.new(helpers).render(template, env)
end

# spikes/NOTES.md rule 8: a Time in a polymorphic slot once matched
# `when Array` and `when Hash`. The tag attributes, class_names, safe_join
# and the option helpers test those classes with no Time arm before them.
test "a Time takes no Array or Hash arm in attributes, class names, safe_join and options" do
  stamp = "2026-09-25 14:30:05 UTC"
  assert_equal "<p class=\"#{stamp}\" title=\"#{stamp}\" data-at=\"&quot;2026-09-25T14:30:05.000Z&quot;\">x</p>",
               render_time("<%= tag.p 'x', class: t, title: t, data: { at: t } %>")
  assert_equal "<p class=\"a #{stamp}\" title=\"b c\">x</p>", render_time("<%= tag.p 'x', class: ['a', t], title: ['b', 'c'] %>")
  assert_equal "#{stamp} a b", render_time("<%= class_names(t, 'a', ['b', t]) %>")
  msg = assert_raises("RuntimeError") { render_time("<%= safe_join(t) %>") }
  assert_equal "search/index:1: safe_join expects an Array, got #{stamp}", msg
  assert_equal "#{stamp}-1-2-s", render_time("<%= safe_join(mixed.flatten, '-') %>")
  assert_equal "<option value=\"#{stamp}\">#{stamp}</option>", render_time("<%= options_for_select(t) %>")
  assert_equal "<option selected=\"selected\" value=\"#{stamp}\">#{stamp}</option>\n<option value=\"b\">a</option>\n<option value=\"c\">c</option>",
               render_time("<%= options_for_select([t, ['a', 'b'], 'c'], t) %>")
  assert_equal "<option selected=\"selected\" value=\"a\">a</option>\n<option value=\"b\">b</option>",
               render_time("<%= options_for_select(['a', 'b'], ['a', t]) %>")
  assert_equal "<optgroup label=\"G\"><option value=\"a\">a</option>\n<option value=\"b\">b</option></optgroup><option value=\"#{stamp}\">H</option>",
               render_time("<%= options_for_select([['G', ['a', 'b']], ['H', t]]) %>")
  msg = assert_raises("RuntimeError") { render_time("<%= options_from_collection_for_select(t, :id, :name) %>") }
  assert_equal "search/index:1: options_from_collection_for_select expects an Array of records, got #{stamp}", msg
  assert_equal "<input type=\"text\" name=\"a\" id=\"a\" value=\"#{stamp}\" data-at=\"&quot;2026-09-25T14:30:05.000Z&quot;\" title=\"#{stamp}\">",
               render_time("<%= text_field_tag 'a', t, data: { at: t }, title: t %>")
end

Cybertrain::Test.run!
