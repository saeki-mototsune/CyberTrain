# cybertrain-test: standalone -- it loads the models of test/fixtures/gen_agent, whose Article other tests define too

require "json"
require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/agent"
require_relative "fixtures/gen_agent/gen/models/article"
require_relative "fixtures/gen_agent/gen/models/comment"
require_relative "fixtures/gen_agent/app/models/article"
require_relative "fixtures/gen_agent/app/models/comment"

# What a door that names a tool calls (test/agent_access.rb has the REST
# door): Dispatcher#run_tool, which takes the arguments side by side, and
# TokenGate, which says whom a request's token acts for. A call refused
# before its action leaves its line in the audit log, without a value.
# Controllers, routes and tools are hand-written in the shape gen writes
# them. cybertrain/agent links SQLite through FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain::DB.connect(":memory:")
Cybertrain::DB.with do |c|
  c.execute("CREATE TABLE articles (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, body TEXT NOT NULL, " \
            "created_at TEXT, updated_at TEXT)")
  c.execute("CREATE TABLE comments (id INTEGER PRIMARY KEY AUTOINCREMENT, article_id INTEGER, commenter TEXT, " \
            "body TEXT, created_at TEXT, updated_at TEXT)")
end

# Tokens and the audit log in memory; a mode makes them fail.
class MemoryStore < Cybertrain::Agent::Store
  LINES = Array.new(0) { "" }
  MODE = ["ok"]

  def verify_agent(raw)
    raise "no table" if MODE[0] == "raise"

    raw == "ctat_good" ? Cybertrain::Agent::Grant.new(3, 7, "laptop") : nil
  end

  def start_agent_event(entry)
    return 0 if MODE[0] == "none"

    LINES << "start"
    LINES.size
  end

  def finish_agent_event(id, entry)
    LINES[id - 1] = "[#{entry.agent_tool}] #{entry.agent_route} ##{entry.agent_record_id} " \
                    "(#{entry.agent_arguments}) #{entry.agent_result} #{entry.agent_status}"
    nil
  end
end

# What the actions got.
RAN = Array.new(0) { "" }

class ToolsController < Cybertrain::Controller
  before_action :resume_session
  rate_limit to: 1, within: 60, only: [:limited], store: :memory

  def resume_session
    @user_id = agent_request? ? agent_user_id : 0
  end

  def index
    RAN << "from=#{params[:from]} page=#{params[:page]}"
    render json: "[]"
  end

  def show
    RAN << "id=#{params[:id]} post=#{params[:article_id]}"
    render json: "{}"
  end

  def limited = render(json: "{}")

  def create
    @article = Article.new(params.expect(article: [:title, :body, { slots_attributes: [:title] }]))
    @article.save
    redirect_to "/articles"
  end

  def update
    @article = Article.find(params[:id])
    @article.update(params.require(:article).permit(:title, :body))
    redirect_to "/articles"
  end

  def destroy
    @article = Article.find(params[:id])
    @article.destroy
    redirect_to "/articles"
  end

  # Reads its argument from no level of its own.
  def bare
    RAN << "how=#{params[:how]}"
    render json: "{}"
  end

  def comment
    @comment = Comment.new(params.expect(comment: [:commenter, :body]))
    @comment.article_id = params[:article_id].to_i
    @comment.save
    redirect_to "/articles"
  end

  def run_callback(name)
    case name
    when :resume_session then resume_session
    else super
    end
  end

  def view_assigns
    { "article" => @article, "comment" => @comment }
  end
end

Field = Cybertrain::Agent::Field

def text_field(name) = Field.scalar_field(name, :string, false, "")

def add_tool(name, kind, verb, pattern, key = "", fields = Field.no_fields, query = Field.no_words)
  Cybertrain::Agent.register_tool(
    Cybertrain::Agent::Tool.new(name, kind, verb, pattern, key, key.empty? ? "article" : key, Field.no_words, fields,
                                query, "")
  )
end

add_tool("articles_list", :list, "GET", "/articles", "", Field.no_fields, ["from", "page"])
add_tool("drafts_list", :list, "GET", "/articles/drafts")
add_tool("articles_get", :get, "GET", "/articles/:id")
add_tool("articles_create", :create, "POST", "/articles", "article",
         [text_field("title"), text_field("body"),
          Field.nested_field("slots_attributes", :object_list, Field.no_words, [text_field("title")])])
add_tool("articles_update", :update, "PATCH", "/articles/:id", "article", [text_field("title"), text_field("body")])
add_tool("articles_delete", :delete, "DELETE", "/articles/:id")
add_tool("comments_create", :create, "POST", "/articles/:article_id/comments", "comment",
         [text_field("commenter"), text_field("body")])
add_tool("pages_get", :get, "GET", "/pages/:id")
add_tool("limited_list", :list, "GET", "/limited")
add_tool("bare_create", :create, "POST", "/bare", "", [text_field("how")])
add_tool("empty_create", :create, "POST", "/empty", "article")

def tool_router
  r = Cybertrain::Router.new
  r.add_action("GET", "/articles/latest") { |ctx| ToolsController.new(ctx).process(:index) { |c| c.index } }
  r.add_action("GET", "/articles/drafts") { |ctx| ToolsController.new(ctx).process(:index) { |c| c.index } }
   .agent_tool = "drafts_list"
  r.add_action("GET", "/articles") { |ctx| ToolsController.new(ctx).process(:index) { |c| c.index } }
   .agent_tool = "articles_list"
  r.add_action("POST", "/articles") { |ctx| ToolsController.new(ctx).process(:create) { |c| c.create } }
   .agent_tool = "articles_create"
  r.add_action("GET", "/articles/:id") { |ctx| ToolsController.new(ctx).process(:show) { |c| c.show } }
   .agent_tool = "articles_get"
  r.add_action("PATCH", "/articles/:id") { |ctx| ToolsController.new(ctx).process(:update) { |c| c.update } }
   .agent_tool = "articles_update"
  r.add_action("DELETE", "/articles/:id") { |ctx| ToolsController.new(ctx).process(:destroy) { |c| c.destroy } }
   .agent_tool = "articles_delete"
  r.add_action("POST", "/articles/:article_id/comments") do |ctx|
    ToolsController.new(ctx).process(:comment) { |c| c.comment }
  end.agent_tool = "comments_create"
  # `format: false`: a dot is part of the id.
  r.add_action("GET", "/pages/:id", "", false) { |ctx| ToolsController.new(ctx).process(:show) { |c| c.show } }
   .agent_tool = "pages_get"
  r.add_action("GET", "/limited") { |ctx| ToolsController.new(ctx).process(:limited) { |c| c.limited } }
   .agent_tool = "limited_list"
  r.add_action("POST", "/bare") { |ctx| ToolsController.new(ctx).process(:bare) { |c| c.bare } }
   .agent_tool = "bare_create"
  r
end

Cybertrain::Agent.store = MemoryStore.new
DISPATCHER = Cybertrain::Agent::Dispatcher.new(tool_router)
GRANT = Cybertrain::Agent::Grant.new(3, 7, "laptop")

def reset
  Cybertrain::RateLimit.reset_all!
  MemoryStore::LINES.clear
  MemoryStore::MODE[0] = "ok"
  RAN.clear
  Article.delete_all
  nil
end

def door_request(headers = Cybertrain::Agent::Result.no_headers)
  Cybertrain::Request.new("POST", "/mcp", headers, "{}", "10.2.2.2")
end

def call_tool(name, json)
  DISPATCHER.run_tool(name, Cybertrain::Cast.hash(JSON.parse(json)), GRANT, door_request)
end

def told(result) = "#{result.result_status} #{result.result_body}"

def an_article = Article.create({ "title" => "First", "body" => "long enough body" })

test "the action's arguments reach it under its key, the path's in the path" do
  reset
  res = call_tool("articles_create", '{"title":"T","body":"long enough body"}')
  id = Article.last.id
  assert_equal "201 {\"id\":#{id},\"title\":\"T\",\"body\":\"long enough body\"}", told(res)
  assert_equal id.to_s, res.result_record_id
  assert_equal "200 {\"id\":#{id},\"title\":\"New\"}", told(call_tool("articles_update", "{\"id\":#{id},\"title\":\"New\"}"))
  res = call_tool("comments_create", "{\"article_id\":\"#{id}\",\"commenter\":\"Ann\",\"body\":\"Hi\"}")
  assert_equal 201, res.result_status
  comment = Comment.last
  assert_equal id, comment.article_id
  assert_equal 204, call_tool("articles_delete", "{\"id\":\"#{id}\"}").result_status
  assert_equal 0, Article.count
  assert_equal ["[articles_create] POST /articles ##{id} (title body) success 201",
                "[articles_update] PATCH /articles/:id ##{id} (id title) success 200",
                "[comments_create] POST /articles/:article_id/comments ##{comment.id} (article_id commenter body) success 201",
                "[articles_delete] DELETE /articles/:id ##{id} (id) success 204"], MemoryStore::LINES
end

test "a list's arguments reach it whatever they hold" do
  reset
  assert_equal 200, call_tool("articles_list", '{"from":"a&page=9 +%41日","page":2}').result_status
  assert_equal 200, call_tool("articles_list", "{}").result_status
  assert_equal ["from=a&page=9 +%41日 page=2", "from= page="], RAN
  assert_equal ["[articles_list] GET /articles # (from page) success 200",
                "[articles_list] GET /articles # () success 200"], MemoryStore::LINES
end

test "an id stays one segment, whatever it holds" do
  reset
  ["a/b", "a?id=2", "a b+c", "50%", "%2e", "日本"].each do |id|
    assert_equal 200, call_tool("articles_get", JSON.generate({ "id" => id })).result_status
    assert_equal "id=#{id} post=", RAN.last
  end
  ["a/b", "../articles", ".", "..", "a?id=2", "a b+c", "50%", "%2e", "日本"].each do |id|
    assert_equal 200, call_tool("pages_get", JSON.generate({ "id" => id })).result_status
    assert_equal "id=#{id} post=", RAN.last
  end
  assert_equal 200, call_tool("pages_get", '{"id":"v1.2.json"}').result_status
  assert_equal "id=v1.2.json post=", RAN.last
end

test "an id that the path would read as another record or route finds nothing" do
  reset
  # "drafts" is another tool's route.
  ["3.json", "3.csv", "3.x.y", "latest", "drafts", ".", "..", "../articles"].each do |id|
    assert_equal '404 {"error":"Not found"}', told(call_tool("articles_get", "{\"id\":\"#{id}\"}"))
  end
  assert_equal 0, RAN.size
  assert_equal ["[articles_get] GET /articles/:id #3.json (id) refused 404",
                "[articles_get] GET /articles/:id #3.csv (id) refused 404",
                "[articles_get] GET /articles/:id #3.x.y (id) refused 404",
                "[articles_get] GET /articles/latest #latest (id) refused 404",
                "[articles_get] GET /articles/drafts #drafts (id) refused 404",
                "[articles_get] GET /articles/:id #. (id) refused 404",
                "[articles_get] GET /articles/:id #.. (id) refused 404",
                "[articles_get] GET /articles/:id #../articles (id) refused 404"], MemoryStore::LINES
  assert_equal 200, call_tool("drafts_list", "{}").result_status
end

test "an unknown tool leaves a line, with its name when it looks like one" do
  reset
  assert_equal '404 {"error":"There is no such tool"}', told(call_tool("articles_publish", '{"title":"s3cret"}'))
  ["", "a b", "日本", "drop-table", "x\n"].each { |name| assert_equal 404, call_tool(name, "{}").result_status }
  # The longest name, a longer one, and an access token in the wrong place.
  ["a" * 64, "a" * 65, "ctat_#{"a" * 32}", "ctat_", "Bearer_ctat_#{"a" * 32}", "x_ctat_"].each { |name| assert_equal 404, call_tool(name, "{}").result_status }
  assert_equal ["[articles_publish]  # () refused 404"] + ["[]  # () refused 404"] * 5 +
               ["[#{"a" * 64}]  # () refused 404"] + ["[]  # () refused 404"] * 5, MemoryStore::LINES
end

test "missing and wrong arguments leave a line with the tool's names alone" do
  reset
  res = call_tool("articles_update", '{"title":5,"s3cret":"s3cret"}')
  assert_equal ["title", "s3cret", "id"].sort, res.result_errors.keys.sort
  assert_equal ["is required"], res.result_errors["id"]
  assert_equal ["must be a string"], res.result_errors["title"]
  assert_equal 422, res.result_status
  assert_equal 422, call_tool("articles_get", '{"id":["s3cret"]}').result_status
  assert_equal 422, call_tool("articles_get", '{"id":""}').result_status
  assert_equal 422, call_tool("articles_update", '{"id":12,"article":{"title":"s3cret"}}').result_status
  assert_equal 422, call_tool("articles_list", '{"page":null}').result_status
  assert_equal 0, RAN.size
  assert_equal ["[articles_update] PATCH /articles/:id # (title) invalid 422",
                "[articles_get] GET /articles/:id # (id) invalid 422",
                "[articles_get] GET /articles/:id # (id) invalid 422",
                "[articles_update] PATCH /articles/:id #12 (id) invalid 422",
                "[articles_list] GET /articles # (page) invalid 422"], MemoryStore::LINES
end

test "a write with nothing to write is told so in the arguments' own names" do
  reset
  nothing = '422 {"error":"There is nothing to write: give at least one of title, body, slots_attributes"}'
  assert_equal nothing, told(call_tool("articles_create", "{}"))
  # The action would get no more of an empty list.
  assert_equal nothing, told(call_tool("articles_create", '{"slots_attributes":[]}'))
  res = call_tool("articles_update", "{\"id\":#{an_article.id}}")
  assert_equal '422 {"error":"There is nothing to write: give at least one of title, body"}', told(res)
  assert_equal "[articles_create] POST /articles # () invalid 422", MemoryStore::LINES[0]
  # A permit that names nothing leaves no name to give.
  assert_equal '422 {"error":"There is nothing to write: this tool has no arguments that are written"}',
               told(call_tool("empty_create", "{}"))
  # An argument that is sent empty is the model's to judge.
  assert_equal ["title", "body"], call_tool("articles_create", '{"title":""}').result_errors.keys
  # An action that reads no level of its own can run without any.
  assert_equal 200, call_tool("bare_create", "{}").result_status
  assert_equal 200, call_tool("bare_create", '{"how":"x"}').result_status
  assert_equal ["how=", "how=x"], RAN
end

test "a rate limit's refusal leaves its line" do
  reset
  assert_equal 200, call_tool("limited_list", "{}").result_status
  res = call_tool("limited_list", "{}")
  assert_equal 429, res.result_status
  assert res.result_retry_after > 0
  assert_equal "[limited_list] GET /limited # () limited 429", MemoryStore::LINES[1]
end

test "a write that the audit log cannot take is not run" do
  reset
  MemoryStore::MODE[0] = "none"
  assert_equal 503, call_tool("articles_create", '{"title":"T","body":"long enough body"}').result_status
  assert_equal 0, Article.count
  assert_equal 404, call_tool("nothing", "{}").result_status
end

def bearer(value) = door_request({ "authorization" => value })

test "the gate tells a request without a token, with another kind, a bad one and a good one apart" do
  reset
  gate = Cybertrain::Agent::TokenGate.new("the \"blog\"", 0, 0)
  assert_equal :absent, gate.gate_passage(door_request).gate_state
  assert_equal :foreign, gate.gate_passage(bearer("Bearer eyJhbGciOi")).gate_state
  assert_equal :foreign, gate.gate_passage(bearer("Basic \xFF")).gate_state
  assert_nil gate.gate_passage(door_request).gate_refusal
  assert_nil gate.gate_passage(door_request).gate_grant
  bad = gate.gate_passage(bearer("Bearer ctat_wrong"))
  assert_equal :bad, bad.gate_state
  assert_equal '401 {"error":"The access token is not valid"}', told(bad.gate_refusal)
  assert_equal 'Bearer realm="the blog"', bad.gate_refusal.result_headers["WWW-Authenticate"]
  good = gate.gate_passage(bearer("Bearer ctat_good"))
  assert_equal :granted, good.gate_state
  assert_equal 7, good.gate_grant.agent_user_id
  assert_nil good.gate_refusal
  needed = gate.gate_challenge
  assert_equal '401 {"error":"An access token is required"}', told(needed)
  assert_equal 'Bearer realm="the blog"', needed.result_headers["WWW-Authenticate"]
end

test "the gate counts a token's requests and an address's wrong tokens" do
  reset
  travel_to(Time.at(1_800_000_010))
  gate = Cybertrain::Agent::TokenGate.new("blog", 1, 1)
  assert_equal :granted, gate.gate_passage(bearer("Bearer ctat_good")).gate_state
  over = gate.gate_passage(bearer("Bearer ctat_good"))
  assert_equal :limited, over.gate_state
  assert_nil over.gate_grant
  assert_equal 50, over.gate_refusal.result_retry_after
  assert_equal :bad, gate.gate_passage(bearer("Bearer ctat_wrong")).gate_state
  assert_equal :limited, gate.gate_passage(bearer("Bearer ctat_wrong")).gate_state
  assert_equal :absent, gate.gate_passage(door_request).gate_state
  assert_equal 0, MemoryStore::LINES.size
end

test "a token that cannot be looked up is a 500 in JSON" do
  reset
  MemoryStore::MODE[0] = "raise"
  failed = Cybertrain::Agent::TokenGate.new("blog", 0, 0).gate_passage(bearer("Bearer ctat_good"))
  assert_equal :failed, failed.gate_state
  assert_equal '500 {"error":"Internal server error"}', told(failed.gate_refusal)
  assert_nil failed.gate_grant
end

Cybertrain::Test.run!
