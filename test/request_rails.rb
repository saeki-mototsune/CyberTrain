require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/middleware/session_store"

# The request as a Rails controller reads it (docs/design.md D266): headers
# in any spelling, env, the address, the format object, and the parameters
# and cookies on the request.

def rails_request(headers = {}, target: "/articles/3?page=2&tag[]=a", verb: "GET", body: "", peer: "203.0.113.9")
  base = { "host" => "App.Example.co.uk:8080" }
  headers.each { |k, v| base[k] = v }
  Cybertrain::Request.new(verb, target, base, body, peer)
end

def raised_by(&block)
  block.call
  "nothing"
rescue StandardError => e
  "#{e.class.name}: #{e.message}"
end

# --- headers -----------------------------------------------------------------

test "headers read in any case, as HTTP_ names and as CGI names" do
  r = rails_request({ "x-token" => "t1", "content-type" => "text/plain; charset=utf-8" })
  assert_equal "t1", r.headers["X-Token"]
  assert_equal "t1", r.headers["x-token"]
  assert_equal "t1", r.headers["HTTP_X_TOKEN"]
  assert_equal "t1", r.headers[:"X-Token"]
  assert_equal "text/plain; charset=utf-8", r.headers["CONTENT_TYPE"]
  assert_equal "text/plain; charset=utf-8", r.headers["Content-Type"]
  assert_nil r.headers["X-Other"]
  assert_nil r.headers["HTTP_X_OTHER"]
end

test "headers: fetch, key?, each and the Hash methods in use today" do
  r = rails_request({ "x-token" => "t1" })
  assert_equal "t1", r.headers.fetch("X-Token")
  assert_equal "none", r.headers.fetch("X-Other", "none")
  assert_equal "X-Other!", r.headers.fetch("X-Other") { |k| "#{k}!" }
  assert_equal "KeyError: key not found: \"X-Other\"", raised_by { r.headers.fetch("X-Other") }
  assert r.headers.key?("X-TOKEN")
  assert r.headers.key?("HTTP_X_TOKEN")
  assert r.headers.has_key?("X-Token")
  assert r.headers.include?("X-Token")
  refute r.headers.key?("X-Other")
  seen = []
  r.headers.each { |name, value| seen << "#{name}=#{value}" }
  assert_equal ["host=App.Example.co.uk:8080", "x-token=t1"], seen
  assert_equal ["host", "x-token"], r.headers.keys
  assert_equal ["App.Example.co.uk:8080", "t1"], r.headers.values
  assert_equal 2, r.headers.size
  refute r.headers.empty?
  assert_equal ["x-token"], r.headers.select { |name, _| name.start_with?("x-") }.keys
  assert_equal ["host"], r.headers.reject { |name, _| name.start_with?("x-") }.keys
  assert_equal ["host:22", "x-token:2"], r.headers.map { |name, value| "#{name}:#{value.size}" }
  assert_equal "t1", r.headers.to_h["x-token"]
end

test "headers: a write is read back by every spelling, a server's fact is not written" do
  r = rails_request({ "X-Mixed" => "old" })
  r.headers["X-Mixed"] = "new"
  assert_equal "new", r.header("x-mixed")
  assert_equal 1, r.headers.keys.count { |k| k.downcase == "x-mixed" }
  r.headers["HTTP_X_SET"] = 5
  assert_equal "5", r.headers["X-Set"]
  r.headers["CONTENT_TYPE"] = "application/json"
  assert r.json?
  assert_equal "new", r.headers.delete("X-Mixed")
  assert_nil r.headers["X-Mixed"]
  assert_equal "ArgumentError: request.headers[\"REMOTE_ADDR\"] cannot be written: the server says it, not a header",
               raised_by { r.headers["REMOTE_ADDR"] = "127.0.0.1" }
end

test "a client's header never stands for what only the server knows" do
  r = rails_request({ "remote_addr" => "127.0.0.1", "remote-addr" => "127.0.0.1", "https" => "on",
                      "request_method" => "DELETE", "server_name" => "evil", "http_x_token" => "forged" })
  assert_equal "203.0.113.9", r.headers["REMOTE_ADDR"]
  assert_equal "203.0.113.9", r.headers["Remote-Addr"]
  assert_nil r.headers["HTTPS"]
  assert_nil r.headers["Https"]
  assert_equal "GET", r.headers["REQUEST_METHOD"]
  assert_equal "app.example.co.uk", r.headers["SERVER_NAME"]
  assert_nil r.headers["HTTP_X_TOKEN"]
  assert_equal "203.0.113.9", r.env["REMOTE_ADDR"]
  assert_nil r.env["HTTPS"]
  assert_nil r.env["HTTP_X_TOKEN"]
end

test "only letters, digits and - make a header's name: any other is read from env as written" do
  r = rails_request({ "request_uri" => "/evil", "original_fullpath" => "/evil", "action_dispatch.remote_ip" => "6.6.6.6",
                      "action_dispatch.request_id" => "forged", "rack.url_scheme" => "https", "script_name" => "/evil",
                      "x_token" => "forged", "remote_addr" => "6.6.6.6", "content_type" => "text/evil",
                      "warden" => "sent" })
  assert_equal "/articles/3?page=2&tag[]=a", r.headers["REQUEST_URI"]
  assert_equal "/articles/3?page=2&tag[]=a", r.headers["ORIGINAL_FULLPATH"]
  assert_equal "203.0.113.9", r.headers["action_dispatch.remote_ip"]
  refute r.headers["action_dispatch.request_id"] == "forged"
  assert_equal "http", r.headers["rack.url_scheme"]
  assert_equal "", r.headers["SCRIPT_NAME"]
  ["request_uri", "original_fullpath", "Request_Uri", "x_token", "X_Token", "X_TOKEN", "remote_addr", "content_type",
   "CONTENT_TYPE", "HTTP_X_TOKEN", "HTTP_REQUEST_URI", "Content-Type", "x token", "x_token\n", ""].each do |name|
    assert_nil r.headers[name]
    refute r.headers.key?(name)
  end
  # A header of its own, which nothing takes for the middleware's.
  assert_equal "sent", r.headers["warden"]
  assert_nil r.env["warden"]
  assert_equal "none", r.headers.fetch("x_token", "none")
  no_name = "ArgumentError: request.headers[\"x_token\"] is no header: a name is letters, digits and -"
  assert_equal no_name, raised_by { r.headers["x_token"] = "1" }
  assert_equal no_name, raised_by { r.headers.delete("x_token") }
  server = "cannot be written: the server says it, not a header"
  ["REQUEST_URI", "rack.url_scheme", "Remote-Addr"].each do |name|
    assert_equal "ArgumentError: request.headers[#{name.inspect}] #{server}", raised_by { r.headers[name] = "x" }
  end
end

# --- env ---------------------------------------------------------------------

test "env has the CGI names of the request, nil for the rest, and is read only" do
  r = rails_request({ "user-agent" => "Test/1", "content-type" => "text/plain", "content-length" => "3",
                      "cookie" => "a=1" }, verb: "POST", body: "abc")
  r.request_id = "req-1"
  assert_equal "Test/1", r.env["HTTP_USER_AGENT"]
  assert_equal "App.Example.co.uk:8080", r.env["HTTP_HOST"]
  assert_equal "a=1", r.env["HTTP_COOKIE"]
  assert_equal "POST", r.env["REQUEST_METHOD"]
  assert_equal "/articles/3", r.env["PATH_INFO"]
  assert_equal "page=2&tag[]=a", r.env["QUERY_STRING"]
  assert_equal "/articles/3?page=2&tag[]=a", r.env["REQUEST_URI"]
  assert_equal "", r.env["SCRIPT_NAME"]
  assert_equal "app.example.co.uk", r.env["SERVER_NAME"]
  assert_equal "8080", r.env["SERVER_PORT"]
  assert_equal "HTTP/1.1", r.env["SERVER_PROTOCOL"]
  assert_equal "203.0.113.9", r.env["REMOTE_ADDR"]
  assert_equal "text/plain", r.env["CONTENT_TYPE"]
  assert_equal "3", r.env["CONTENT_LENGTH"]
  assert_nil r.env["HTTP_CONTENT_TYPE"]
  assert_equal "http", r.env["rack.url_scheme"]
  assert_equal "req-1", r.env["action_dispatch.request_id"]
  assert_nil r.env["warden"]
  assert_nil r.env["HTTP_X_OTHER"]
  assert r.env.key?("HTTP_USER_AGENT")
  refute r.env.key?("warden")
  assert_equal "x", r.env.fetch("warden", "x")
  assert_equal "Test/1", r.env.to_h["HTTP_USER_AGENT"]
  refute r.env.to_h.key?("HTTP_CONTENT_TYPE")
  assert_equal "ArgumentError: request.env is read only: \"x.y\" was not set (keep the value in an instance variable)",
               raised_by { r.env["x.y"] = "1" }
end

# --- the address -------------------------------------------------------------

test "url, path, host and port" do
  r = rails_request
  assert_equal "http://app.example.co.uk:8080/articles/3?page=2&tag[]=a", r.url
  assert_equal r.url, r.original_url
  assert_equal "/articles/3?page=2&tag[]=a", r.fullpath
  assert_equal "/articles/3?page=2&tag[]=a", r.original_fullpath
  assert_equal "/articles/3", r.path
  assert_equal "/articles/3", r.path_info
  assert_equal "", r.script_name
  assert_equal "http://", r.protocol
  assert_equal "http", r.scheme
  assert_equal "app.example.co.uk", r.host
  assert_equal 8080, r.port
  assert_equal "app.example.co.uk:8080", r.host_with_port
  assert_equal "co.uk", r.domain
  assert_equal "example.co.uk", r.domain(2)
  assert_equal "app", r.subdomain(2)
  assert_equal ["app", "example"], r.subdomains
  assert_equal ["app"], r.subdomains(2)
  plain = Cybertrain::Request.new("GET", "/", { "host" => "example.com:80" }, "")
  assert_equal 80, plain.port
  assert_equal "example.com", plain.host_with_port
  assert_equal "http://example.com/", plain.url
  odd = Cybertrain::Request.new("GET", "/", { "host" => "[::1]:3000" }, "")
  assert_equal "[::1]:3000", odd.host_with_port
  assert_equal 3000, odd.port
  junk = Cybertrain::Request.new("GET", "/", { "host" => "example.com:99999999999999999999" }, "")
  assert_equal 80, junk.port
end

test "what a client says in forwarded headers is a plain header and nothing more" do
  forged = { "x-forwarded-proto" => "https", "x-forwarded-for" => "127.0.0.1", "x-forwarded-host" => "evil.example",
             "x-forwarded-port" => "443", "client-ip" => "127.0.0.1" }
  r = rails_request(forged)
  assert_equal "127.0.0.1", r.headers["X-Forwarded-For"]
  assert_equal "127.0.0.1", r.env["HTTP_X_FORWARDED_FOR"]
  assert_equal "127.0.0.1", r.env["HTTP_CLIENT_IP"]
  assert_equal "203.0.113.9", r.remote_ip
  assert_equal "203.0.113.9", r.ip
  assert_equal r.client_ip, r.remote_ip
  refute r.ssl?
  refute r.local?
  assert_equal "http://", r.protocol
  assert_equal "app.example.co.uk", r.host
  assert_equal 8080, r.port
  assert_nil r.env["HTTPS"]
end

test "a trusted proxy's word is taken where client_ip and base_url take it" do
  was = Cybertrain::Request.trusted_proxy
  Cybertrain::Request.trusted_proxy = true
  r = rails_request({ "host" => "example.com", "x-forwarded-proto" => "https", "x-forwarded-for" => "1.2.3.4, 198.51.100.7" },
                    peer: "127.0.0.1")
  assert_equal "198.51.100.7", r.remote_ip
  assert r.ssl?
  assert_equal "https://", r.protocol
  assert_equal 443, r.port
  assert_equal "https://example.com/articles/3?page=2&tag[]=a", r.url
  assert_equal "on", r.env["HTTPS"]
  assert_equal "https", r.env["rack.url_scheme"]
  refute r.local?
  near = rails_request({}, peer: "127.0.0.1")
  assert near.local?
  Cybertrain::Request.trusted_proxy = was
end

# --- readers -----------------------------------------------------------------

test "the headers with a reader of their own, nil without them" do
  r = rails_request({ "authorization" => "Bearer abc", "user-agent" => "UA", "referer" => "http://a/", "origin" => "http://b",
                      "x-requested-with" => "XMLHttpRequest" }, verb: "PATCH")
  r.request_id = "req-2"
  assert_equal "Bearer abc", r.authorization
  assert_equal "UA", r.user_agent
  assert_equal "http://a/", r.referer
  assert_equal "http://a/", r.referrer
  assert_equal "http://b", r.origin
  assert r.xhr?
  assert r.xml_http_request?
  assert_equal "PATCH", r.request_method
  assert_equal :patch, r.method_symbol
  assert_equal :patch, r.request_method_symbol
  assert_equal "req-2", r.uuid
  bare = Cybertrain::Request.new("BREW", "/", {}, "")
  assert_nil bare.authorization
  assert_nil bare.user_agent
  assert_nil bare.referer
  assert_nil bare.origin
  assert_nil bare.media_type
  assert_nil bare.content_mime_type
  assert_nil bare.method_symbol
  refute bare.xhr?
end

test "the body: a String as before, raw_post and the media type" do
  r = rails_request({ "content-type" => "Application/JSON; charset=utf-8" }, verb: "POST", body: "{\"a\":1}")
  assert_equal "{\"a\":1}", r.body
  assert_equal "{\"a\":1}", r.raw_post
  assert_equal "application/json", r.media_type
  assert r.content_mime_type == :json
  assert_equal :json, r.content_mime_type.to_sym
  odd = rails_request({ "content-type" => "application/x-own" }, verb: "POST")
  assert_equal "application/x-own", odd.media_type
  assert_nil odd.content_mime_type.symbol
  assert odd.content_mime_type == "application/x-own"
end

# --- parameters and cookies --------------------------------------------------

test "query_parameters and request_parameters are Params that nothing permitted" do
  r = rails_request({ "content-type" => "application/x-www-form-urlencoded" }, verb: "POST", body: "user[name]=ann&page=9")
  assert_equal "2", r.query_parameters[:page]
  assert_equal "2", r.GET["page"]
  assert_equal ["a"], r.query_parameters[:tag]
  assert_equal "9", r.request_parameters[:page]
  assert_equal "ann", r.POST[:user][:name]
  refute r.request_parameters.permitted?
  r.query_parameters[:page] = "changed"
  assert_equal "2", r.query_parameters[:page]
  json = rails_request({ "content-type" => "application/json" }, verb: "POST", body: "{\"a\":{\"b\":1}}")
  assert_equal "1", json.request_parameters[:a][:b].to_s
  assert rails_request.request_parameters.empty?
end

test "params and session while a route's constraint is asked" do
  router = Cybertrain::Router.new
  seen = Array.new(0) { "" }
  router.get("/articles/:id") { |c| c.response.body = "one" }.with_param("kind", "all").check_request do |c|
    asked = c.request.params
    seen << "#{asked[:id]} #{asked[:kind]} #{asked[:page]} #{asked[:format].inspect}"
    asked[:key] == "1"
  end
  router.post("/articles") { |c| c.response.body = "made" }.check_request { |c| c.request.params[:title] == "t" }
  router.get("/mine") { |c| c.response.body = "mine" }.check_request do |c|
    c.request.session[:user_id] == "7"
  end
  bodies = Array.new(0) { "" }
  [["/articles/3.json?kind=x&page=2&key=1", ""], ["/articles/3?key=2", ""], ["/mine", "7"], ["/mine", "8"]].each do |asked|
    ctx = Cybertrain::Context.new(rails_request({}, target: asked[0]))
    ctx.session = Cybertrain::Session.new
    ctx.session[:user_id] = asked[1] unless asked[1].empty?
    router.call(ctx)
    bodies << "#{ctx.response.status} #{ctx.response.body}"
  end
  assert_equal ["200 one", "404 Not Found", "200 mine", "404 Not Found"], bodies
  assert_equal ["3 all 2 \"json\"", "3 all  nil"], seen
  type = { "content-type" => "application/x-www-form-urlencoded" }
  form = Cybertrain::Context.new(Cybertrain::Request.new("POST", "/articles", type, "title=t"))
  router.call(form)
  assert_equal "made", form.response.body
  bad = Cybertrain::Context.new(rails_request({}, target: "/articles/3?key=%ff"))
  assert_raises(Cybertrain::QueryInvalid) { router.call(bad) }
end

test "request.params in an action raises the error of a JSON body that cannot be read" do
  type = { "content-type" => "application/json" }
  said = Array.new(0) { "" }
  router = Cybertrain::Router.new
  router.post("/a/:id") do |c|
    2.times do
      said << "read #{c.request.params[:q]}"
    rescue Cybertrain::QueryMalformed => e
      said << e.message
    end
    c.response.body = "handled"
  end
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("POST", "/a/1?q=2", type, "{"))
  router.call(ctx)
  assert_equal ["request body is not valid JSON", "request body is not valid JSON"], said
  assert_equal "handled", ctx.response.body
  router.call(Cybertrain::Context.new(Cybertrain::Request.new("POST", "/a/1?q=2", type, "{\"q\":3}")))
  assert_equal "read 3", said.last
end

test "the constraints of several routes read a body that is put together once" do
  type = { "content-type" => "application/json" }
  seen = Array.new(0) { "" }
  router = Cybertrain::Router.new
  router.post("/a/:id") { |c| c.response.body = "one" }.check_request do |c|
    asked = c.request.params
    seen << "#{asked[:id]} #{asked[:slug].inspect} #{asked[:user][:name]}"
    asked[:user][:name] = "changed"
    asked[:extra] = "1"
    false
  end
  router.post("/a/:slug") { |c| c.response.body = "two #{c.params[:user][:name]}" }.check_request do |c|
    asked = c.request.params
    seen << "#{asked[:id]} #{asked[:slug]} #{asked[:user][:name]} #{asked[:extra].inspect}"
    true
  end
  request = Cybertrain::Request.new("POST", "/a/x", type, "{\"id\":5,\"user\":{\"name\":\"ann\"}}")
  ctx = Cybertrain::Context.new(request)
  router.call(ctx)
  assert_equal ["x nil ann", "5 x ann nil"], seen
  assert_equal "two ann", ctx.response.body
  assert request.sent_params__request.equal?(request.sent_params__request), "put together once"
end

test "path_parameters, filtered_parameters and cookies come from the request's context" do
  r = rails_request({ "cookie" => "theme=dark; n=a%20b" }, target: "/articles/3?password=p&user[token]=t&page=2")
  assert r.path_parameters.empty?
  assert_equal "dark", r.cookies["theme"]
  assert_equal "a b", r.cookies["n"]
  ctx = Cybertrain::Context.new(r)
  router = Cybertrain::Router.new
  router.get("/articles/:id") { |c| c.response.body = "ok" }
  router.call(ctx)
  assert_equal "3", r.path_parameters[:id]
  assert_equal ["id"], r.path_parameters.keys
  assert_equal "[FILTERED]", r.filtered_parameters[:password]
  assert_equal "[FILTERED]", r.filtered_parameters[:user][:token]
  assert_equal "2", r.filtered_parameters[:page]
  assert_equal ["p", "3"], [r.params[:password], r.parameters[:id]]
  assert_nil r.session[:user_id]
  assert_equal "p", ctx.params[:password]
  refute r.filtered_parameters.permitted?
  assert_equal "dark", r.cookie_jar[:theme]
  r.cookie_jar[:theme] = "light"
  assert_equal "light", ctx.cookie_jar[:theme]
end

# --- format ------------------------------------------------------------------

test "format answers predicates, compares with a Symbol, and is its MIME type as text" do
  json = rails_request({ "accept" => "application/json" })
  assert json.format.json?
  refute json.format.html?
  refute json.format.turbo_stream?
  assert json.format == :json
  refute json.format == :html
  assert json.format != :html
  assert json.format == "application/json"
  assert json.format == json.format
  assert_equal :json, json.format.to_sym
  assert_equal :json, json.format.symbol
  assert_equal :json, json.format.ref
  assert_equal "application/json", json.format.to_s
  assert_equal "application/json", "#{json.format}"
  assert_equal :json, json.format&.to_sym
  assert rails_request.format.html?
  turbo = rails_request({ "accept" => "text/vnd.turbo-stream.html, text/html" })
  assert turbo.format.turbo_stream?
  assert turbo.format == :turbo_stream
  # As Rails: its MIME type says html.
  assert turbo.format.html?
end

test "format of an extension nothing registered" do
  r = rails_request
  r.format_extension = "zzz"
  refute r.format.json?
  refute r.format.html?
  assert_nil r.format.symbol
  assert_nil r.format.ref
  assert_equal "", r.format.to_s
  assert_nil r.format.to_sym
  assert r.format.nil?
  refute r.format == :json
  assert_equal 0, r.formats.size
  refute rails_request.format.nil?
  # A type that nothing registered is one all the same.
  own = rails_request({ "content-type" => "application/x-own" }, verb: "POST").content_mime_type
  refute own.nil?
  assert_nil own.to_sym
end

test "format as a Hash key, and where a String is taken" do
  json = rails_request({ "accept" => "application/json" }).format
  again = rails_request({ "accept" => "application/json" }).format
  assert json.eql?(again)
  refute json.eql?(rails_request.format)
  refute json.eql?("application/json")
  assert_equal json.hash, again.hash
  assert_equal 1, { json => 1 }[again]
  assert_equal 1, [json, again].uniq.size
  assert_equal "x-application/json", "x-" + json
  assert "application/json" == json
  assert "application/json; charset=utf-8".start_with?(json.to_str)
end

test "format= decides the format and params[:format]" do
  r = rails_request({ "accept" => "text/html" })
  ctx = Cybertrain::Context.new(r)
  r.format = :json
  assert r.format.json?
  assert_equal "json", ctx.params[:format]
  assert_equal "json", r.format_extension
  r.format = "turbo_stream"
  assert r.format.turbo_stream?
  r.format = r.format
  assert r.format.turbo_stream?
  assert_equal "ArgumentError: request.format = :phone: not a format CyberTrain knows", raised_by { r.format = :phone }
  assert r.format.turbo_stream?
end

test "formats, and the variants CyberTrain does not have" do
  r = rails_request({ "accept" => "application/json, text/html;q=0.5, image/zzz, text/csv;q=0" })
  assert_equal [:json, :html], r.formats.map { |f| f.to_sym }
  assert_equal [:html], rails_request.formats.map { |f| f.to_sym }
  r.format = :xml
  assert_equal [:xml], r.formats.map { |f| f.to_sym }
  none = "ArgumentError: request variants are not supported: choose the template with render, or send another format"
  assert_equal none, raised_by { r.variant }
  assert_equal none, raised_by { r.variant = :phone }
end

# --- in a controller ---------------------------------------------------------

class RequestRailsController < Cybertrain::Controller
  before_action :force_json, only: [:forced]

  def force_json
    request.format = :json
  end

  def forced
    respond_to do |format|
      format.html { render plain: "html" }
      format.json { render json: { format: request.format.to_s, param: params[:format] } }
    end
  end

  def show
    render plain: "#{request.headers["X-Token"]} #{request.env["HTTP_X_TOKEN"]} #{request.fullpath} #{request.format.symbol}"
  end
end

test "request.format = in a before_action decides respond_to" do
  ctx = Cybertrain::Context.new(rails_request({ "accept" => "text/html" }))
  controller = RequestRailsController.new(ctx)
  controller.force_json
  controller.forced
  assert_equal "{\"format\":\"application/json\",\"param\":\"json\"}", ctx.response.body
  other = Cybertrain::Context.new(rails_request({ "x-token" => "t" }))
  RequestRailsController.new(other).show
  assert_equal "t t /articles/3?page=2&tag[]=a html", other.response.body
end

Cybertrain::Test.run!
