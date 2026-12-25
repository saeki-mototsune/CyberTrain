# cybertrain-test: standalone -- it loads the models of test/fixtures/gen_agent, whose Article other tests define too

require_relative "support/agent_mcp_app"

# The MCP server at /mcp for clients of 2025-11-25 and 2025-06-18, which
# begin with `initialize` and send no `_meta` of the later protocol
# (test/agent_mcp.rb has that one, and what stands before any message).
# cybertrain/agent links SQLite through FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).

def message(method, params = "{}", id = "1")
  "{\"jsonrpc\":\"2.0\",\"id\":#{id},\"method\":\"#{method}\",\"params\":#{params}}"
end

def hello(version)
  params = "{\"protocolVersion\":\"#{version}\",\"capabilities\":{\"roots\":{}}," \
           "\"clientInfo\":{\"name\":\"a client\",\"version\":\"1\"}}"
  post(message("initialize", params))
end

def version_of(res)
  doc = Cybertrain::Cast.hash(JSON.parse(res.body))
  Cybertrain::Cast.hash(doc["result"])["protocolVersion"].to_s
end

test "initialize agrees on a version, and opens no session" do
  reset
  res = hello("2025-11-25")
  puts told(res)
  assert_equal "application/json; charset=utf-8", res.header("Content-Type")
  assert_nil res.header("Mcp-Session-Id")
  assert_equal "2025-06-18", version_of(hello("2025-06-18"))
  # A version the server does not have: the latest it can begin with.
  ["2024-11-05", "2025-03-26", "2099-01-01", "2026-07-28"].each { |v| assert_equal "2025-11-25", version_of(hello(v)) }
  puts told(post(message("initialize")))
end

test "notifications/initialized is a 202 without a body" do
  reset
  res = post('{"jsonrpc":"2.0","method":"notifications/initialized"}', { "MCP-Protocol-Version" => "2025-11-25" })
  assert_equal "202 ", told(res)
end

test "ping is answered with nothing" do
  reset
  assert_equal '200 {"jsonrpc":"2.0","id":"p-1","result":{}}', told(post(message("ping", "{}", '"p-1"')))
  assert_equal 200, post('{"jsonrpc":"2.0","id":1,"method":"ping"}').status
end

test "a client that sends no version header after initialize is served" do
  reset
  bare = post(message("tools/list"))
  assert_equal 200, bare.status
  assert !bare.body.include?("resultType")
  assert !bare.body.include?("ttlMs")
  assert bare.body.start_with?('{"jsonrpc":"2.0","id":1,"result":{"tools":[{"name":"articles_list","title":"List articles",')
  ["2025-11-25", "2025-06-18"].each do |version|
    assert_equal bare.body, post(message("tools/list"), { "MCP-Protocol-Version" => version }).body
  end
end

test "a tool is called without the headers of the later protocol" do
  reset
  params = '{"name":"articles_list","arguments":{},"_meta":{"progressToken":3}}'
  puts told(post(message("tools/call", params), { "MCP-Protocol-Version" => "2025-06-18" }))
  puts told(post(message("tools/call", '{"name":"articles_get","arguments":{"id":"999"}}')))
  puts told(post(message("tools/call", '{"name":"nothing"}')))
  assert_equal ["[articles_list] GET /articles # () success 200",
                "[articles_get] GET /articles/:id #999 (id) refused 404",
                "[nothing]  # () refused 404"], McpStore::LINES
end

test "a version the server does not have is a 400" do
  reset
  ["2024-11-05", "2025-03-26", "2099-01-01", "x"].each do |version|
    assert_equal '400 {"jsonrpc":"2.0","id":1,"error":{"code":-32022,"message":"Unsupported protocol version","data":' \
                 "{\"supported\":[\"2026-07-28\",\"2025-11-25\",\"2025-06-18\"],\"requested\":\"#{version}\"}}}",
                 told(post(message("tools/list"), { "MCP-Protocol-Version" => version }))
  end
  # The header of the later protocol without its _meta, and beside initialize.
  puts told(post(message("tools/list"), { "MCP-Protocol-Version" => "2026-07-28" }))
  puts told(post(message("initialize", '{"protocolVersion":"2025-11-25"}'), { "MCP-Protocol-Version" => "2026-07-28" }))
end

test "_meta that names an earlier version is served as that version" do
  reset
  params = '{"_meta":{"io.modelcontextprotocol/protocolVersion":"2025-11-25"}}'
  res = post(message("tools/list", params), { "MCP-Protocol-Version" => "2025-11-25" })
  assert_equal 200, res.status
  assert !res.body.include?("resultType")
end

test "an unknown method is an error of the protocol, a batch is not taken" do
  reset
  puts told(post(message("resources/list")))
  puts told(post(message("server/discover")))
  puts told(post("[#{message("ping")}]"))
end

Cybertrain::Test.run!
