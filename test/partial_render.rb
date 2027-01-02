require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/cache"

# `render` of a partial with a block, `layout:`, `object:`, `cached:` and
# `formats:`: what raises, what the cache holds, and what test/rails_views.rb
# does not compare with Rails. cybertrain/model links SQLite through FFI, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

PARTIALS = {
  "posts/_row.html.erb" => "<p><%= word %></p>",
  "posts/_comma.html.erb" => "<%= word %>,",
  "posts/_box.html.erb" => "[<%= yield %>]",
  "posts/_pass.html.erb" => "<%= render \"call\", f: -> { yield } %>",
  "posts/_call.html.erb" => "(<%= f.call %><%= yield %>)",
  "posts/_options.html.erb" => "<%= yield 1, size: 2 %>",
  "posts/_list.html.erb" => "<%= yield *[1, 2, 3] %>",
  "posts/_turn.html.erb" => "<%= word_iteration.skip %>",
  "posts/_lines.html.erb" => "\n\n<%= yield %>",
  "posts/_title.html.erb" => "<%= t \".x\", default: \"none\" %>/<%= yield %>",
  "posts/_state.html.erb" => "<% @n = 1 %><%= yield %><%= @n %>",
  "partial_notes/_partial_note.html.erb" => "<%= partial_note.word %><%= mark %>,",
  "posts/_kept.html.erb" => "<%= kept %>:<%= kept_counter %>:<%= @seen %>;",
  "posts/_chart.svg.erb" => "<svg><%= render \"row\", word: word %><%= render \"part\" %></svg>",
  "posts/_drawing.svg.erb" => "<svg><%= render partial: \"inner\", collection: [1], cached: true %></svg>",
  "posts/_part.svg.erb" => "<g/>",
  "posts/_part.html.erb" => "html",
  "posts/_same.html.erb" => "<%= same %>",
  "posts/_same.text.erb" => "<%= same %>",
  "posts/_block.html.erb" => "<% cache \"k\" do %><%= word %><% end %>",
  "posts/_block.text.erb" => "<% cache \"k\" do %><%= word %><% end %>",
  "posts/_inner.html.erb" => "<%= render \"part\" %><%= inner %>",
  "posts/_plain.text.erb" => "<%= word %>",
  "posts/_strict.html.erb" => "<%# locals: (word:) %><%= word %>",
  "posts/_strict_box.html.erb" => "<%# locals: (title:) %><%= title %><%= yield %>"
}.freeze

class PartialNote < Cybertrain::Model
  def initialize(id, word)
    super()
    set_id(id)
    @word = word
  end

  def model_name = "PartialNote"

  def read_attribute(name) = name == :word ? @word : nil
end

class PartialNoteRelation < Cybertrain::Relation
  def to_a = [PartialNote.new(1, "One"), PartialNote.new(2, "Two")]
end

Cybertrain::Views.configure_embedded(PARTIALS)
Cybertrain::DB.connect(":memory:", size: 1)

def partial_page(src, seen = "")
  template = Cybertrain::Template::Template.parse(src, "posts/page")
  env = Cybertrain::Template::Interpreter.empty_hash
  env["__template_dir"] = "posts"
  env["@seen"] = seen
  env["words"] = ["a", "<b>"]
  env["word"] = "w"
  env["notes"] = PartialNoteRelation.new("partial_notes")
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

def partial_error(src)
  message = ""
  begin
    partial_page(src)
  rescue StandardError => e
    message = e.message
  end
  message
end

teardown do
  Cybertrain.config.perform_caching = false
end

test "a block sees the variables where it is written, and its errors name its own line" do
  assert_equal "[w]", partial_page("<%= render \"box\" do %><%= word %><% end %>")
  assert_equal "posts/page:2: undefined helper 'nope'", partial_error("<%= render \"lines\" do %>\n<%= nope %><% end %>")
  assert_equal "11", partial_page("<%= render \"state\" do %><%= @n %><% end %>")
  assert_equal "[posts/page.html.erb]",
               partial_page("<% f = -> { \"posts/page.html.erb\" } %><%= render \"box\" do %><%= f.call %><% end %>")
end

test "yield gives the block its arguments" do
  assert_equal "1/2", partial_page("<%= render \"options\" do |n, options| %><%= n %>/<%= options[:size] %><% end %>")
  assert_equal "1/2", partial_page("<%= render \"list\" do |a, b| %><%= a %>/<%= b %><% end %>")
end

test "a lambda yields to the block of the partial it is written in" do
  assert_equal "(x)", partial_page("<%= render \"pass\" do %>x<% end %>")
end

test "a block leaves for `next`, not for `break`" do
  assert_equal "[a]", partial_page("<%= render \"box\" do %>a<% next if word == \"w\" %>b<% end %>")
  assert_equal "posts/page:1: 'break' out of a partial's block is not supported in templates",
               partial_error("<%= render \"box\" do %>a<% break %><% end %>")
end

test "options that render has not, or not together, raise by name" do
  assert_equal "posts/page:1: render takes no option 'word': a partial's locals go into locals: { word: ... }",
               partial_error("<%= render partial: \"row\", word: 1 %>")
  assert_equal "posts/page:1: render variants: is not supported in a template: name the partial's file",
               partial_error("<%= render partial: \"row\", variants: :phone %>")
  assert_equal "posts/page:1: render template: is not supported in a template: make it a partial, and render that",
               partial_error("<%= render template: \"posts/row\" %>")
  assert_equal "posts/page:1: render takes object: or collection:, not both",
               partial_error("<%= render partial: \"row\", object: 1, collection: [1] %>")
  assert_equal "posts/page:1: render needs a partial name", partial_error("<%= render layout: \"box\" %>")
  assert_equal "posts/page:1: render needs a partial name", partial_error("<%= render partial: nil %>")
  assert_equal "posts/page:1: render needs a partial name", partial_error("<%= render nil %>")
  assert_equal "posts/page:1: render takes no block for a collection",
               partial_error("<%= render layout: \"box\", collection: words do %>x<% end %>")
  assert_equal "posts/page:1: render takes no block for a collection", partial_error("<%= render words do %>x<% end %>")
  assert_equal "posts/page:1: 'render partial:' takes no block: write 'render layout: \"name\" do' or 'render \"name\" do'",
               partial_error("<%= render partial: \"row\" do %>x<% end %>")
  assert_equal "posts/page:1: render with a block takes the partial around it as layout:, without partial:",
               partial_error("<%= render({ partial: \"row\", layout: \"box\" }) do %>x<% end %>")
  assert_equal "posts/page:1: render as: \"a b\" is no name for a local",
               partial_error("<%= render partial: \"row\", collection: words, as: \"a b\" %>")
  assert_equal "posts/page:1: render collection: must be an Array, got x", partial_error("<%= render partial: \"row\", collection: \"x\" %>")
  assert_equal "posts/page:1: render expects records in a collection, got a", partial_error("<%= render words %>")
  assert_equal "posts/_turn.html.erb:1: undefined method 'skip' for Cybertrain::Template::PartialIteration",
               partial_error("<%= render partial: \"turn\", collection: words, as: :word %>")
end

test "strict locals of a partial and of its layout" do
  assert_equal "[w]", partial_page("<%= render partial: \"strict\", layout: \"box\", locals: { word: word } %>")
  assert_equal "posts/page:1: missing local 'title' for posts/_strict_box.html.erb",
               partial_error("<%= render partial: \"row\", layout: \"strict_box\", locals: { word: word } %>")
  assert_equal "Tw", partial_page("<%= render \"strict_box\", title: \"T\" do %><%= word %><% end %>")
end

test "a relation is rendered as its records" do
  assert_equal "One!,Two!,", partial_page("<%= render notes, mark: \"!\" %>")
  assert_equal "One!,Two!,", partial_page("<%= render partial: notes, locals: { mark: \"!\" } %>")
  assert_equal "One!,w,Two!,",
               partial_page("<%= render partial: notes, spacer_template: \"comma\", locals: { mark: \"!\", word: word } %>")
  assert_equal "One-,Two-,",
               partial_page("<%= render partial: \"partial_notes/partial_note\", collection: notes, locals: { mark: \"-\" } %>")
  assert_equal "posts/page:1: render takes no block for a collection", partial_error("<%= render notes do %>x<% end %>")
end

test "an empty collection looks for its partial, as in Rails" do
  assert_equal "", partial_page("<%= render partial: \"row\", collection: [], layout: \"box\" %>")
  assert_includes partial_error("<%= render partial: \"gone\", collection: [] %>"), "posts/_gone.html.erb"
  assert_includes partial_error("<%= render partial: \"row\", collection: [], layout: \"gone\" %>"), "posts/_gone.html.erb"
  assert_equal "", partial_page("<%= render partial: [], layout: \"gone\" %>")
end

test "what the block assigns with formats: stays, and the format ends with the render" do
  assert_equal "[x]2html",
               partial_page("<% n = 1 %><%= render layout: \"box\", formats: [:html] do %><% n += 1 %>x<% end %><%= n %><%= render \"part\" %>")
  assert_equal "<g/>html", partial_page("<%= render partial: \"part\", formats: :svg %><%= render \"part\" %>")
  assert_includes partial_error("<%= (render partial: \"chart\", formats: :svg, locals: { word: nope }) %>"), "nope"
end

test "formats: takes the partial's file, and holds for what that renders" do
  # _row has no .svg.erb file.
  assert_equal "<svg><p>&lt;b&gt;</p><g/></svg>", partial_page("<%= render partial: \"chart\", formats: :svg, locals: { word: words[1] } %>")
  assert_equal "<b>", partial_page("<%= render partial: \"plain\", formats: [:text], locals: { word: words[1] } %>")
  assert_equal "html", partial_page("<%= render partial: \"part\", formats: [:json, :html] %>")
  assert_equal "posts/page:1: Missing template posts/_row.json.erb",
               partial_error("<%= render partial: \"row\", formats: [:json] %>")
  assert_equal "posts/page:1: render formats: \"../x\" is no format", partial_error("<%= render partial: \"row\", formats: \"../x\" %>")
end

test "cached: keeps each item's HTML under the item, or what a lambda makes of it" do
  Cybertrain.config.perform_caching = true
  list = "<%= render partial: \"kept\", collection: words, cached: true %>"
  assert_equal "a:0:1;&lt;b&gt;:1:1;", partial_page(list, "1")
  assert_equal "a:0:1;&lt;b&gt;:1:1;", partial_page(list, "2")
  # The other items are rendered, each with its own place in the list.
  assert_equal "c:0:3;a:0:1;", partial_page("<%= render partial: \"kept\", collection: [\"c\", \"a\"], cached: true %>", "3")
  keyed = "<%= render partial: \"kept\", collection: words, cached: ->(word) { [word, @seen] } %>"
  assert_equal "a:0:4;&lt;b&gt;:1:4;", partial_page(keyed, "4")
  assert_equal "a:0:5;&lt;b&gt;:1:5;", partial_page(keyed, "5")
  # One partial is not kept, as in Rails.
  assert_equal "x:0:6;", partial_page("<%= render partial: \"kept\", locals: { kept: \"x\", kept_counter: 0 }, cached: true %>", "6")
  assert_equal "a:0:7;&lt;b&gt;:1:7;", partial_page(list.sub("true", "false"), "7")
end

test "what is kept of one format is not served in another" do
  Cybertrain.config.perform_caching = true
  list = "<%= render partial: \"same\", formats: [:text], collection: [\"<i>\"], cached: true %>"
  assert_equal "<i>", partial_page(list)
  assert_equal "&lt;i&gt;", partial_page(list.sub("formats: [:text], ", ""))
  assert_equal "<i>", partial_page(list)
  block = "<%= render partial: \"block\", formats: [:text], locals: { word: words[1] } %>"
  assert_equal "<b>", partial_page(block)
  assert_equal "&lt;b&gt;", partial_page(block.sub("formats: [:text], ", ""))
  # _inner has one file, but what it renders follows the format.
  assert_equal "<svg><g/>1</svg>", partial_page("<%= render partial: \"drawing\", formats: [:svg] %>")
  assert_equal "html1", partial_page("<%= render partial: \"inner\", collection: [1], cached: true %>")
end

test "cached: renders every time while perform_caching is off" do
  list = "<%= render partial: \"kept\", collection: words, cached: true %>"
  assert_equal "a:0:8;&lt;b&gt;:1:8;", partial_page(list, "8")
end

Cybertrain::Test.run!
