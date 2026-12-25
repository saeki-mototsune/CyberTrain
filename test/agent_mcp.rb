# cybertrain-test: standalone -- it loads the models of test/fixtures/gen_agent, whose Article other tests define too

require "base64"
require "tmpdir"
require_relative "support/agent_mcp_app"

# The MCP server at /mcp (Cybertrain::Agent::Mcp) as a client of the
# 2026-07-28 protocol sees it, and what stands before any message: the
# method, the Origin, the token. test/agent_mcp_legacy.rb has the clients
# that begin with `initialize`. cybertrain/agent links SQLite through FFI, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

# Boot ends the process (Roles.fail_boot), so its test runs this program
# again as a child, as test/boot_encryption.rb does.
CHILD_FLAG = "CYBERTRAIN_AGENT_MCP_CHILD"
unless ENV[CHILD_FLAG].to_s.empty?
  router = mcp_router
  router.add_action("GET", "/mcp") { |ctx| ctx.response.body = "about us" }
  mcp_app(ENV[CHILD_FLAG].to_s, 0, Field.no_words, router).boot
  puts "booted"
  exit(0)
end

VERSION = "2026-07-28"
META = "\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":\"2026-07-28\"," \
       "\"io.modelcontextprotocol/clientCapabilities\":{}}"

# A request as text; `params` are the members beside `_meta`.
def message(method, params = "", id = "1", meta = META)
  inner = [params, meta].reject { |part| part.empty? }.join(",")
  "{\"jsonrpc\":\"2.0\",\"id\":#{id},\"method\":\"#{method}\",\"params\":{#{inner}}}"
end

def modern_headers(method, name = "")
  { "MCP-Protocol-Version" => VERSION, "Mcp-Method" => method, "Mcp-Name" => name }
end

def modern(method, params = "", name = "", app = APP)
  post(message(method, params), modern_headers(method, name), app)
end

def call_tool(name, arguments, app = APP)
  modern("tools/call", "\"name\":\"#{name}\",\"arguments\":#{arguments}", name, app)
end

# The `result` of a 200 answer.
def result_of(res)
  assert_equal 200, res.status
  doc = Cybertrain::Cast.hash(JSON.parse(res.body))
  Cybertrain::Cast.hash(doc["result"])
end

# The answer of a call: "ok" or "error", then its text blocks.
def texts_of(res)
  result = result_of(res)
  out = [result["isError"] == true ? "error" : "ok"]
  Cybertrain::Cast.array(result["content"]).each { |block| out << Cybertrain::Cast.hash(block)["text"].to_s }
  out
end

# Status, code and id of a JSON-RPC error, and its message.
def fault_of(res)
  doc = Cybertrain::Cast.hash(JSON.parse(res.body))
  error = Cybertrain::Cast.hash(doc["error"])
  id = doc.key?("id") ? JSON.generate(doc["id"]) : "none"
  "#{res.status} #{error["code"]} id=#{id} #{error["message"]}"
end

test "only POST is answered, before the token is asked for" do
  reset
  ["GET", "DELETE", "PUT", "OPTIONS", "HEAD"].each do |verb|
    res = Cybertrain::Test::Client.new(APP).request(verb, "/mcp", "", { "Host" => "app.test" })
    assert_equal 405, res.status
    assert_equal "POST", res.header("Allow")
  end
end

test "a request without a valid access token is a 401, whatever else it has" do
  reset
  body = message("tools/list")
  ["", "Bearer eyJhbGciOi", "Basic dTpw", "Bearer ctat_wrong"].each do |value|
    res = post(body, { "Authorization" => value, "Cookie" => "_blog_session=x" })
    assert_equal 401, res.status
    assert_equal 'Bearer realm="blog"', res.header("WWW-Authenticate")
    assert_nil res.header("Set-Cookie")
  end
  # The token comes before the body.
  assert_equal 401, post("not json", { "Authorization" => "" }).status
  McpStore::MODE[0] = "raise"
  assert_equal '500 {"error":"Internal server error"}', told(post(body))
end

test "an Origin is taken when its host is configured, another is a 403 before the token" do
  reset
  app = mcp_app("/mcp", 0, ["app.test"])
  body = message("tools/list")
  headers = modern_headers("tools/list")
  own = ["https://app.test", "http://app.test:3000", "https://APP.test", "http://localhost:5173",
         "https://www.example.test:8443"]
  own.each { |origin| assert_equal 200, post(body, headers.merge({ "Origin" => origin }), app).status }
  others = ["https://evil.test", "null", "app.test", "https://app.test.evil.test", "https://app.test/x", "file://",
            "https://\xFF"]
  others.each do |origin|
    res = post(body, headers.merge({ "Origin" => origin, "Authorization" => "" }), app)
    assert_equal '403 {"error":"This Origin may not use the MCP server"}', told(res)
  end
end

# DNS rebinding: the attacker's name leads to the server's address, so the
# browser sends the same name as Host and as Origin.
test "without configured hosts no Origin is taken, the request's own Host least of all" do
  reset
  body = message("tools/call", '"name":"articles_list","arguments":{}')
  call = modern_headers("tools/call", "articles_list")
  [APP, mcp_app("/mcp", 0, Field.no_words, mcp_router, "production")].each do |app|
    ["http://evil.test", "http://localhost"].each do |origin|
      res = post(body, call.merge({ "Host" => "evil.test", "Origin" => origin }), app)
      assert_equal '403 {"error":"This Origin may not use the MCP server"}', told(res)
    end
    assert_equal 0, McpStore::LINES.size
    # A client that is no browser sends none.
    assert_equal 200, post(body, call, app).status
    McpStore::LINES.clear
  end
end

test "a forwarded host is not believed for the Origin" do
  reset
  headers = modern_headers("tools/list").merge({ "Host" => "10.0.0.5:3000", "X-Forwarded-Host" => "public.example.test",
                                                 "Origin" => "https://public.example.test" })
  body = message("tools/list")
  assert_equal 403, post(body, headers, mcp_app("/mcp", 0, ["10.0.0.5"])).status
  assert_equal 200, post(body, headers, mcp_app("/mcp", 0, ["10.0.0.5", "public.example.test"])).status
end

test "a body that is not JSON is refused by its type, then by its text" do
  reset
  assert_equal '415 {"error":"The Content-Type must be application/json"}',
               told(post(message("tools/list"), { "Content-Type" => "text/plain" }))
  assert_equal "400 -32700 id=none The body is not valid JSON", fault_of(post("{"))
  assert_equal "400 -32700 id=none The body is not valid JSON", fault_of(post(""))
  assert_equal "400 -32700 id=none The body is not valid JSON", fault_of(post("{\"a\":\"\xFF\"}"))
  # Half of a surrogate pair is no character, and no text could repeat it.
  assert_equal "400 -32700 id=none The body is not valid JSON", fault_of(post(message("tools/list", "", '"\ud800"')))
  deep = "\"a\":#{"[" * 5000}#{"]" * 5000}"
  assert_equal "400 -32700 id=none The body is not valid JSON", fault_of(post(message("tools/list", deep)))
end

test "a message that is not a single request or notification is refused" do
  reset
  one = message("tools/list")
  puts fault_of(post("[#{one},#{one}]"))
  puts fault_of(post("[]"))
  puts fault_of(post("12"))
  puts fault_of(post("null"))
  puts fault_of(post('{"id":4,"method":"tools/list"}'))
  puts fault_of(post('{"jsonrpc":"1.0","id":"x","method":"tools/list"}'))
  # A response: its id is of a request of the server's, which sends none.
  puts fault_of(post('{"jsonrpc":"2.0","id":4,"result":{}}'))
  puts fault_of(post('{"jsonrpc":"2.0","id":4,"error":{"code":1,"message":"x"}}'))
  puts fault_of(post('{"jsonrpc":"2.0","id":4,"method":7}'))
  puts fault_of(post('{"jsonrpc":"2.0","id":4,"method":"tools/list","params":[1]}'))
  puts fault_of(post('{"jsonrpc":"2.0","id":4,"method":"tools/list","params":{"_meta":3}}'))
end

test "an id is a string or a 64-bit integer, and comes back as it was sent" do
  reset
  headers = modern_headers("tools/nothing")
  ["7", "0", "-3", "9223372036854775807", "-9223372036854775808", '"a b"', '"7"', '""', '"日本 \"q\""'].each do |id|
    res = post(message("tools/nothing", "", id), headers)
    assert_equal "404 -32601 id=#{JSON.generate(JSON.parse(id))} Unknown method: tools/nothing", fault_of(res)
  end
  # The last would take seconds to write out again.
  ["null", "1.5", "true", "{}", "[1]", "9223372036854775808", "-9223372036854775809", "9" * 100_000].each do |id|
    assert_equal "400 -32600 id=none id must be a string or a 64-bit integer",
                 fault_of(post(message("tools/nothing", "", id), headers))
  end
end

test "a notification is taken without an answer, a request without an id is not run" do
  reset
  ["notifications/cancelled", "notifications/nothing", "nothing"].each do |method|
    res = post("{\"jsonrpc\":\"2.0\",\"method\":\"#{method}\"}")
    assert_equal "202 ", told(res)
    assert_nil res.header("Content-Type")
  end
  id = an_article.id
  body = "{\"jsonrpc\":\"2.0\",\"method\":\"tools/call\",\"params\":" \
         "{\"name\":\"articles_delete\",\"arguments\":{\"id\":#{id}},#{META}}}"
  assert_equal "400 -32600 id=none tools/call is a request and needs an id", fault_of(post(body))
  assert_equal 1, Article.count
  assert_equal 0, McpStore::LINES.size
  res = post('{"jsonrpc":"2.0","method":"notifications/x"}', { "MCP-Protocol-Version" => "1900-01-01" })
  assert_equal '400 {"jsonrpc":"2.0","error":{"code":-32022,"message":"Unsupported protocol version","data":' \
               '{"supported":["2026-07-28","2025-11-25","2025-06-18"],"requested":"1900-01-01"}}}', told(res)
end

test "the version, the method and the name in the headers have to be the body's" do
  reset
  params = '"name":"articles_list","arguments":{}'
  body = message("tools/call", params)
  good = modern_headers("tools/call", "articles_list")
  assert_equal 200, post(body, good).status
  puts fault_of(post(body, good.merge({ "MCP-Protocol-Version" => "" })))
  puts fault_of(post(body, good.merge({ "MCP-Protocol-Version" => "2025-11-25" })))
  puts fault_of(post(body, good.merge({ "Mcp-Method" => "" })))
  puts fault_of(post(body, good.merge({ "Mcp-Method" => "tools/list" })))
  puts fault_of(post(body, good.merge({ "Mcp-Method" => "Tools/Call" })))
  puts fault_of(post(body, good.merge({ "Mcp-Name" => "" })))
  puts fault_of(post(body, good.merge({ "Mcp-Name" => "articles_get" })))
  puts fault_of(post(body, good.merge({ "Mcp-Name" => "日本" })))
  # A name is asked of tools/call alone.
  assert_equal 200, post(message("tools/list"), modern_headers("tools/list")).status
  # The calls that did not agree did not run.
  assert_equal 1, McpStore::LINES.size
end

test "Mcp-Name may be Base64 between markers" do
  reset
  body = message("tools/call", '"name":"articles_list","arguments":{}')
  encoded = "=?base64?#{Base64.strict_encode64("articles_list")}?="
  assert_equal 200, post(body, modern_headers("tools/call", encoded)).status
  other = "=?base64?#{Base64.strict_encode64("articles_get")}?="
  [other, "=?base64?%%%?=", "=?base64?/w==?=", "=?BASE64?#{Base64.strict_encode64("articles_list")}?=", "=?base64?="].each do |name|
    assert_equal '400 {"jsonrpc":"2.0","id":1,"error":{"code":-32020,"message":"Mcp-Name is not params.name"}}',
                 told(post(body, modern_headers("tools/call", name)))
  end
  name = "日本"
  body = message("tools/call", "\"name\":\"#{name}\"")
  encoded = "=?base64?#{Base64.strict_encode64(name)}?="
  assert_equal "200 -32602 id=1 Unknown tool: 日本", fault_of(post(body, modern_headers("tools/call", encoded)))
end

test "_meta needs its version and its capabilities, and a version the server has" do
  reset
  headers = modern_headers("tools/list")
  version = "\"io.modelcontextprotocol/protocolVersion\":\"2026-07-28\""
  capabilities = "\"io.modelcontextprotocol/clientCapabilities\":{}"
  puts fault_of(post(message("tools/list", "", "1", "\"_meta\":{#{capabilities}}"), headers))
  puts fault_of(post(message("tools/list", "", "1", "\"_meta\":{#{version}}"), headers))
  puts fault_of(post(message("tools/list", "", "1", ""), headers))
  puts fault_of(post(message("tools/list", "", "1", "\"_meta\":{#{version},#{capabilities.sub("{}", "[]")}}"), headers))
  later = "\"_meta\":{#{version.sub("2026-07-28", "2027-01-01")},#{capabilities}}"
  res = post(message("tools/list", "", "1", later), headers.merge({ "MCP-Protocol-Version" => "2027-01-01" }))
  assert_equal 400, res.status
  puts res.body
end

test "server/discover says what the server is" do
  reset
  res = modern("server/discover")
  assert_equal "application/json; charset=utf-8", res.header("Content-Type")
  assert_equal "no-store", res.header("Cache-Control")
  puts told(res)
end

test "an unknown method is a 404, and so are those the protocol dropped" do
  reset
  ["resources/list", "initialize", "ping"].each do |method|
    assert_equal "404 -32601 id=1 Unknown method: #{method}", fault_of(modern(method))
  end
end

test "tools/list has every tool, in the order of the routes, on one page" do
  reset
  res = modern("tools/list")
  assert_equal res.body, modern("tools/list").body
  # Ruby's older json breaks the line in an empty Array or object.
  puts JSON.pretty_generate(result_of(res)).gsub(/\[\s+\]/, "[]").gsub(/\{\s+\}/, "{}")
  assert_equal "200 -32602 id=1 The list has one page, so there is no cursor to follow",
               fault_of(modern("tools/list", '"cursor":"x"'))
  assert_equal 0, McpStore::LINES.size
end

test "a read answers its JSON as an object and as text" do
  reset
  puts told(call_tool("articles_list", "{}"))
  id = an_article.id
  result = result_of(call_tool("articles_get", "{\"id\":#{id}}"))
  assert_equal({ "id" => id, "title" => "First" }, result["structuredContent"])
  assert_equal ["ok", "{\"id\":#{id},\"title\":\"First\"}"], texts_of(call_tool("articles_get", "{\"id\":\"#{id}\"}"))
  assert_equal ["ok", '{"value":12}'], texts_of(call_tool("pages_get", '{"id":"number"}'))
  assert_equal ["ok", "The action answered with nothing."], texts_of(call_tool("pages_get", '{"id":"empty"}'))
end

test "writes answer the record, and each call leaves one line" do
  reset
  result = result_of(call_tool("articles_create", '{"title":"T","body":"long enough body"}'))
  id = Article.last.id
  assert_equal({ "id" => id, "title" => "T", "body" => "long enough body" }, result["structuredContent"])
  assert_equal false, result["isError"]
  assert_equal ["ok", "{\"id\":#{id},\"title\":\"New\"}"], texts_of(call_tool("articles_update", "{\"id\":#{id},\"title\":\"New\"}"))
  result = result_of(call_tool("articles_delete", "{\"id\":\"#{id}\"}"))
  assert_equal({ "id" => id }, result["structuredContent"])
  assert_equal 0, Article.count
  assert_equal ["[articles_create] POST /articles ##{id} (title body) success 201",
                "[articles_update] PATCH /articles/:id ##{id} (id title) success 200",
                "[articles_delete] DELETE /articles/:id ##{id} (id) success 204"], McpStore::LINES
end

test "a write that shows no record says that nothing confirms it" do
  reset
  puts texts_of(call_tool("quiet_create", '{"how":"x"}'))
  assert_equal "[quiet_create] POST /quiet # (how) unconfirmed 200", McpStore::LINES[0]
end

test "a page is a text, cut when it is long, and bytes are not repeated" do
  reset
  assert_equal ["ok", "<h1>Hello</h1>"], texts_of(call_tool("pages_get", '{"id":"short"}'))
  assert !result_of(call_tool("pages_get", '{"id":"short"}')).key?("structuredContent")
  texts = texts_of(call_tool("pages_get", '{"id":"long"}'))
  assert_equal LONG_PAGE[0, 40_000], texts[1]
  assert_equal "The answer was cut: these are the first 40000 of its 50007 characters.", texts[2]
  assert_equal ["ok", "The action answered 5 bytes of image/png, which is not text."],
               texts_of(call_tool("pages_get", '{"id":"binary"}'))
end

test "JSON of any encoding is answered, and what JSON does not allow is not repeated" do
  reset
  cafe = "{\"name\":\"caf\u00e9\"}"
  ["pages_get", "quiet_create"].each do |name|
    res = call_tool(name, name == "pages_get" ? '{"id":"bytes"}' : '{"how":"bytes"}')
    assert_equal ["ok", cafe], texts_of(res)
    assert_equal({ "name" => "caf\u00e9" }, result_of(res)["structuredContent"])
  end
  assert_equal ["ok", '{"a":1.5,"b":[1000.0,12345678901234567890]}'], texts_of(call_tool("pages_get", '{"id":"comment"}'))
  assert_equal ["ok", '{"a":NaN}'], texts_of(call_tool("pages_get", '{"id":"nan"}'))
  assert_equal ["ok", "The action answered 9 bytes of application/json, which is not text."],
               texts_of(call_tool("pages_get", '{"id":"broken_bytes"}'))
end

test "a long refusal is cut and says so, and bytes that are no text are cleaned" do
  reset
  cut = "... (cut: these are the first 4000 of its 5000 characters)"
  assert_equal ["error", "#{"é" * 4000}#{cut}"], texts_of(call_tool("pages_get", '{"id":"essay"}'))
  text = texts_of(call_tool("pages_get", '{"id":"long_reason"}'))[1]
  assert text.start_with?("Conflict.\nThe application answered: {\"reason\":\"éé")
  assert text.end_with?("... (cut: these are the first 4000 of its 5013 characters)")
  assert_equal ["error", "caf\uFFFD."], texts_of(call_tool("pages_get", '{"id":"bad_reason"}'))
  assert_equal ["error", "caf\uFFFD is taken."], texts_of(call_tool("quiet_create", '{"how":"alert"}'))
end

test "a failure after the action is a result that says it may have saved" do
  reset
  res = call_tool("articles_create", '{"title":"No path","body":"long enough body"}')
  assert_equal ["error", "The action ran, but its answer could not be made. " \
                         "Read the records before you try again: it may have saved."], texts_of(res)
  assert_equal 1, Article.count
  assert_equal ["[articles_create] POST /articles # (title body) error 500"], McpStore::LINES
end

# Nothing an action can do makes a read's answer raise, so the text is asked
# for by itself.
test "a read whose answer cannot be made says nothing of a save" do
  text = "The action ran, but its answer could not be made."
  members = Cybertrain::Agent::McpTools.lost_members(Cybertrain::Agent.tool_named("articles_get"))
  assert_equal "\"content\":[{\"type\":\"text\",\"text\":\"#{text}\"}],\"isError\":true", members
end

test "a failure of the server itself is an error of the protocol, without its text" do
  reset
  add_tool("broken_list", :list, "GET", "/broken", "caf\xFF")
  res = post(message("tools/list", "", '"a-1"'), modern_headers("tools/list"), mcp_app)
  Cybertrain::Agent.tools.pop
  assert_equal '500 {"jsonrpc":"2.0","id":"a-1","error":{"code":-32603,"message":"Internal server error"}}', told(res)
  assert_equal 0, McpStore::LINES.size
end

test "a refusal is a result the model can act on" do
  reset
  puts texts_of(call_tool("articles_create", '{"title":"","body":"short"}'))
  puts texts_of(call_tool("articles_create", '{"title":5,"s3cret":"s3cret"}'))
  puts texts_of(call_tool("articles_create", "{}"))
  puts texts_of(call_tool("articles_get", '{"id":999}'))
  puts texts_of(call_tool("pages_get", '{"id":"refused"}'))
  puts texts_of(call_tool("pages_get", '{"id":"forbidden"}'))
  puts texts_of(call_tool("pages_get", '{"id":"broken"}'))
  puts texts_of(call_tool("pages_get", '{"id":"elsewhere"}'))
  # The lines hold no values.
  puts McpStore::LINES
  assert !McpStore::LINES.join.include?("\"s3cret\"")
end

test "a write that failed says what may have been saved" do
  reset
  message = "error Internal server error. It may have saved the record "
  assert texts_of(call_tool("quiet_create", '{"how":"broken"}')).join(" ").start_with?("#{message}#{Article.last.id}: ")
  puts texts_of(call_tool("quiet_create", '{"how":"unsaid"}'))
  puts texts_of(call_tool("quiet_create", '{"how":"format"}'))
  puts texts_of(call_tool("quiet_create", '{"how":"busy"}'))
end

test "a limit of the action is a result, the token's own a 429" do
  reset
  travel_to(Time.at(1_800_000_010))
  assert_equal ["ok", "{}"], texts_of(call_tool("limited_list", "{}"))
  assert_equal ["error", "Too many requests: try again in 60 seconds."], texts_of(call_tool("limited_list", "{}"))
  # The token's limit counts a call once, and a list as well.
  reset
  app = mcp_app("/mcp", 2)
  assert_equal 200, call_tool("articles_list", "{}", app).status
  assert_equal 200, modern("tools/list", "", "", app).status
  res = call_tool("articles_list", "{}", app)
  assert_equal '429 {"error":"Too many requests: try again in 50 seconds","retry_after":50}', told(res)
  assert_equal "50", res.header("Retry-After")
  assert_equal 1, McpStore::LINES.size
end

test "an unknown tool and params without a name are errors of the protocol" do
  reset
  assert_equal "200 -32602 id=1 Unknown tool: articles_publish", fault_of(call_tool("articles_publish", '{"t":"s3cret"}'))
  assert_equal ["[articles_publish]  # () refused 404"], McpStore::LINES
  long = "a" * 5000
  assert_equal "200 -32602 id=1 Unknown tool: #{"a" * 64}...", fault_of(call_tool(long, "{}"))
  headers = modern_headers("tools/call", "x")
  assert_equal "200 -32602 id=1 params.name must be a string", fault_of(post(message("tools/call"), headers))
  assert_equal 2, McpStore::LINES.size
end

test "arguments that are no object leave one line, without a value" do
  reset
  ['["s3cret"]', "null", '"s3cret"', "5"].each do |arguments|
    assert_equal "200 -32602 id=1 params.arguments must be an object", fault_of(call_tool("articles_get", arguments))
  end
  assert_equal ["[articles_get] GET /articles/:id # () refused 400"] * 4, McpStore::LINES
  McpStore::LINES.clear
  assert_equal "200 -32602 id=1 Unknown tool: nothing", fault_of(call_tool("nothing", "[1]"))
  assert_equal ["[nothing]  # () refused 404"], McpStore::LINES
end

test "a call without arguments is a call with none" do
  reset
  assert_equal "ok", texts_of(modern("tools/call", '"name":"articles_list"', "articles_list"))[0]
end

test "the path is a setting, and an empty one leaves it to the application" do
  reset
  body = message("tools/list")
  headers = headers_with(modern_headers("tools/list"))
  moved = mcp_app("/api/mcp")
  assert_equal 200, Cybertrain::Test::Client.new(moved).request("POST", "/api/mcp", body, headers).status
  router = mcp_router
  router.add_action("POST", "/mcp") { |ctx| ctx.response.body = "the application's own" }
  visitor = { "Authorization" => "" }
  assert_equal "the application's own", post(body, visitor, mcp_app("", 0, Field.no_words, router)).body
  assert_equal "the application's own", post(body, visitor, mcp_app("/api/mcp", 0, Field.no_words, router)).body
end

test "a route of the application's at the path is refused at boot" do
  config = Cybertrain::Config.new
  router = mcp_router
  assert_equal "", Cybertrain::Features.route_problem(router, config)
  router.add_action("GET", "/:page") { |ctx| ctx.response.body = "any page" }
  assert_equal "", Cybertrain::Features.route_problem(router, config)
  router.add_action("GET", "/mcp") { |ctx| ctx.response.body = "about us" }
  puts Cybertrain::Features.route_problem(router, config)
  # The Router takes this for /mcp.
  config.agent_path = "/mcp.json"
  assert Cybertrain::Features.route_problem(router, config).start_with?("agent_path")
  config.agent_path = ""
  assert_equal "", Cybertrain::Features.route_problem(router, config)
end

# What is answered before the health check and the stream endpoint would hide
# them.
test "the paths of the server and the document are their own, where there are tools" do
  config = Cybertrain::Config.new
  router = mcp_router
  config.agent_path = config.health_path
  assert_equal "agent_path must differ from health_path (both are \"/up\")",
               Cybertrain::Features.route_problem(router, config)
  config.agent_path = config.stream_path
  assert_equal "agent_path must differ from stream_path (both are \"/cybertrain/stream\")",
               Cybertrain::Features.route_problem(router, config)
  config.agent_path = config.openapi_path
  assert_equal "agent_path must differ from openapi_path (both are \"/openapi.json\")",
               Cybertrain::Features.route_problem(router, config)
  config.agent_path = ""
  config.openapi_path = config.health_path
  assert_equal "openapi_path must differ from health_path (both are \"/up\")",
               Cybertrain::Features.route_problem(router, config)
  config.openapi_path = config.stream_path
  assert_equal "openapi_path must differ from stream_path (both are \"/cybertrain/stream\")",
               Cybertrain::Features.route_problem(router, config)
  config.openapi_path = ""
  config.health_path = ""
  assert_equal "", Cybertrain::Features.route_problem(router, config)
end

test "without a tool the application may have those paths" do
  config = Cybertrain::Config.new
  router = mcp_router
  router.add_action("GET", "/mcp") { |ctx| ctx.response.body = "about us" }
  config.health_path = "/mcp"
  tools = Cybertrain::Agent.tools
  kept = tools.dup
  tools.clear
  problem = Cybertrain::Features.route_problem(router, config)
  kept.each { |tool| Cybertrain::Agent.register_tool(tool) }
  assert_equal "", problem
  assert_equal "agent_path must differ from health_path (both are \"/mcp\")",
               Cybertrain::Features.route_problem(router, config)
end

def boot_child(path)
  dir = Dir.mktmpdir("cybertrain-agent-mcp")
  out = "#{dir}/stdout.log"
  ENV[CHILD_FLAG] = path
  pid = 0
  if RUBY_ENGINE == "ruby"
    pid = Process.spawn("ruby", "-I", File.expand_path("..", __dir__), $0, out: out)
  else
    pid = Process.spawn(File.expand_path($0), out: out)
  end
  ENV.delete(CHILD_FLAG)
  status = Process.waitpid2(pid)[1].exitstatus.to_i
  text = File.read(out)
  File.delete(out)
  Dir.rmdir(dir)
  "#{status} #{text}"
end

test "boot stops at such a route, and goes on with another path" do
  answer = boot_child("/mcp")
  assert answer.start_with?("1 error: agent_path (\"/mcp\") is the path of the route GET /mcp: ")
  assert !answer.include?("booted")
  assert boot_child("/api/mcp").end_with?("booted\n")
end

Cybertrain::Test.run!
