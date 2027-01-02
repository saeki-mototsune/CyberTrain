require "cybertrain/test"
require "cybertrain/controller"

# `request`, `response`, `controller`, `controller_name`, `controller_path` and
# `action_name` in a template (cybertrain/template/request_object.rb).

NAMES = "<%= controller_path %> <%= controller_name %> <%= action_name %> <%= controller.controller_path %> " \
        "<%= controller.controller_name %> <%= controller.action_name %> <%= request.path %>"

Cybertrain::Views.configure_embedded({
  "layouts/names.html.erb" => "L <%= controller_name %> <%= request.fullpath %>|<%= yield %>",
  "notes/names.html.erb" => "#{NAMES}|<%= render \"names\" %>",
  "notes/_names.html.erb" => "P #{NAMES}",
  "notes/address.html.erb" => "<%= request.url %> <%= request.base_url %> <%= request.protocol %> <%= request.host %> " \
                              "<%= request.port %> <%= request.host_with_port %> <%= request.domain %> " \
                              "<%= request.subdomain %> <%= request.subdomains.size %> <%= request.query_string %> " \
                              "<%= request.params[:q] %> <%= request.query_parameters[\"q\"] %>",
  "notes/kind.html.erb" => "<%= request.method %> <%= request.get? %> <%= request.post? %> <%= request.xhr? %> " \
                           "<%= request.ssl? %> <%= request.format %> <%= request.format.html? %> " \
                           "<%= request.format.json? %> <%= request.format.symbol %> " \
                           "<% if request.format == :html %>h<% end %>",
  "notes/format.html.erb" => "<%= request.format.to_s %> <%= request.format.to_str %> <%= request.format.to_sym %> " \
                             "<%= request.format.ref %> <%= request.format.to_s.upcase %> <%= request.format.HTML? %> " \
                             "<%= request.format.pdf? %> <%= request.format.nil? %> <%= request.format.present? %> " \
                             "<%= \"x-\#{request.format}\" %>",
  "notes/format_size.html.erb" => "<%= request.format.size %>",
  "notes/headers.html.erb" => "<%= request.headers[\"X-Name\"] %> <%= request.env[\"HTTP_X_NAME\"] %> " \
                              "<%= request.headers[\"X-None\"].nil? %> <%= request.user_agent %> <%= request.referer %> " \
                              "<%= request.remote_ip.nil? %> <%= request.request_id.nil? %>",
  "notes/response.html.erb" => "<%= response.status %> <%= response.code %> <%= response.headers[\"X-Out\"] %> " \
                               "<%= controller.response.status %> <%= controller.request.path %>",
  "notes/given.html.erb" => "<%= render \"given\", request: \"r\", controller_name: \"c\" %>",
  "notes/_given.html.erb" => "<%= request %> <%= controller_name %> <%= action_name %>",
  "notes/unknown.html.erb" => "<%= request.cookie_jar %>",
  "notes/unknown_key.html.erb" => "<%= request[:a] %>",
  "notes/arguments.html.erb" => "<%= request.path(1) %>",
  "notes/controller_send.html.erb" => "<%= controller.params_hash %>",
  "notes/keyword.html.erb" => "<%= controller_name(short: true) %>",
  "mail/_request.html.erb" => "<%= request.path %>",
  "mail/_response.html.erb" => "<%= response.status %>",
  "mail/_controller.html.erb" => "<%= controller.action_name %>",
  "mail/_controller_name.html.erb" => "<%= controller_name %>",
  "mail/_controller_path.html.erb" => "<%= controller_path %>",
  "mail/_action_name.html.erb" => "<%= action_name %>",
  "mail/_given.html.erb" => "<%= request %>"
})

module TemplateRequest
  class NotesController < Cybertrain::Controller
  end

  # An application with names of its own, as gen/helpers.rb dispatches them.
  class OwnHelpers < Cybertrain::Template::Helpers
    def app_helper_call(name, args, kwargs, block, interp, env)
      case name
      when "controller_name" then "ours"
      when "controller_path" then "ours/path"
      else super(name, args, kwargs, block, interp, env)
      end
    end
  end
end

def controller
  headers = { "host" => "a.b.example.test:8080", "x-name" => "<Ann>", "user-agent" => "ua", "referer" => "/r" }
  context = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/notes/5?q=%3Ci%3E", headers, ""))
  # The Router puts them there.
  context.params.set_value("q", "<i>")
  made = TemplateRequest::NotesController.new(context)
  made.process("show") { made.head(:ok) }
  made.response.status = 201
  made.response.set_header("X-Out", "out")
  made
end

def page(name, helpers = Cybertrain::Template::Helpers.new(controller))
  env = Cybertrain::Cast.empty_hash
  env["__template_dir"] = "notes"
  Cybertrain::Views.configured_engine.render("notes/#{name}.html.erb", env, helpers).to_s
end

def error(name)
  message = "nothing"
  begin
    page(name)
  rescue StandardError => e
    message = e.message
  end
  message
end

def mail_error(name)
  message = "nothing"
  begin
    Cybertrain::Views.render_partial("mail/#{name}")
  rescue Cybertrain::Views::OutsideRequest => e
    message = e.message
  end
  message
end

test "the names in a page, its partial and its layout" do
  names = "template_request/notes notes show template_request/notes notes show /notes/5"
  assert_equal "#{names}|P #{names}", page("names")
  env = Cybertrain::Cast.empty_hash
  env["__template_dir"] = "notes"
  html = Cybertrain::Views.configured_engine.render_with_layout("notes/names.html.erb", "layouts/names.html.erb", env,
                                                                Cybertrain::Template::Helpers.new(controller)).to_s
  assert_equal "L notes /notes/5?q=%3Ci%3E|#{names}|P #{names}", html
end

test "request's address, kind and headers, escaped" do
  assert_equal "http://a.b.example.test:8080/notes/5?q=%3Ci%3E http://a.b.example.test:8080 http:// a.b.example.test 8080 " \
               "a.b.example.test:8080 example.test a.b 2 q=%3Ci%3E &lt;i&gt; &lt;i&gt;", page("address")
  assert_equal "GET true false false false text/html true false html h", page("kind")
  assert_equal "text/html text/html html html TEXT/HTML true false false true x-text/html", page("format")
  assert_equal "&lt;Ann&gt; &lt;Ann&gt; true ua /r false false", page("headers")
  assert_equal "201 201 out 201 /notes/5", page("response")
end

test "a local and a helper of the application by that name come first" do
  assert_equal "r c show", page("given")
  html = page("names", TemplateRequest::OwnHelpers.new(controller))
  assert_equal "ours/path ours show template_request/notes notes show /notes/5", html.split("|")[0]
  assert_equal "x", Cybertrain::Views.render_partial("mail/given", request: "x")
end

test "what they do not have names itself" do
  assert_includes error("unknown"), "undefined method 'cookie_jar'"
  assert_includes error("format_size"), "undefined method 'size'"
  assert_includes error("unknown_key"), "undefined method '[]'"
  assert_includes error("arguments"), "'path' takes no arguments"
  assert_includes error("controller_send"), "undefined method 'params_hash'"
  assert_includes error("keyword"), "'controller_name' takes no keyword arguments"
end

test "outside a request each says that it needs one" do
  ["request", "response", "controller", "controller_name", "controller_path", "action_name"].each do |name|
    assert_equal "#{name} needs a request", mail_error(name)
  end
end

Cybertrain::Test.run!
