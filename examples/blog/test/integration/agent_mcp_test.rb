# The MCP server at /mcp (Config#agent_path) as an AI agent uses it: the
# tools are what config/routes.rb opens with `agent:`, called with a user's
# token. The controllers have nothing written for agents. users(:one) is an
# admin, users(:two) is not. script/e2e.d/mcp_client/client.mjs makes such
# calls with the official SDK.
require "test_helper"

class AgentMcpTest < ActionDispatch::IntegrationTest
  BODY = "Written by an agent, on Rails."
  TOOLS = %w[admin_articles_list articles_create articles_get articles_list articles_update]

  test "the tools are the actions the routes open, and none deletes" do
    token = token_for(users(:two))
    rpc(token, "tools/list", {})
    assert_response :ok
    tools = response.parsed_body["result"]["tools"]
    assert_equal TOOLS, tools.map { |tool| tool["name"] }.sort
    tools.each do |tool|
      reads = %w[articles_list articles_get admin_articles_list].include?(tool["name"])
      assert_equal reads, tool["annotations"]["readOnlyHint"]
    end

    first = articles(:one)
    call_tool(token, "articles_delete", { "id" => first.id })
    assert_equal(-32_602, response.parsed_body["error"]["code"])
    assert_equal 2, Article.count
  end

  test "the articles are listed as the JSON the site already has" do
    token = token_for(users(:two))
    call_tool(token, "articles_list", {})
    assert_equal false, answer["isError"]
    assert_equal ["Second article", "Hello Rails"], listed_titles
    call_tool(token, "articles_list", { "order" => "old" })
    assert_equal ["Hello Rails", "Second article"], listed_titles
    assert_equal "articles_list |  | order | success | 200", last_line
  end

  test "a create saves the article and answers it" do
    token = token_for(users(:two))
    call_tool(token, "articles_create", { "title" => "By an agent", "body" => BODY })
    assert_equal false, answer["isError"]
    made = Article.find_by(title: "By an agent")
    refute made.nil?
    assert_equal BODY, made.body
    assert_equal made.id, answer["structuredContent"]["id"]
    assert_equal "By an agent", answer["structuredContent"]["title"]
    assert_equal "articles_create | #{made.id} | title body | success | 201", last_line
  end

  test "an update changes what is sent and nothing else" do
    token = token_for(users(:two))
    first = articles(:one)
    call_tool(token, "articles_update", { "id" => first.id, "title" => "Hello agents" })
    assert_equal false, answer["isError"]
    stored = Article.find(first.id)
    assert_equal "Hello agents", stored.title
    assert_equal first.body, stored.body
    assert_equal "articles_update | #{first.id} | id title | success | 200", last_line
  end

  test "what the model refuses is told by argument, and nothing is saved" do
    token = token_for(users(:two))
    call_tool(token, "articles_create", { "title" => "Hello Rails", "body" => "short" })
    assert_equal true, answer["isError"]
    assert_includes answer_text, "title: has already been taken"
    assert_includes answer_text, "body: is too short (minimum is 10 characters)"
    assert_equal 2, Article.count
    assert_equal "articles_create |  | title body | invalid | 422", last_line
  end

  test "an argument the tool does not take is refused" do
    token = token_for(users(:two))
    call_tool(token, "articles_create", { "title" => "By an agent", "body" => BODY, "cover_key" => "stolen-key" })
    assert_equal true, answer["isError"]
    assert_includes answer_text, "cover_key: is not an argument of this tool"
    assert_equal 2, Article.count
  end

  test "without a valid token nothing is answered, signed in or not" do
    sign_in_as users(:one)
    ["", "ctat_#{"1" * 32}"].each do |token|
      rpc(token, "tools/list", {})
      assert_response :unauthorized
      assert response.header("WWW-Authenticate").to_s.start_with?("Bearer realm=")
      call_tool(token, "articles_create", { "title" => "By nobody", "body" => BODY })
      assert_response :unauthorized
    end
    assert_equal 2, Article.count
    assert_equal 0, AgentEvent.count
  end

  test "the admin list answers an admin's agent, and refuses another user's, who sees it listed" do
    call_tool(token_for(users(:one)), "admin_articles_list", {})
    assert_equal false, answer["isError"]
    assert_includes answer_text, "Hello Rails"
    assert_equal "admin_articles_list |  |  | success | 200", last_line

    call_tool(token_for(users(:two)), "admin_articles_list", {})
    assert_equal true, answer["isError"]
    refute answer_text.include?("Hello Rails")
    assert_equal "admin_articles_list |  |  | refused | 404", last_line
  end

  test "the log has a line for each call, and no value" do
    token = token_for(users(:two))
    rpc(token, "tools/list", {})
    call_tool(token, "articles_create", { "title" => "Secret title", "body" => BODY })
    call_tool(token, "articles_create", { "title" => "Secret title", "body" => "tiny" })
    assert_equal 2, AgentEvent.count
    AgentEvent.all.to_a.each do |event|
      assert_equal "laptop", event.token_name
      assert_equal users(:two).id, event.user_id
      text = event.to_json
      ["Secret", "agent, on", "tiny", token].each { |value| refute text.include?(value), value }
    end
  end

  private

  # A token of user's, as an agent holds it.
  def token_for(user)
    issued = AgentToken.issue(user, "laptop", 90)
    issued[1].to_s
  end

  # One message of a client that began with `initialize` (2025-11-25).
  def rpc(token, method, params)
    headers = { "MCP-Protocol-Version" => "2025-11-25" }
    headers["Authorization"] = "Bearer #{token}" unless token.empty?
    message = { "jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params }
    post "/mcp", params: message, headers: headers, as: :json
  end

  def call_tool(token, name, arguments)
    rpc(token, "tools/call", { "name" => name, "arguments" => arguments })
  end

  def answer = response.parsed_body["result"]

  def answer_text = answer["content"][0]["text"].to_s

  def listed_titles
    answer["structuredContent"]["articles"].map { |article| article["title"] }
  end

  # The newest line of the audit log:
  # tool | record | argument names | result | status.
  def last_line
    line = AgentEvent.all.order(id: :desc).first
    [line.tool_name, line.record_key, line.argument_names, line.result, line.status.to_s].join(" | ")
  end
end
