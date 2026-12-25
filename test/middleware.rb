require "stringio"
require "cybertrain/middleware"
require "cybertrain/middleware/request_logger"
require "cybertrain/http/query"
require "cybertrain/middleware/method_override"
require "cybertrain/middleware/session_store"
require "cybertrain/router"
require "cybertrain/app"
require "cybertrain/config"
require "cybertrain/test"
require_relative "support/log_capture"

class AppendBefore < Cybertrain::Middleware
  def call(ctx)
    ctx.response.body = ctx.response.body + "[outer in]"
    super
    ctx.response.body = ctx.response.body + "[outer out]"
    nil
  end
end

class AppendAfter < Cybertrain::Middleware
  def call(ctx)
    ctx.response.body = ctx.response.body + "[inner in]"
    super
    ctx.response.body = ctx.response.body + "[inner out]"
    nil
  end
end

class Halt < Cybertrain::Middleware
  def call(ctx)
    ctx.response.status = 403
    ctx.response.body = "halted"
    nil
  end
end

def build_ctx(method, target, body = "", headers = {})
  Cybertrain::Context.new(Cybertrain::Request.new(method, target, headers, body, "127.0.0.1"))
end

def endpoint
  router = Cybertrain::Router.new
  router.get("/") { |c| c.response.body = c.response.body + "[app]" }
  router.post("/things/:id") { |c| c.response.body = "POST #{c.params[:id]}" }
  router.delete("/things/:id") { |c| c.response.body = "DELETE #{c.params[:id]}" }
  router.patch("/things/:id") { |c| c.response.body = "PATCH #{c.params[:id]}" }
  router.get("/boom") { |c| raise ArgumentError, "kaboom" }
  router
end

FORM = { "content-type" => "application/x-www-form-urlencoded" }

test "a chain of two middlewares runs in order around the app" do
  stack = AppendBefore.new(AppendAfter.new(endpoint))
  ctx = build_ctx("GET", "/")
  assert_nil stack.call(ctx)
  assert_equal "[outer in][inner in][app][inner out][outer out]", ctx.response.body
end

test "a middleware that does not call super halts the chain" do
  stack = AppendBefore.new(Halt.new(endpoint))
  ctx = build_ctx("GET", "/")
  stack.call(ctx)
  assert_equal 403, ctx.response.status
  assert_equal "halted[outer out]", ctx.response.body
end

test "the base middleware without a next app does nothing" do
  ctx = build_ctx("GET", "/")
  assert_nil Cybertrain::Middleware.new.call(ctx)
  assert_equal 200, ctx.response.status
  assert_equal "", ctx.response.body
end

test "app is reassignable to splice a chain" do
  outer = AppendBefore.new
  outer.app = endpoint
  ctx = build_ctx("GET", "/")
  outer.call(ctx)
  assert_equal "[outer in][app][outer out]", ctx.response.body
end

test "RequestLogger logs Started and Completed lines" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  stack = Cybertrain::RequestLogger.new(endpoint, logger)
  stack.call(build_ctx("GET", "/?page=2"))
  lines = LogCapture.entries(sink.string)
  assert_equal 2, lines.size
  assert_equal "INFO Started GET \"/?page=2\" for 127.0.0.1", lines[0]
  assert lines[1].start_with?("INFO Completed 200 in "), lines[1]
  assert lines[1].end_with?("ms"), lines[1]
end

test "RequestLogger escapes terminal sequences accepted by the HTTP parser" do
  head = Cybertrain::HttpParser.parse_head("G\e[2JET /\e[2J?text=\e[31mforged HTTP/1.1\r\nHost: example.com")
  request = Cybertrain::Request.new(head.method, head.target, head.headers, "", "127.0.0.1")
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(Cybertrain::Middleware.new, Cybertrain::Logger.new(sink))
  assert_nil stack.call(Cybertrain::Context.new(request))
  lines = LogCapture.entries(sink.string)
  assert_equal 2, lines.size
  assert_equal "INFO Started G\\e[2JET \"/\\e[2J?text=\\e[31mforged\" for 127.0.0.1", lines[0]
  assert lines[1].start_with?("INFO Completed 200 in "), lines[1]
  assert_equal "G\e[2JET", request.method
  assert_equal "/\e[2J", request.path
  assert_equal "text=\e[31mforged", request.query_string
end

test "RequestLogger escapes controls and non-ASCII bytes in paths and queries" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(Cybertrain::Middleware.new, Cybertrain::Logger.new(sink))
  controls = "\0\a\b\t\n\v\f\r\e\x1f\x7f\x9b"
  stack.call(build_ctx("GET", "/" + controls + "?q=" + controls + "\u009b\u2028"))
  lines = LogCapture.entries(sink.string)
  assert_equal 2, lines.size
  assert_equal "INFO Started GET \"/\\x00\\a\\b\\t\\n\\v\\f\\r\\e\\x1F\\x7F\\x9B?q=\\x00\\a\\b\\t\\n\\v\\f\\r\\e\\x1F\\x7F\\x9B\\xC2\\x9B\\xE2\\x80\\xA8\" for 127.0.0.1", lines[0]
end

test "RequestLogger escapes quotes and literal backslashes without decoding percent escapes" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(Cybertrain::Middleware.new, Cybertrain::Logger.new(sink))
  stack.call(build_ctx("GET", "/a\"\\e[2J?q=\"\\n%1B[2J"))
  lines = LogCapture.entries(sink.string)
  assert_equal 2, lines.size
  assert_equal "INFO Started GET \"/a\\\"\\\\e[2J?q=\\\"\\\\n%1B[2J\" for 127.0.0.1", lines[0]
end

test "RequestLogger writes filtered query values as [FILTERED], other pairs untouched" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(Cybertrain::Middleware.new, Cybertrain::Logger.new(sink))
  stack.call(build_ctx("GET", "/login?user%5BPassword%5D=hunter2&page=2&api_key=k%41y&flag&TOKEN=&q=%1B[2J&pass%77ord=x"))
  lines = LogCapture.entries(sink.string)
  assert_equal "INFO Started GET \"/login?user%5BPassword%5D=[FILTERED]&page=2&api_key=[FILTERED]&flag&TOKEN=[FILTERED]&q=%1B[2J&pass%77ord=[FILTERED]\" for 127.0.0.1", lines[0]
end

test "RequestLogger filters with the installed list; an empty list filters nothing" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(Cybertrain::Middleware.new, Cybertrain::Logger.new(sink))
  Cybertrain::ParameterFilter.names = ["OTP", "", "ssn"]
  stack.call(build_ctx("GET", "/v?otp_code=1&password=2&user[ssn]=3"))
  Cybertrain::ParameterFilter.names = []
  stack.call(build_ctx("GET", "/v?password=2"))
  Cybertrain::ParameterFilter.names = Cybertrain::ParameterFilter::DEFAULT_NAMES
  lines = LogCapture.entries(sink.string)
  assert_equal "INFO Started GET \"/v?otp_code=[FILTERED]&password=2&user[ssn]=[FILTERED]\" for 127.0.0.1", lines[0]
  assert_equal "INFO Started GET \"/v?password=2\" for 127.0.0.1", lines[2]
  assert_equal 9, Cybertrain::ParameterFilter.names.size
  assert Cybertrain::ParameterFilter.filter?("user[Secret_Answer]")
  assert !Cybertrain::ParameterFilter.filter?("username")
end

# A Cybertrain::Token (the password reset link's): id, expiry, 64 hex.
PATH_TOKEN = "7--1900--#{"0123456789abcdef" * 4}"

test "RequestLogger writes a signed token in the path as [FILTERED]" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(Cybertrain::Middleware.new, Cybertrain::Logger.new(sink))
  stack.call(build_ctx("GET", "/passwords/#{PATH_TOKEN}/edit"))
  stack.call(build_ctx("PUT", "/passwords/#{PATH_TOKEN}"))
  stack.call(build_ctx("GET", "/passwords/#{PATH_TOKEN}.json?token=#{PATH_TOKEN}&page=2"))
  # With no names to filter, a token in the path is still a secret.
  Cybertrain::ParameterFilter.names = []
  stack.call(build_ctx("GET", "/confirmations/#{PATH_TOKEN.upcase}"))
  Cybertrain::ParameterFilter.names = Cybertrain::ParameterFilter::DEFAULT_NAMES
  lines = LogCapture.entries(sink.string)
  assert_equal "INFO Started GET \"/passwords/[FILTERED]/edit\" for 127.0.0.1", lines[0]
  assert_equal "INFO Started PUT \"/passwords/[FILTERED]\" for 127.0.0.1", lines[2]
  assert_equal "INFO Started GET \"/passwords/[FILTERED].json?token=[FILTERED]&page=2\" for 127.0.0.1", lines[4]
  assert_equal "INFO Started GET \"/confirmations/[FILTERED]\" for 127.0.0.1", lines[6]
  assert_equal 8, lines.size
  assert sink.string.index("0123456789abcdef").nil?
  assert sink.string.index("0123456789ABCDEF").nil?
end

test "ParameterFilter.filter_path masks token-shaped segments only" do
  f = Cybertrain::ParameterFilter
  assert_equal "/passwords/[FILTERED]/edit", f.filter_path("/passwords/#{PATH_TOKEN}/edit")
  assert_equal "[FILTERED]", f.filter_path(PATH_TOKEN)
  assert_equal "/a/[FILTERED]//[FILTERED]", f.filter_path("/a/#{PATH_TOKEN}//#{PATH_TOKEN}")
  # Not that shape: kept as sent.
  kept = ["", "/", "/posts/12/edit", "/p/12--34--abc", "/p/#{PATH_TOKEN.chop}", "/p/#{PATH_TOKEN}0",
          "/p/x#{PATH_TOKEN}", "/p/#{PATH_TOKEN}x", "/p/7-1900-#{"ab" * 32}", "/p/--1900--#{"ab" * 32}",
          "/p/#{"1" * 19}--1900--#{"ab" * 32}", "/p/7--1900--#{"g" * 64}", "/p/\xff\x00"]
  kept.each { |path| assert_equal path, f.filter_path(path) }
end

test "ParameterFilter.filter_path masks a token whatever bytes of it are percent-encoded" do
  # The Router matches on decoded segments, so these reach the action as the token.
  f = Cybertrain::ParameterFilter
  assert_equal "/passwords/[FILTERED]/edit", f.filter_path("/passwords/%37--1900--#{"0123456789abcdef" * 4}/edit")
  assert_equal "/p/[FILTERED]", f.filter_path("/p/7%2D%2d1900--#{"0123456789abcdef" * 3}%30123456789abcd%45f")
  assert_equal "/p/[FILTERED].json", f.filter_path("/p/#{PATH_TOKEN}.json")
  assert_equal "/p/[FILTERED]%2Ejson", f.filter_path("/p/#{PATH_TOKEN}%2Ejson")
  # Still not a token once decoded: kept as sent.
  kept = ["/p/%37--1900--#{"ab" * 31}", "/p/%3--1900--#{"ab" * 32}", "/p/%G7--1900--#{"ab" * 32}",
          "/p/#{PATH_TOKEN}%30", "/p/#{PATH_TOKEN}%2", "/p/%"]
  kept.each { |path| assert_equal path, f.filter_path(path) }
  # A listed prefix spelt with escapes is still that prefix (an escaped "/" is not a separator).
  f.path_prefixes = ["/results/"]
  assert_equal "/result%73/[FILTERED]", f.filter_path("/result%73/Zm9v")
  assert_equal "/%72esults/[FILTERED]/x", f.filter_path("/%72esults/Zm9v/x")
  assert_equal "/results%2FZm9v", f.filter_path("/results%2FZm9v")
  f.path_prefixes = []
end

test "ParameterFilter.filter_path masks the whole segment after a listed prefix" do
  f = Cybertrain::ParameterFilter
  assert_equal 0, f.path_prefixes.size
  assert_equal "/results/Zm9v.YmFy", f.filter_path("/results/Zm9v.YmFy")
  f.path_prefixes = ["/results/", "", "/share/links/"]
  assert_equal ["/results/", "/share/links/"], f.path_prefixes
  assert_equal "/results/[FILTERED]", f.filter_path("/results/Zm9v.YmFy")
  # The segment whatever it holds, a dot or bytes that are not UTF-8 too;
  # what follows it is read as before.
  assert_equal "/results/[FILTERED]/edit", f.filter_path("/results/a-b_c.json/edit")
  assert_equal "/results/[FILTERED]/[FILTERED]/x", f.filter_path("/results/\xff\x00/#{PATH_TOKEN}/x")
  assert_equal "/share/links/[FILTERED]", f.filter_path("/share/links/#{PATH_TOKEN}")
  # Only at the start of the path, only a whole prefix, and only when a
  # segment follows it.
  kept = ["/results/", "/results", "/results//x", "/results.csv", "/resultsx/abc", "/a/results/abc", "/share/abc",
          "/share/links", "/RESULTS/abc", ""]
  kept.each { |path| assert_equal path, f.filter_path(path) }
  f.path_prefixes = []
  assert_equal "/results/abc", f.filter_path("/results/abc")
end

test "RequestLogger writes the segment after a listed prefix as [FILTERED]" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(Cybertrain::Middleware.new, Cybertrain::Logger.new(sink))
  Cybertrain::ParameterFilter.path_prefixes = ["/results/"]
  stack.call(build_ctx("GET", "/results/s3cr3t-Link_token"))
  stack.call(build_ctx("DELETE", "/results/s3cr3t-Link_token?page=2"))
  stack.call(build_ctx("GET", "/posts/s3cr3t"))
  Cybertrain::ParameterFilter.path_prefixes = []
  lines = LogCapture.entries(sink.string)
  assert_equal "INFO Started GET \"/results/[FILTERED]\" for 127.0.0.1", lines[0]
  assert_equal "INFO Started DELETE \"/results/[FILTERED]?page=2\" for 127.0.0.1", lines[2]
  assert_equal "INFO Started GET \"/posts/s3cr3t\" for 127.0.0.1", lines[4]
  assert sink.string.index("Link_token").nil?
end

test "a filtered name with ^ or $ is held to the start or the end of the parameter's name" do
  f = Cybertrain::ParameterFilter
  assert_equal "code=[FILTERED]&state=st&postal_code=100&code_type=a", f.filter_query("code=c-1&state=st&postal_code=100&code_type=a")
  assert_equal "%63ODE=[FILTERED]", f.filter_query("%63ODE=c-1")
  f.names = ["^pin", "cvv$", "^", "$", "^$"]
  assert f.filter?("pin")
  assert f.filter?("PIN_2")
  refute f.filter?("spin")
  assert f.filter?("card_cvv")
  refute f.filter?("cvv_2")
  refute f.filter?("title")
  refute f.filter?("")
  f.names = Cybertrain::ParameterFilter::DEFAULT_NAMES
end

test "Config#filter_path_prefixes is empty by default" do
  assert_equal 0, Cybertrain::Config.new.filter_path_prefixes.size
end

test "Config#filter_parameters comes from CYBERTRAIN_FILTER_PARAMETERS, Rails' list by default" do
  ENV["CYBERTRAIN_FILTER_PARAMETERS"] = ""
  assert_equal Cybertrain::ParameterFilter::DEFAULT_NAMES, Cybertrain::Config.new.filter_parameters
  ENV["CYBERTRAIN_FILTER_PARAMETERS"] = " pin, ,cvv,"
  assert_equal ["pin", "cvv"], Cybertrain::Config.new.filter_parameters
  ENV["CYBERTRAIN_FILTER_PARAMETERS"] = ""
end

test "RequestLogger reports the final status" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(endpoint, Cybertrain::Logger.new(sink))
  stack.call(build_ctx("GET", "/missing"))
  assert_includes sink.string, "Completed 404 in "
end

test "RequestLogger logs Completed 500 and re-raises when the app raises" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(endpoint, Cybertrain::Logger.new(sink))
  message = assert_raises("ArgumentError") { stack.call(build_ctx("GET", "/boom")) }
  assert_equal "kaboom", message
  lines = LogCapture.entries(sink.string)
  assert_equal 2, lines.size
  assert_equal "INFO Started GET \"/boom\" for 127.0.0.1", lines[0]
  assert lines[1].start_with?("INFO Completed 500 in "), lines[1]
  assert lines[1].end_with?("ms"), lines[1]
end

# An app whose parameter parsing hit a Query limit: the error path outside
# RequestLogger answers 400 for it (ClientError), so the access log must too.
class TooManyApp
  def call(ctx)
    raise Cybertrain::QueryTooMany, "too many parameters (limit 4096)"
  end
end

test "RequestLogger logs the status the client fault gets (400), not 500" do
  sink = StringIO.new
  stack = Cybertrain::RequestLogger.new(TooManyApp.new, Cybertrain::Logger.new(sink))
  message = assert_raises("QueryTooMany") { stack.call(build_ctx("POST", "/things")) }
  assert_equal "too many parameters (limit 4096)", message
  lines = LogCapture.entries(sink.string)
  assert_equal 2, lines.size
  assert lines[1].start_with?("INFO Completed 400 in "), lines[1]
end

test "MethodOverride turns a form POST with _method=delete into DELETE" do
  stack = Cybertrain::MethodOverride.new(endpoint)
  ctx = build_ctx("POST", "/things/1", "_method=delete", FORM)
  stack.call(ctx)
  assert_equal "DELETE", ctx.request.method
  assert_equal "DELETE 1", ctx.response.body
end

test "MethodOverride reads _method from the query string and ignores case" do
  stack = Cybertrain::MethodOverride.new(endpoint)
  ctx = build_ctx("POST", "/things/2?_method=PATCH")
  stack.call(ctx)
  assert_equal "PATCH 2", ctx.response.body
end

test "MethodOverride ignores unknown methods and non-POST requests" do
  stack = Cybertrain::MethodOverride.new(endpoint)
  ctx = build_ctx("POST", "/things/3", "_method=get", FORM)
  stack.call(ctx)
  assert_equal "POST 3", ctx.response.body
  ctx = build_ctx("GET", "/?_method=delete")
  stack.call(ctx)
  assert_equal "GET", ctx.request.method
end

test "MethodOverride ignores _method in a body that is not a form" do
  stack = Cybertrain::MethodOverride.new(endpoint)
  ctx = build_ctx("POST", "/things/4", "_method=delete", { "content-type" => "text/plain" })
  stack.call(ctx)
  assert_equal "POST 4", ctx.response.body
end

test "MethodOverride on a malformed form body raises QueryMalformed (a 400 through ClientError)" do
  stack = Cybertrain::MethodOverride.new(endpoint)
  assert_raises("QueryMalformed") { stack.call(build_ctx("POST", "/things/1", "_method=%zz", FORM)) }
  assert_raises("QueryMalformed") { stack.call(build_ctx("POST", "/things/1?_method=%zz")) }
end

test "MethodOverride and the Router share one validation of the form body" do
  stack = Cybertrain::MethodOverride.new(endpoint)
  ctx = build_ctx("POST", "/things/1?q=1", "_method=delete", FORM)
  # a tree a reader parsed before the Router, from the validated texts it owns
  q = Cybertrain::Query.parse(ctx.request.utf8_query_string)
  body_text = ctx.request.utf8_body
  stack.call(ctx)
  assert_equal "DELETE 1", ctx.response.body
  # every reader took the one validated text the Request holds
  assert body_text.equal?(ctx.request.utf8_body)
  assert_equal "_method=delete", body_text
  # the Router builds ctx.params as its own tree (query, then form, then the
  # captures); a tree parsed earlier is never changed
  assert !ctx.params.equal?(q)
  assert_equal "1", q["q"]
  assert_equal 1, q.to_h.length
  assert !q.key?("_method")
  assert !q.key?("id")
  assert_equal "1", ctx.params["q"]
  assert_equal "delete", ctx.params["_method"]
  assert_equal "1", ctx.params["id"]
  ctx.params.set_value("_method", "changed")
  ctx.params.set_value("q", "changed")
  assert_equal "1", q["q"]
  assert_equal "delete", Cybertrain::Query.parse(ctx.request.utf8_body)["_method"]
end

# SessionStore parses every cookie on every request but reads only its own,
# so a cookie another app set on the parent domain must not fail the request
# whether or not it percent-decodes ("50%off" does not: Cookies keeps the raw
# value, on both runtimes).
test "a foreign cookie that does not percent-decode does not fail the request" do
  stack = Cybertrain::SessionStore.new(endpoint, secret: "s" * 32)
  ctx = build_ctx("GET", "/", "", { "cookie" => "promo=50%off; theme=dark" })
  assert_nil stack.call(ctx)
  assert_equal 200, ctx.response.status
  assert_equal "[app]", ctx.response.body
end

test "App runs the default stack down to the router" do
  sink = StringIO.new
  router = endpoint
  app = Cybertrain::App.new(router, public_root: "test/no_such_public_dir", logger: Cybertrain::Logger.new(sink))
  assert_equal router, app.router
  ctx = build_ctx("POST", "/things/5", "_method=delete", FORM)
  assert_nil app.call(ctx)
  assert_equal "DELETE 5", ctx.response.body
  assert_includes sink.string, "Started POST \"/things/5\" for 127.0.0.1"
  assert_includes sink.string, "Completed 200 in "
end

test "App without logging writes nothing to its logger" do
  sink = StringIO.new
  app = Cybertrain::App.new(endpoint, public_root: "test/no_such_public_dir", logging: false, logger: Cybertrain::Logger.new(sink))
  ctx = build_ctx("GET", "/")
  app.call(ctx)
  assert_equal "[app]", ctx.response.body
  assert_equal "", sink.string
end

Cybertrain::Test.run!
