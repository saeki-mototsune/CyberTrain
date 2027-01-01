require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"

# Which names a template sees: `@title` and `title` are two variables, a
# partial has the instance variables and the locals it is given, a layout the
# locals of `render locals:`, a component's template the component.

class ScopeRecord < Cybertrain::Model
  def initialize(id, title)
    super()
    set_id(id)
    mark_persisted!
    @title = title
  end

  def model_name = "Comment"

  def read_attribute(name)
    case name
    when :id then @id
    when :title then @title
    else nil
    end
  end
end

# `@title` is the instance variable, `title` the method.
class ScopeCardComponent < Cybertrain::Component
  def initialize(title:)
    @title = title
    @note = "n"
  end

  def title = "<#{@title}>"

  # What gen/components.rb emits for this class.
  def view_assigns
    { "title" => @title, "note" => @note }
  end

  def call_view_method(name)
    case name
    when :title then title
    else nil
    end
  end

  def view_method?(name)
    case name
    when "title" then true
    else false
    end
  end

  def component_name = "scope_card"
  def component_template = "__components/scope_card_component.html.erb"
end

# Stands for a partial that assigns an instance variable.
class ScopeHelpers < Cybertrain::Template::Helpers
  def app_helper_call(name, args, kwargs, block, interp, env)
    case name
    when "assign_t"
      env["@t"] = args[0]
      return ""
    end
    super(name, args, kwargs, block, interp, env)
  end
end

SCOPE_SOURCES = {
  "pages/_bare.html.erb" => "[<%= t2 %>]",
  "pages/_ivar.html.erb" => "[<%= @t %>]",
  "pages/_given.html.erb" => "[<%= x %>|<%= @x.nil? %>]",
  "pages/_assigns.html.erb" => "<% assign_t(\"set in the partial\") %>",
  "pages/_heading.html.erb" => "<% content_for :heading do %><%= x %>,<% end %>",
  "pages/_item.html.erb" => "<%= item %><%= item_counter %> <% seen = item %>",
  "pages/_leaky.html.erb" => "<% if item == \"b\" %><%= seen %><% end %><% seen = item %>",
  "pages/_next.html.erb" => "<%= @t %><% assign_t(item) %>",
  "pages/_outer.html.erb" => "<%= x %><%= render \"inner\" %>",
  "pages/_passing.html.erb" => "<%= x %><%= render \"inner\", x: x %>",
  "pages/_inner.html.erb" => "(<%= x %>)",
  "comments/_comment.html.erb" => "<%= comment.title %><%= @t %><%= comment_counter %> ",
  "pages/_requested.html.erb" => "<%= params.nil? %><%= flash[:notice] %>",
  "pages/given.html.erb" => "<%= x %><% x = \"page\" %><%= x %>",
  "pages/assigning.html.erb" => "<% y = \"page\" %><%= y %>",
  "pages/setting.html.erb" => "<% assign_t(\"page\") %><% content_for :heading, \"H\" %>p",
  "layouts/given.html.erb" => "<%= x %>:<%= yield %>",
  "layouts/assigned.html.erb" => "<%= y %>:<%= yield %>",
  "layouts/state.html.erb" => "<%= @t %>:<%= yield :heading %>:<%= yield %>",
  "__components/scope_card_component.html.erb" => "<%= @title %> <%= title %> <%= @note %><%= content %>"
}
Cybertrain::Views.configure_embedded(SCOPE_SOURCES)
Cybertrain::Views.component_builder = ->(name, kwargs) { ScopeCardComponent.new(title: kwargs["title"].to_s) }

def scope_env
  env = { "__template_dir" => [nil, 0, 0.0, "", true][3] }
  env["__template_dir"] = "pages"
  env["@t"] = "ivar"
  env["t2"] = "local"
  env["items"] = ["a", "b"]
  env["comments"] = [ScopeRecord.new(1, "first"), ScopeRecord.new(2, "second")]
  env
end

def scope_render(src, env = scope_env)
  template = Cybertrain::Template::Template.parse(src, "pages/inline")
  Cybertrain::Template::Interpreter.new(ScopeHelpers.new(nil)).render(template, env)
end

def scope_error(src)
  msg = ""
  begin
    scope_render(src)
  rescue StandardError => e
    msg = e.message
  end
  msg
end

def framed(page, layout)
  env = scope_env
  env["x"] = "given"
  Cybertrain::Views.configured_engine.render_with_layout(page, layout, env, ScopeHelpers.new(nil))
end

def framed_error(page, layout)
  msg = ""
  begin
    framed(page, layout)
  rescue StandardError => e
    msg = e.message
  end
  msg
end

test "@x and x are two variables" do
  env = scope_env
  env["@x"] = "ivar"
  env["x"] = "local"
  assert_equal "ivar local", scope_render("<%= @x %> <%= x %>", env)
  assert_equal "ivar|set", scope_render("<% y = \"set\" %><%= @t %>|<%= y %>")
  assert_equal "||true", scope_render("|<%= @t2 %>|<%= @y.nil? %>")
end

test "an undefined name says which instance variable there is" do
  env = scope_env
  env["@x"] = nil
  msg = ""
  begin
    scope_render("<%= x %>", env)
  rescue StandardError => e
    msg = e.message
  end
  assert_equal "pages/inline:1: undefined helper 'x' (did you mean @x?)", msg
  assert_equal "pages/inline:1: undefined helper 'y'", scope_error("<%= y %>")
end

test "a partial sees the instance variables and not its caller's locals" do
  assert_equal "[ivar]", scope_render("<%= render \"ivar\" %>")
  assert_equal "pages/_bare.html.erb:1: undefined helper 't2'", scope_error("<%= render \"bare\" %>")
  assert_equal "pages/_bare.html.erb:1: undefined helper 't2'", scope_error("<%= render partial: \"bare\", locals: { x: 1 } %>")
  assert_equal "[1|true]", scope_render("<%= render \"given\", x: 1 %>")
  # Nor what it is given reaches the caller.
  assert_equal "pages/inline:1: undefined helper 'x'", scope_error("<%= render \"given\", x: 1 %><%= x %>")
end

test "a partial in a partial needs the local passed again" do
  assert_equal "1(1)", scope_render("<%= render \"passing\", x: 1 %>")
  assert_equal "pages/_inner.html.erb:1: undefined helper 'x'", scope_error("<%= render \"outer\", x: 1 %>")
end

test "a partial's instance variables and content_for reach the caller" do
  assert_equal "set in the partial", scope_render("<%= render \"assigns\" %><%= @t %>")
  assert_equal "1,2,", scope_render("<%= render \"heading\", x: 1 %><%= render \"heading\", x: 2 %><%= yield :heading %>")
end

test "flash and params are in every template" do
  env = scope_env
  env["params"] = nil
  env["flash"] = { "notice" => "saved" }
  assert_equal "truesaved", scope_render("<%= render \"requested\" %>", env)
end

test "a collection's items see neither the caller's locals nor each other's" do
  assert_equal "a0 b1 ", scope_render("<%= render partial: \"item\", collection: items %>")
  assert_equal "pages/_leaky.html.erb:1: undefined helper 'seen'", scope_error("<%= render partial: \"leaky\", collection: items, as: :item %>")
  assert_equal "pages/_bare.html.erb:1: undefined helper 't2'", scope_error("<%= render partial: \"bare\", collection: items %>")
  assert_equal "firstivar0 secondivar1 ", scope_render("<%= render comments %>")
end

test "a collection's items share the instance variables and content_for, and the caller has them" do
  assert_equal "ivarab", scope_render("<%= render partial: \"next\", collection: items, as: :item %><%= @t %>")
  assert_equal "a,b,", scope_render("<%= render partial: \"heading\", collection: items, as: :x %><%= yield :heading %>")
end

test "a layout sees the locals of render, not those the page assigned" do
  assert_equal "given:givenpage", framed("pages/given", "layouts/given")
  assert_equal "layouts/assigned.html.erb:1: undefined helper 'y'", framed_error("pages/assigning", "layouts/assigned")
  assert_equal "page:H:p", framed("pages/setting", "layouts/state")
end

test "a component's template sees its instance variables and its methods" do
  assert_equal "T &lt;T&gt; n", scope_render("<%= render component: \"scope_card\", title: \"T\" %>")
  # The block is the caller's.
  assert_equal "T &lt;T&gt; nlocal ivar", scope_render("<%= render component: \"scope_card\", title: \"T\" do %><%= t2 %> <%= @t %><% end %>")
end

Cybertrain::Test.run!
