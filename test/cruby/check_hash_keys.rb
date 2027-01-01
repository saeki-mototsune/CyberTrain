require_relative "support/check_app"

# template-hash-key (cybertrain/check/rules/hash_keys.rb): a page on copies of
# examples/blog that reads Hashes by keys they were not written with, and the
# ways to read one that are right, or not known to be wrong.

CheckApp.leave_out "template-unassigned-ivar", "answered-twice"

SHOW = "app/views/articles/show.html.erb"
ROW = "app/views/articles/_row.html.erb"
CONTROLLER = "app/controllers/articles_controller.rb"

# The article page with these tags alone, and articles#show with this line.
def page(tags, line = "@none = 1", files = {})
  CheckApp.of("blog", { SHOW => "#{tags}\n", CONTROLLER => ["  def show\n", "  def show\n    #{line}\n"] }.merge(files))
end

def told(wanted, there, severity = "error", file = SHOW)
  "#{file}:1 #{severity} template-hash-key: the Hash has the key #{wanted}, and not #{there}: " \
    "a Symbol and a String are two keys"
end

def assert_repaired(app, expected, file = SHOW)
  assert_equal [], app.repair.findings
  assert_equal expected, app.text(file).chomp
end

TOTALS = '@totals = { paid: 1, "a-b": 2, "open" => 3 }'.freeze

test "a key of the other kind, by every way to read one, and the edit" do
  { '@totals["paid"]' => "@totals[:paid]", '@totals.key?("paid")' => "@totals.key?(:paid)",
    '@totals.fetch("paid")' => "@totals.fetch(:paid)", '@totals.dig("paid")' => "@totals.dig(:paid)" }.each do |before, after|
    app = page("<%= #{before} %>", TOTALS)
    assert_equal [before, [told(":paid", '"paid"')]], [before, app.findings]
    assert_repaired app, "<%= #{after} %>"
  end
  app = page('<%= @totals["a-b"] %>', TOTALS)
  assert_equal [told(':"a-b"', '"a-b"')], app.findings
  assert_repaired app, '<%= @totals[:"a-b"] %>'
  app = page("<%= @totals[:open] %>", TOTALS)
  assert_equal [told('"open"', ":open")], app.findings
  assert_repaired app, '<%= @totals["open"] %>'
end

test "a Hash of the template's own, and one a partial is given" do
  app = page('<% h = { a: 1 } %><%= h["a"] %>')
  assert_equal [told(":a", '"a"')], app.findings
  assert_repaired app, "<% h = { a: 1 } %><%= h[:a] %>"
  row = { ROW => "<%= options[\"size\"] %>\n" }
  app = page('<%= render "row", options: { size: 1 } %>', "@none = 1", row)
  assert_equal [told(":size", '"size"', "error", ROW)], app.findings
  assert_repaired app, "<%= options[:size] %>", ROW
  app = page("x", 'render partial: "row", locals: { options: { size: 1 } }', row)
  assert_equal [told(":size", '"size"', "error", ROW)], app.findings
end

test "a Hash that something else may fill: a warning" do
  assert_equal [told(":paid", '"paid"', "warning")], page('<%= @totals["paid"] %>', "#{TOTALS}; @size = @totals.size").findings
  assert_equal [told(":a", '"a"', "warning")], page('<% h = { a: 1 } %><%= comment_author(h) %><%= h["a"] %>').findings
end

test "silent: the key it has, one it has not, both, and a Hash not known" do
  ["<%= @totals[:paid] %>", '<%= @totals["open"] %>', '<%= @totals["other"] %>', '<%= @totals[:paid] || @totals["paid"] %>',
   '<%= @totals[@article.title] %>', '<% @totals["paid"] = 1 %><%= @totals["paid"] %>',
   '<% h = { a: 1 } %><% h["a"] = 2 %><%= h["a"] %>', '<% h = { a: 1, **@totals } %><%= h["a"] %>',
   '<% h = { a: 1 } %><% h["a"], x = 5, 6 %><%= h["a"] %>', '<% h = { a: 1 } %><% (x, h["a"]), y = [5, 6], 7 %><%= h["a"] %>',
   '<% @totals["paid"], x = 5, 6 %><%= @totals["paid"] %>',
   '<% h = { a: 1 } %><% for h["a"] in [1, 2] %><%= h["a"] %><% end %>',
   '<% h = { a: 1 } %><% g = h %><% g["a"] = 2 %><%= h["a"] %>',
   '<% h = { a: 1 } %><% g = (f = h) %><% g["a"] = 2 %><%= h["a"] %>',
   '<% g = @totals %><% g["paid"] = 2 %><%= @totals["paid"] %>',
   '<% [{ "a" => 1 }].each do |h| %><%= h["a"] %><% end %><% h = { a: 1 } %>',
   '<%= params["id"] %><%= flash["notice"] %>'].each do |tags|
    assert_equal [tags, []], [tags, page(tags, TOTALS).findings]
  end
  assert_equal [], page('<%= @totals["a"] %>', "@totals = params[:x] ? { a: 1 } : { \"a\" => 2 }").findings
  row = { ROW => "<%= options[\"size\"] %>\n" }
  assert_equal [], page('<%= render "row", options: { size: 1 } %><%= render "row", options: { "size" => 1 } %>', "@none = 1", row).findings
end

test "silent: a Hash that Ruby writes more keys in" do
  ['@totals["paid"] = 5', '@totals["paid"] ||= 5', '@totals.store("paid", 5)', '@totals.merge!("paid" => 5)',
   "fill(@totals)"].each do |line|
    assert_equal [line, []], [line, page('<%= @totals["paid"] %>', "#{TOTALS}; #{line}").findings]
  end
end

test "a count_by, whose keys are Strings, read by an Integer" do
  counts = "@sizes = Comment.all.count_by(:article_id)"
  app = page("<%= @sizes[@article.id] %>", counts)
  assert_equal ["#{SHOW}:1 error template-hash-key: the keys of this query's Hash are Strings, and this one is an Integer"],
               app.findings
  assert_repaired app, "<%= @sizes[@article.id.to_s] %>"
  ["<%= @sizes[@article.id.to_s] %>", "<%= @sizes[@article.title] %>", "<%= @sizes[params[:id]] %>"].each do |tags|
    assert_equal [tags, []], [tags, page(tags, counts).findings]
  end
end

Cybertrain::Test.run!
