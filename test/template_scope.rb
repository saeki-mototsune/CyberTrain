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
  "pages/_requested.html.erb" => "<%= params[:a] %><%= flash[:notice] %>",
  "pages/_requests.html.erb" => "<%= params[:a] %><%= flash[:notice] %>|<%= render \"requested\" %>",
  "pages/_optional.html.erb" => "<%# locals: (a:, b: a + 1, c: [b, items.size]) -%>\n<% items = 0 %><%= a %>|<%= b.nil? ? \"nil\" : b %>|<%= c[0] %>",
  "pages/_defaults.html.erb" => "<%# locals: (a:, b: a + 1, c: [b, 2]) -%>\n<%= a %>|<%= b.nil? ? \"nil\" : b %>|<%= c[1] %>|<%= local_assigns.keys %>",
  "pages/_rest.html.erb" => "<%# locals: (a:, **options) %><%= a %><%= options.keys %><%= options[:q] %><%= local_assigns.size %>",
  "pages/_rest_item.html.erb" => "<%# locals: (rest_item:, **more) %><%= rest_item %><%= more.keys %>",
  "pages/_numbered.html.erb" => "<%# locals: (numbered:, numbered_counter: 7) %><%= numbered_counter %>",
  "pages/_named.html.erb" => "<%# locals: (named:) %><%= named %>",
  "pages/_none.html.erb" => "<%# locals: () %>x",
  "pages/_late.html.erb" => "x<%# locals: (a:) %><%= a %>",
  "pages/_asks.html.erb" => "<%= local_assigns[:y] %><%= local_assigns.key?(:x) %><%= local_assigns.fetch(:z, 9) %><%= local_assigns.dig(:y) %>",
  "pages/_passes.html.erb" => "<%= local_assigns.keys %><%= render \"asks\" %>",
  "pages/_counts.html.erb" => "<%= local_assigns.keys %>",
  "pages/_raises.html.erb" => "a<% assign_t(\"before\") %><% content_for :heading, \"kept\" %><%= nil.foo %>",
  "pages/given.html.erb" => "<%= x %><% x = \"page\" %><%= x %>",
  "pages/assigning.html.erb" => "<% y = \"page\" %><%= y %>",
  "pages/setting.html.erb" => "<% assign_t(\"page\") %><% content_for :heading, \"H\" %>p",
  "pages/_own_params.html.erb" => "<%# locals: (params: {z: 1}, flash: 2) %><%= params.size %><%= flash %>",
  "pages/_two.html.erb" => "<%= a %><%= local_assigns.fetch(:b) { 8 } %>",
  "pages/_hands_on.html.erb" => "<%= render \"two\", local_assigns %>",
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

def scope_error(src, env = scope_env)
  msg = ""
  begin
    scope_render(src, env)
  rescue StandardError => e
    msg = e.message
  end
  msg
end

# What a controller's page sees, with these locals.
def requested_env(locals = {})
  flash = Cybertrain::Flash.new
  flash.now[:notice] = "saved"
  Cybertrain::Rendering.page_env({ "t" => "ivar" }, locals, flash, Cybertrain::Params.of_hash({ "a" => "1" }), "pages")
end

def assert_raise_scope(message)
  found = ""
  begin
    yield
  rescue ArgumentError => e
    found = e.message
  end
  assert_equal message, found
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
  assert_equal "1saved", scope_render("<%= params[:a] %><%= flash[:notice] %>", requested_env)
  assert_equal "1saved", scope_render("<%= render \"requested\" %>", requested_env)
end

test "a local named flash or params stops at the partial it is given to" do
  assert_equal "1mine", scope_render("<%= render \"requested\", flash: { notice: \"mine\" } %>", requested_env)
  assert_equal "2saved|1saved|1saved", scope_render("<%= render \"requests\", params: { a: 2 } %>|<%= render \"requested\" %>", requested_env)
  assert_equal "2saved|1saved", scope_render("<%= render partial: \"requests\", collection: [{ a: 2 }], as: :params %>", requested_env)
  # A page's own local is the page's.
  locals = { "params" => { "a" => "2" } }
  assert_equal "2|1saved", scope_render("<%= params[:a] %>|<%= render \"requested\" %>", requested_env(locals))
end

test "a local of a locals: comment named params or flash has its default when it is not given" do
  env = scope_env
  env["params"] = { "a" => 1, "b" => 2 }
  env["flash"] = { "notice" => "N" }
  assert_equal "12|2", scope_render('<%= render "own_params" %>|<%= params.size %>', env)
  assert_equal "02", scope_render('<%= render "own_params", params: "" %>', env)
end

test "render takes a Hash of locals behind the partial's name" do
  assert_equal "18|12|34", scope_render('<%= render "two", { a: 1 } %>|<%= render("two", { a: 1, b: 2 }) %>|<%= render "hands_on", a: 3, b: 4 %>')
  assert_equal "pages/inline:1: 'render' takes no keyword arguments (given b)", scope_error('<%= render "two", { a: 1 }, b: 2 %>')
  assert_equal "pages/inline:1: render takes a Hash of locals behind the partial's name", scope_error('<%= render "two", 5 %>')
end

test "a local cannot have a name of the framework's or of an instance variable" do
  refused = "is no name for a local"
  assert_equal "pages/inline:1: '__template_dir' #{refused}", scope_error("<%= render \"given\", __template_dir: \"x\" %>")
  assert_equal "pages/inline:1: '@x' #{refused}", scope_error("<%= render \"given\", \"@x\": 1 %>")
  assert_equal "pages/inline:1: '__x' #{refused}", scope_error("<%= render partial: \"given\", collection: items, as: :__x %>")
  assert_raise_scope("'__content' #{refused}") { requested_env({ "__content" => "x" }) }
  assert_raise_scope("'__x' #{refused}") { Cybertrain::Views.render_partial("pages/given", { __x: 1 }) }
end

test "a route helper that is none says which instance variable there is" do
  env = scope_env
  env["@file_path"] = "a.txt"
  env["@site_url"] = "b"
  Cybertrain::Views.url_resolver = ->(name, args, options) { raise ArgumentError, "unknown route helper '#{name}'" }
  assert_equal "pages/inline:1: unknown route helper 'file_path' (did you mean @file_path?)", scope_error("<%= file_path %>", env)
  assert_equal "pages/inline:1: unknown route helper 'site_url' (did you mean @site_url?)", scope_error("<%= site_url %>", env)
  assert_equal "pages/inline:1: unknown route helper 'fil_path'", scope_error("<%= fil_path %>", env)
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

test "a locals: comment gives defaults, which see the locals before them" do
  assert_equal "1|2|2|[&quot;a&quot;]", scope_render("<%= render \"defaults\", a: 1 %>")
  # nil is a value.
  assert_equal "1|nil|2|[&quot;a&quot;, &quot;b&quot;]", scope_render("<%= render \"defaults\", a: 1, b: nil %>")
  # Nothing of the caller's is in them.
  assert_equal "pages/_optional.html.erb:1: undefined helper 'items'", scope_error("<%= render \"optional\", a: 1 %>")
  assert_equal "pages/inline:1: missing local 'a' for pages/_defaults.html.erb", scope_error("<%= render \"defaults\" %>")
  assert_equal "pages/inline:1: unknown local 'q' for pages/_defaults.html.erb", scope_error("<%= render \"defaults\", a: 1, q: 2 %>")
  assert_equal "pages/inline:1: unknown local 'a' for pages/_none.html.erb", scope_error("<%= render \"none\", a: 1 %>")
  assert_equal "x3", scope_render("<%= render \"late\", a: 3 %>")
end

test "**options takes the locals a locals: comment does not name" do
  assert_equal "1[&quot;q&quot;, &quot;r&quot;]23", scope_render("<%= render \"rest\", a: 1, q: 2, r: 3 %>")
  assert_equal "1[]1", scope_render("<%= render \"rest\", a: 1 %>")
  assert_equal "5[&quot;rest_item_counter&quot;]", scope_render("<%= render partial: \"rest_item\", collection: [5] %>")
  assert_equal "01", scope_render("<%= render partial: \"numbered\", collection: items %>")
  assert_equal "ab", scope_render("<%= render partial: \"named\", collection: items %>")
end

test "local_assigns has the locals a template was given" do
  assert_equal "2true92", scope_render("<%= render \"asks\", x: nil, y: 2 %>")
  assert_equal "false9", scope_render("<%= render \"asks\" %>")
  assert_equal "[&quot;x&quot;]false9", scope_render("<%= render \"passes\", x: 1 %>")
  assert_equal "[&quot;counts&quot;, &quot;counts_counter&quot;]", scope_render("<%= render partial: \"counts\", collection: [5] %>")
  assert_equal "0", scope_render("<%= local_assigns.size %>")
end

test "what a partial set before it raised stays when the caller rescues" do
  env = scope_env
  assert_equal "|sorry|before|kept", scope_render("|<%= render(\"raises\") rescue \"sorry\" %>|<%= @t %>|<%= yield :heading %>", env)
  # What the block printed is gone with it, and the variables are as before.
  src = "<% x = 1 %><% (content_for(:side) { items.each { |x| nil.foo } }) rescue 0 %><%= x %><%= content_for?(:side) %>"
  assert_equal "1false", scope_render(src)
end

test "a break leaves a helper, whose work is lost" do
  assert_equal "false!", scope_render("<% content_for(:side) { break } %><%= content_for?(:side) %>!")
  assert_equal "left", scope_render("<%= content_tag(:p) { break \"left\" } %>")
  assert_equal "<p>k</p>", scope_render("<%= tag.p { next \"k\" } %>")
end

test "a component's template sees its instance variables and its methods" do
  assert_equal "T &lt;T&gt; n", scope_render("<%= render component: \"scope_card\", title: \"T\" %>")
  # The block is the caller's.
  assert_equal "T &lt;T&gt; nlocal ivar", scope_render("<%= render component: \"scope_card\", title: \"T\" do %><%= t2 %> <%= @t %><% end %>")
end

Cybertrain::Test.run!
