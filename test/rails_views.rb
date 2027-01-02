# The same templates in Rails and here (docs/guide/template-language.md):
# every case of test/fixtures/rails_views is rendered and compared, white
# space included but for the order of a tag's attributes
# (RailsViews.normalized), with what Rails 8.1 makes of it, which
# script/rails-view-parity wrote to the snapshots beside them.
# test/support/rails_views.rb says how the files are laid out.
#
# A case that differs is listed in RAILS_VIEWS_DIFFER with the reason, and
# what it gives here is in test/fixtures/rails_views/differ.expected, so that
# a change which still differs is noticed too. It fails when it no longer
# differs: take it off the list then. Run with RAILS_VIEWS_WRITE=1 to write
# that file anew, and read its diff.
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require_relative "support/rails_views"
require_relative "fixtures/rails_views/values"

# The record of the values, and its routes, as in script/rails-view-parity.
class RailsViewPost < Cybertrain::Model
  def self.make(id, title)
    post = RailsViewPost.new
    post.given!(id || 0, title)
    post
  end

  # One with more attributes, and errors on those named.
  def self.full(values, wrong)
    post = make(3, "Pie & <i>")
    post.values = values
    wrong.each { |name| post.errors.add(name, "is invalid") }
    post
  end

  attr_writer :values

  def given!(id, title)
    set_id(id)
    mark_persisted! if id > 0
    @title = title
    nil
  end

  def model_name = "Post"

  def read_attribute(name)
    case name
    when :id then @id
    when :title then @title
    else (@values || {})[name]
    end
  end
end

Cybertrain::Views.url_resolver = lambda do |name, args, options|
  ids = args.map { |arg| Cybertrain::Gen.param(arg) }
  path = case name
         when "posts_path" then "/posts"
         when "post_path" then "/posts/#{ids[0]}"
         when "post_posts_path" then "/posts/#{ids[0]}/posts"
         when "admin_posts_path" then "/admin/posts"
         when "admin_post_path" then "/admin/posts/#{ids[0]}"
         else raise ArgumentError, "unknown route helper '#{name}'"
         end
  Cybertrain::Gen.with_options(path, options)
end

RAILS_VIEWS_DIFFER = {
  "control/trailing_rescue_of_an_unknown_method" =>
    "on purpose: `rescue` does not hide a method that templates do not have",
  "hash_keys/group_by" => "no method `odd?` yet",
  "local_assigns/keys_in_a_collection" => "a collection's partial gets no `_iteration`",
  "partials/collection_iteration" => "a collection's partial gets no `_iteration`",
  "partials/object" => "no `object:` of render yet",
  "partials/partial_and_a_layout" => "render ignores `layout:` of a partial",
  "partials/with_a_block" => "no `render layout:` with a block yet"
}.freeze

RAILS_VIEWS_SOURCES = RailsViews.sources
RAILS_VIEWS_CASES = RailsViews.cases(RAILS_VIEWS_SOURCES)

# eager: false: a template that does not parse fails its own case only.
Cybertrain::Views.configure_embedded(RAILS_VIEWS_SOURCES, eager: false)

# What a name of app/assets is here: the directories below public/ where Rails
# looks for a file when it has no asset pipeline, as in script/rails-view-parity.
def rails_views_asset(name)
  case name
  when "logo.png", "logo.svg", "favicon.ico" then "/images/#{name}"
  when "a.js", "b.js", "a.min.js", "sub/a.js" then "/javascripts/#{name}"
  when "a.css", "b.css" then "/stylesheets/#{name}"
  when "clip.mp4", "clip.ogv" then "/videos/#{name}"
  when "song.mp3" then "/audios/#{name}"
  else ""
  end
end
Cybertrain::Assets.install(->(name) { rails_views_asset(name) }, "{}", Array.new(0) { "" })

def rails_views_render(name)
  subject = RailsViews.subject(name)
  env = Cybertrain::Rendering.page_env(RailsViewValues.assigns, RailsViewValues.locals, Cybertrain::Flash.new,
                                       Cybertrain::Params.of_hash({ "q" => "" }), subject)
  helpers = Cybertrain::Template::Helpers.new(nil)
  layout = RailsViews.layout(name, RAILS_VIEWS_SOURCES)
  engine = Cybertrain::Views.configured_engine
  return engine.render(name, env, helpers).to_s if layout.empty?

  engine.render_with_layout(name, layout, env, helpers).to_s
end

# The page as a snapshot has it, or the error.
def rails_views_page(name)
  page = ""
  begin
    page = RailsViews.visible(rails_views_render(name))
  rescue StandardError => e
    page = "#{e.class.name}: #{e.message}\n"
  end
  page
end

if ENV["RAILS_VIEWS_WRITE"] == "1"
  File.write(RailsViews::DIFFER,
             RAILS_VIEWS_DIFFER.keys.map { |name| RailsViews.heading(name) + rails_views_page(name) }.join)
end
# What the listed cases give, by "subject/case".
RAILS_VIEWS_OURS = RailsViews.pages(RailsViews::DIFFER)

# What is wrong with a case, "" for nothing.
def rails_views_fault(name, rails)
  return "#{name}: no snapshot: run script/rails-view-parity\n" if rails.empty?

  ours = rails_views_page(name)
  same = RailsViews.normalized(ours) == RailsViews.normalized(rails)
  listed = RAILS_VIEWS_DIFFER.key?(name)
  if listed
    return "#{name}: no longer differs: take it off RAILS_VIEWS_DIFFER\n" if same

    known = RAILS_VIEWS_OURS[name].to_s
    return "" if ours == known

    return "#{name}: still differs, in another way:\n--- Rails\n#{rails}--- before\n#{known}--- CyberTrain\n#{ours}"
  end
  return "" if same

  "#{name}:\n--- Rails\n#{rails}--- CyberTrain\n#{ours}"
end

RAILS_VIEWS_CASES.map { |name| RailsViews.subject(name) }.uniq.each do |subject|
  test "#{subject} renders as in Rails" do
    snapshot = RailsViews.pages(RailsViews.snapshot_path(subject))
    names = RAILS_VIEWS_CASES.select { |name| RailsViews.subject(name) == subject }
    # One assertion for a subject, so that a new case leaves this test's own
    # snapshot as it is.
    faults = names.map { |name| rails_views_fault(name, snapshot[name].to_s) }.reject { |fault| fault.empty? }
    puts faults.join unless faults.empty?
    assert_equal 0, faults.size
    assert_equal names, snapshot.keys
  end
end

test "two pages are compared without what has no meaning in HTML" do
  assert_equal "a < b <p a=\"1\"  b='>' c>x</p>", RailsViews.normalized("a < b <p c  a=\"1\" b='>'>x</p>")
  assert_equal "<input a=\"1\" type=\"text\"><br><path d=\"m\" />",
               RailsViews.normalized("<input type=\"text\" a=\"1\" /><br /><path d=\"m\" />")
  # One written twice, a value, a space and a text stay as they are.
  assert_equal "<p a=\"2\" a=\"1\"\n  b=\"x  y\">é</p>\n", RailsViews.normalized("<p b=\"x  y\" a=\"2\"\n  a=\"1\">é</p>\n")
  refute RailsViews.normalized("<p a=\"1\">") == RailsViews.normalized("<p a=\"1\" a=\"1\">")
  refute RailsViews.normalized("<p a=\"1\" a=\"2\">") == RailsViews.normalized("<p a=\"2\" a=\"1\">")
  ["<!-- <p b a> -->", "<script b>x = '<p b a>'</script>", "<STYLE>/* <p b a> */</STYLE>", "<!-- <p b a>", "<script>'<p b a>'"].each do |raw|
    assert_equal raw, RailsViews.normalized(raw)
  end
  assert_equal "<!-- <p b a> --><p a b><script a b></script><p a b>", RailsViews.normalized("<!-- <p b a> --><p b a><script b a></script><p b a>")
  assert_equal "<p a=\"<", RailsViews.normalized("<p a=\"<")
end

test "every case listed as different is there, with what it gives" do
  assert_equal "", RAILS_VIEWS_DIFFER.keys.reject { |name| RAILS_VIEWS_CASES.include?(name) }.join(", ")
  assert_equal RAILS_VIEWS_DIFFER.keys, RAILS_VIEWS_OURS.keys
end

Cybertrain::Test.run!
