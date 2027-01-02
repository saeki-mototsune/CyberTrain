require "tmpdir"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"

# `render component:` (docs/design.md D38): component classes and the ComponentRenderGen::Components
# table hand-written in the shape gen/components.rb emits, templates in a
# temporary app/views + app/components tree.
#
# cybertrain/model links SQLite through FFI, so this program cannot run under
# CRuby: its snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

class ComponentRenderCardComponent < Cybertrain::Component
  def initialize(title:, value: 0)
    @title = title
    @value = value
  end

  def value_text = "#{@value} pts"

  # What gen/components.rb emits for this class.
  def view_assigns
    { "title" => @title, "value" => @value }
  end

  def call_view_method(name)
    case name
    when :value_text then value_text
    else nil
    end
  end

  def view_method?(name)
    case name
    when "value_text" then true
    else false
    end
  end

  def component_name
    "card"
  end

  def component_template
    "__components/card_component.html.erb"
  end
end

class FrameComponent < Cybertrain::Component
  def initialize(label:)
    @label = label
  end

  def view_assigns
    { "label" => @label }
  end

  def component_name
    "frame"
  end

  def component_template
    "__components/frame_component.html.erb"
  end
end

# Renders a bare partial: it must come from app/components/, not from the
# views directory of the same name.
class BadgeComponent < Cybertrain::Component
  def initialize(label:)
    @label = label
  end

  def view_assigns
    { "label" => @label }
  end

  def component_name
    "badge"
  end

  def component_template
    "__components/badge_component.html.erb"
  end
end

# A view method its own template calls, and a partial that must not see it.
class ProbeComponent < Cybertrain::Component
  def secret = "s3"

  def call_view_method(name)
    case name
    when :secret then secret
    else nil
    end
  end

  def view_method?(name)
    case name
    when "secret" then true
    else false
    end
  end

  def component_name
    "probe"
  end

  def component_template
    "__components/probe_component.html.erb"
  end
end

# Renders itself without end, to reach max_render_depth.
class LoopComponent < Cybertrain::Component
  def component_name
    "loop"
  end

  def component_template
    "__components/loop_component.html.erb"
  end
end

# A collection component: its only required keyword is named after it, and
# it declares the counter.
class CommentComponent < Cybertrain::Component
  def initialize(comment:, comment_counter: 0)
    @comment = comment
    @comment_counter = comment_counter
  end

  def view_assigns
    { "comment" => @comment, "comment_counter" => @comment_counter }
  end

  def component_name
    "comment"
  end

  def component_template
    "__components/comment_component.html.erb"
  end

  def self.with_collection(items)
    Cybertrain::ComponentCollection.new("comment", "comment", items, true)
  end
end

# Named after its keyword too, without a counter.
class PillComponent < Cybertrain::Component
  def initialize(pill:)
    @pill = pill
  end

  def view_assigns
    { "pill" => @pill }
  end

  def component_name
    "pill"
  end

  def component_template
    "__components/pill_component.html.erb"
  end

  def self.with_collection(items)
    Cybertrain::ComponentCollection.new("pill", "pill", items, false)
  end
end

# Public methods with parameters its template calls with arguments, in the
# shape gen/components.rb emits (view_method_with_args? /
# call_view_method_with, HelpersEmitter's arms).
class TallyComponent < Cybertrain::Component
  def initialize(count:)
    @count = count
  end

  def view_assigns
    { "count" => @count }
  end

  def times(n) = Cybertrain::Cast.int(@count) * Cybertrain::Cast.int(n)

  def label(text, suffix = "!", tone: "plain") = "#{tone}:#{text}#{suffix}"

  def view_method_with_args?(name)
    case name
    when "times", "label" then true
    else false
    end
  end

  def call_view_method_with(name, args, kwargs)
    case name
    when "times"
      Cybertrain::Template::Helpers.helper_arity!(name, args, 1, 1)
      Cybertrain::Template::Helpers.helper_no_keywords!(name, kwargs)
      times(args[0])
    when "label"
      Cybertrain::Template::Helpers.helper_arity!(name, args, 1, 2)
      Cybertrain::Template::Helpers.helper_keywords!(name, kwargs, ["tone"], 0)
      if args.size >= 2 && kwargs.key?("tone") then label(args[0], args[1], tone: kwargs["tone"])
      elsif args.size >= 2 then label(args[0], args[1])
      elsif kwargs.key?("tone") then label(args[0], tone: kwargs["tone"])
      else label(args[0])
      end
    else nil
    end
  end

  def component_name
    "tally"
  end

  def component_template
    "__components/tally_component.html.erb"
  end
end

module ComponentRenderGen
  module Components
    def self.build(name, kwargs)
      case name
      when "card"
        Cybertrain::Component.check_keywords!(name, kwargs, ["title", "value"], 1)
        if kwargs.key?("value") then ::ComponentRenderCardComponent.new(title: kwargs["title"], value: kwargs["value"])
        else ::ComponentRenderCardComponent.new(title: kwargs["title"])
        end
      when "frame"
        Cybertrain::Component.check_keywords!(name, kwargs, ["label"], 1)
        ::FrameComponent.new(label: kwargs["label"])
      when "badge"
        Cybertrain::Component.check_keywords!(name, kwargs, ["label"], 1)
        ::BadgeComponent.new(label: kwargs["label"])
      when "probe"
        Cybertrain::Component.check_keywords!(name, kwargs, Array.new(0) { "" }, 0)
        ::ProbeComponent.new
      when "tally"
        Cybertrain::Component.check_keywords!(name, kwargs, ["count"], 1)
        ::TallyComponent.new(count: kwargs["count"])
      when "loop"
        Cybertrain::Component.check_keywords!(name, kwargs, Array.new(0) { "" }, 0)
        ::LoopComponent.new
      when "comment"
        Cybertrain::Component.check_collection_keywords!(name, kwargs) if kwargs.key?("collection")
        return ::CommentComponent.with_collection(kwargs["collection"]) if kwargs.key?("collection")

        Cybertrain::Component.check_keywords!(name, kwargs, ["comment", "comment_counter"], 1)
        if kwargs.key?("comment_counter") then ::CommentComponent.new(comment: kwargs["comment"], comment_counter: kwargs["comment_counter"])
        else ::CommentComponent.new(comment: kwargs["comment"])
        end
      when "pill"
        Cybertrain::Component.check_collection_keywords!(name, kwargs) if kwargs.key?("collection")
        return ::PillComponent.with_collection(kwargs["collection"]) if kwargs.key?("collection")

        Cybertrain::Component.check_keywords!(name, kwargs, ["pill"], 1)
        ::PillComponent.new(pill: kwargs["pill"])
      else
        raise Cybertrain::Component::Unknown, "no component '#{name}' (app/components/#{name}_component.rb, then `spin run gen`)"
      end
    end
  end
end

Cybertrain::Views.component_builder = ->(name, kwargs) { ComponentRenderGen::Components.build(name, kwargs) }

ROOT = Dir.mktmpdir("cybertrain-component-render")
FILES = {
  "app/components/card_component.html.erb" => "<div class=\"card\"><h3><%= @title %></h3><p><%= value_text %></p><%= content %></div>",
  "app/components/frame_component.html.erb" => "<section><%= @label %>:<%= render component: \"card\", title: @label %>|<%= render \"shared/note\", text: @label %></section>",
  "app/components/loop_component.html.erb" => "<%= render component: \"loop\" %>",
  "app/components/comment_component.html.erb" => "<li><%= @comment_counter %>:<%= @comment %></li>",
  "app/components/pill_component.html.erb" => "<i><%= @pill %></i>",
  "app/components/tally_component.html.erb" => "<%= times(3) %>|<%= label(@count) %>|<%= label \"a\", \"?\", tone: \"hot\" %>|<%= label(\"b\", tone: \"cold\") %>",
  "app/views/shared/_note.html.erb" => "<i><%= text %></i>",
  "app/components/probe_component.html.erb" => "<%= secret %>|<%= render \"shared/probe\" %>",
  "app/views/shared/_probe.html.erb" => "<%= secret %>",
  # A ComponentsController's views: app/views/components/ is a view
  # directory like any other, beside the component of the same name.
  "app/views/components/_card.html.erb" => "<p>the view <%= title %></p>",
  "app/views/components/card_component.html.erb" => "<p>a page</p>",
  # A bare partial from a component template, and a view partial of the
  # same name that must not be picked instead.
  "app/components/badge_component.html.erb" => "<%= render \"chip\", text: @label %>",
  "app/components/_chip.html.erb" => "<em>component chip <%= text %></em>",
  "app/views/components/_chip.html.erb" => "<em>view chip <%= text %></em>"
}
DIRS = ["app", "app/views", "app/views/shared", "app/views/components", "app/components"]
DIRS.each { |d| Dir.mkdir("#{ROOT}/#{d}") }
FILES.each_key { |f| File.write("#{ROOT}/#{f}", FILES[f]) }
at_exit do
  FILES.each_key { |f| File.delete("#{ROOT}/#{f}") }
  DIRS.reverse.each { |d| Dir.rmdir("#{ROOT}/#{d}") }
  Dir.rmdir(ROOT)
end
Cybertrain::Views.configure("#{ROOT}/app/views", cache: false)

def render_inline(src, max_depth = 12)
  template = Cybertrain::Template::Template.parse(src, "pages/inline")
  env = { "__template_dir" => "pages" }
  env["v"] = 2
  env["comments"] = ["a", "<b>"]
  env["none"] = Array.new(0) { "" }
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil), max_depth).render(template, env)
end

def render_error(src, max_depth = 12)
  msg = ""
  begin
    render_inline(src, max_depth)
  rescue Cybertrain::Component::Unknown => e
    msg = "Unknown: #{e.message}"
  rescue StandardError => e
    msg = e.message
  end
  msg
end

test "render component: renders the template with the ivars, view methods and an empty content" do
  assert_equal "<div class=\"card\"><h3>T &amp; U</h3><p>2 pts</p></div>", render_inline("<%= render component: \"card\", title: \"T & U\", value: v %>")
end

test "an omitted keyword gets initialize's own default" do
  assert_equal "<div class=\"card\"><h3>T</h3><p>0 pts</p></div>", render_inline("<%= render component: \"card\", title: \"T\" %>")
end

test "a block becomes the content, unescaped" do
  html = render_inline("<%= render component: \"card\", title: \"T\" do %><b><%= v %></b><% end %>")
  assert_equal "<div class=\"card\"><h3>T</h3><p>0 pts</p><b>2</b></div>", html
end

test "components render other components and partials" do
  assert_equal "<section>L:<div class=\"card\"><h3>L</h3><p>0 pts</p></div>|<i>L</i></section>", render_inline("<%= render component: \"frame\", label: \"L\" %>")
end

test "an unknown component raises Component::Unknown with the file hint" do
  msg = render_error("<%= render component: \"nope\" %>")
  assert_equal "Unknown: no component 'nope' (app/components/nope_component.rb, then `spin run gen`)", msg
end

test "keywords are checked" do
  assert_equal "pages/inline:1: missing keyword 'title' for component 'card'", render_error("<%= render component: \"card\" %>")
  assert_equal "pages/inline:1: unknown keyword 'titel' for component 'card' (known: title, value)", render_error("<%= render component: \"card\", title: \"x\", titel: \"y\" %>")
end

test "a partial rendered from a component does not see the component's view methods" do
  assert_equal "shared/_probe.html.erb:1: undefined helper 'secret'", render_error("<%= render component: \"probe\" %>")
end

test "the block that a component gives a partial sees the component's view methods, the partial does not" do
  sources = {
    "__components/probe_component.html.erb" =>
      "<%= secret %><%= render \"shared/hull\" do %><%= secret %><%= render component: \"tally\", count: 2 %><% end %><%= secret %>",
    "__components/tally_component.html.erb" => "<%= times(3) %>",
    "shared/_hull.html.erb" => "[<%= yield %><%= defined?(secret) %>]"
  }
  Cybertrain::Views.configure_embedded(sources)
  page = render_inline("<%= render component: \"probe\" %>")
  Cybertrain::Views.configure("#{ROOT}/app/views", cache: false)
  assert_equal "s3[s36]s3", page
end

test "component nesting counts toward max_render_depth" do
  assert_includes render_error("<%= render component: \"loop\" %>", 4), "partial nesting too deep (> 4)"
end

test "a view under app/views/components/ and a component render side by side" do
  assert_equal "<p>the view V</p>", Cybertrain::Views.render_partial("components/card", title: "V")
  env = { "__template_dir" => "components" }
  env["v"] = 2
  page = Cybertrain::Views.configured_engine.render("components/card_component", env, Cybertrain::Template::Helpers.new(nil))
  assert_equal "<p>a page</p>", page
  assert_equal "<div class=\"card\"><h3>C</h3><p>0 pts</p></div>", render_inline("<%= render component: \"card\", title: \"C\" %>")
end

test "the same, from embedded templates" do
  sources = {
    "components/_card.html.erb" => "<p>embedded view <%= title %></p>",
    "__components/card_component.html.erb" => "<b><%= @title %></b>",
    "__components/badge_component.html.erb" => "<%= render \"chip\", text: @label %>",
    "__components/_chip.html.erb" => "[<%= text %>]",
    "components/_chip.html.erb" => "view chip"
  }
  Cybertrain::Views.configure_embedded(sources)
  view = Cybertrain::Views.render_partial("components/card", title: "V")
  component = render_inline("<%= render component: \"card\", title: \"C\" %>")
  badge = render_inline("<%= render component: \"badge\", label: \"B\" %>")
  Cybertrain::Views.configure("#{ROOT}/app/views", cache: false)
  assert_equal "<p>embedded view V</p>", view
  assert_equal "<b>C</b>", component
  assert_equal "[B]", badge
end

test "a bare partial in a component template comes from app/components/, not app/views/components/" do
  assert_equal "<em>component chip B</em>", render_inline("<%= render component: \"badge\", label: \"B\" %>")
end

test "a component's methods with parameters take the template's arguments" do
  assert_equal "6|plain:2!|hot:a?|cold:b!", render_inline("<%= render component: \"tally\", count: 2 %>")
end

test "the derived names of the base class" do
  assert_equal "admin/user_row", Cybertrain::Component.name_for("Admin::UserRowComponent")
  assert_equal "card", Cybertrain::Component.name_for("CardComponent")
  assert_equal "", Cybertrain::Component.new.content.to_s
end

test "CommentComponent.with_collection(items) and render component: collection:" do
  assert_equal "<li>0:a</li><li>1:&lt;b&gt;</li>", Cybertrain::Views.render_component(CommentComponent.with_collection(["a", "<b>"]))
  assert_equal "<li>0:a</li><li>1:&lt;b&gt;</li>", render_inline("<%= render component: \"comment\", collection: comments %>")
  # Without a declared counter, only the item.
  assert_equal "<i>a</i><i>&lt;b&gt;</i>", render_inline("<%= render component: \"pill\", collection: comments %>")
  assert_equal "", render_inline("<%= render component: \"comment\", collection: none %>")
  assert_equal "pages/inline:1: render component: collection: must be an Array, got 2", render_error("<%= render component: \"comment\", collection: v %>")
  assert_equal "pages/inline:1: unknown keyword 'collection' for component 'card' (known: title, value)",
               render_error("<%= render component: \"card\", title: \"x\", collection: comments %>")
  # Another keyword next to collection: is refused, not dropped.
  assert_equal "pages/inline:1: component 'comment' with collection: takes no other keyword (given comment_counter, extra)",
               render_error("<%= render component: \"comment\", collection: comments, comment_counter: 1, extra: 2 %>")
end

Cybertrain::Test.run!
