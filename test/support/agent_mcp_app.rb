require "json"
require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/application"
require "cybertrain/test/client"
require "cybertrain/agent"
require_relative "../fixtures/gen_agent/gen/models/article"
require_relative "../fixtures/gen_agent/gen/models/comment"
require_relative "../fixtures/gen_agent/app/models/article"
require_relative "../fixtures/gen_agent/app/models/comment"

# The application test/agent_mcp.rb and test/agent_mcp_legacy.rb call at
# /mcp: a controller, its routes and tools, hand-written in the shape gen
# writes them, a Store in memory and what builds a client's messages.

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain::DB.connect(":memory:")
Cybertrain::DB.with do |c|
  c.execute("CREATE TABLE articles (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, body TEXT NOT NULL, " \
            "created_at TEXT, updated_at TEXT)")
  c.execute("CREATE TABLE comments (id INTEGER PRIMARY KEY AUTOINCREMENT, article_id INTEGER, commenter TEXT, " \
            "body TEXT, created_at TEXT, updated_at TEXT)")
end

# Tokens and the audit log in memory; a mode makes them fail.
class McpStore < Cybertrain::Agent::Store
  LINES = Array.new(0) { "" }
  MODE = ["ok"]

  def verify_agent(raw)
    raise "no table" if MODE[0] == "raise"

    raw == "ctat_good" ? Cybertrain::Agent::Grant.new(3, 7, "laptop") : nil
  end

  def start_agent_event(entry)
    LINES << "start"
    LINES.size
  end

  def finish_agent_event(id, entry)
    LINES[id - 1] = "[#{entry.agent_tool}] #{entry.agent_route} ##{entry.agent_record_id} " \
                    "(#{entry.agent_arguments}) #{entry.agent_result} #{entry.agent_status}"
    nil
  end
end

# The characters of the page that is too long for one answer.
LONG_PAGE = "<p>#{"é" * 50_000}</p>"

# JSON as a client library or a file may hand it over: bytes without an
# encoding.
CAFE_BYTES = "{\"name\":\"caf\u00e9\"}".dup.force_encoding("BINARY")

class Article
  # An application's own code that fails after the record was saved.
  def to_param
    raise "s3cret path" if title == "No path"

    id.to_s
  end
end

class McpController < Cybertrain::Controller
  before_action :resume_session
  rate_limit to: 1, within: 60, only: [:limited], store: :memory
  rescue_from Cybertrain::RecordNotFound, with: :record_not_found

  def resume_session
    @user_id = agent_request? ? agent_user_id : 0
  end

  def record_not_found = render(plain: "Not Found", status: :not_found)

  def index = render(json: "[{\"id\":1,\"title\":\"a \\\"b\\\" é\"}]")

  def show
    @article = Article.find(params[:id])
    render json: "{\"id\":#{@article.id},\"title\":#{JSON.generate(@article.title)}}"
  end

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

  def limited = render(json: "{}")

  # Answers what its argument names.
  def page
    case params[:id].to_s
    when "short" then render(html: Cybertrain::Html.safe("<h1>Hello</h1>"))
    when "long" then render(html: Cybertrain::Html.safe(LONG_PAGE))
    when "number" then render(json: "12")
    when "bytes" then render(json: CAFE_BYTES)
    when "broken_bytes" then render(json: "{\"a\":\"\xFF\"}")
    when "comment" then render(json: "/* a note */ {\"a\":1.50,\"b\":[1e3,12345678901234567890]}")
    when "nan" then render(json: "{\"a\":NaN}")
    when "essay" then render(plain: "é" * 5000, status: 409)
    when "long_reason" then render(json: "{\"reason\":\"#{"é" * 5000}\"}", status: 409)
    when "bad_reason" then render(plain: " caf\xFF ", status: 409)
    when "empty" then head(:ok)
    when "refused" then render(json: "{\"reason\":\"it is locked\"}", status: 409)
    when "forbidden" then render(plain: "Editors only", status: 403)
    when "broken" then raise "s3cret detail"
    when "binary" then send_data("\x89PNG\xFF", type: "image/png")
    else redirect_to "/articles"
    end
  end

  # A write that does not make its record known.
  def quiet
    case params[:how].to_s
    when "broken"
      @quiet = Article.create({ "title" => "Kept", "body" => "long enough body" })
      raise "s3cret detail"
    when "unsaid" then raise "s3cret detail"
    when "format" then head(:not_acceptable)
    when "bytes" then render(json: CAFE_BYTES)
    when "alert"
      flash[:alert] = "caf\xFF is taken"
      redirect_to("/articles")
    when "busy"
      response.set_header("Retry-After", "7")
      render(json: "{\"error\":\"busy\"}", status: 503)
    else redirect_to("/articles")
    end
  end

  def run_callback(name)
    case name
    when :resume_session then resume_session
    when :record_not_found then record_not_found
    else super
    end
  end

  def view_assigns
    { "article" => @article, "quiet" => @quiet }
  end
end

Field = Cybertrain::Agent::Field

def text_field(name) = Field.scalar_field(name, :string, false, "")

def add_tool(name, kind, verb, pattern, description, key = "", fields = Field.no_fields, query = Field.no_words,
             record = "article")
  models = key == "article" ? ["Article"] : Field.no_words
  Cybertrain::Agent.register_tool(
    Cybertrain::Agent::Tool.new(name, kind, verb, pattern, key, record, models, fields, query, description)
  )
end

add_tool("articles_list", :list, "GET", "/articles", "List articles.", "", Field.no_fields, ["page"])
add_tool("articles_create", :create, "POST", "/articles", "Create one article.", "article",
         [text_field("title"), text_field("body")])
add_tool("articles_get", :get, "GET", "/articles/:id", "Get one article.")
add_tool("articles_update", :update, "PATCH", "/articles/:id",
         "Update one article. The application also checks: title_is_polite.", "article",
         [text_field("title"), text_field("body")])
add_tool("articles_delete", :delete, "DELETE", "/articles/:id", "Delete one article.")
add_tool("schedules_update", :update, "PATCH", "/schedules/:id", "Update one schedule.", "schedule",
         [Field.nested_field("slots_attributes", :object_list, Field.no_words, [text_field("title")])], Field.no_words,
         "schedule")
add_tool("limited_list", :list, "GET", "/limited", "List limited.")
add_tool("pages_get", :get, "GET", "/pages/:id", "Get one page.")
add_tool("quiet_create", :create, "POST", "/quiet", "Create one quiet.", "", [text_field("how")], Field.no_words, "quiet")

def mcp_router
  r = Cybertrain::Router.new
  r.add_action("GET", "/articles") { |ctx| McpController.new(ctx).process(:index) { |c| c.index } }
   .agent_tool = "articles_list"
  r.add_action("POST", "/articles") { |ctx| McpController.new(ctx).process(:create) { |c| c.create } }
   .agent_tool = "articles_create"
  r.add_action("GET", "/articles/:id") { |ctx| McpController.new(ctx).process(:show) { |c| c.show } }
   .agent_tool = "articles_get"
  r.add_action("PATCH", "/articles/:id") { |ctx| McpController.new(ctx).process(:update) { |c| c.update } }
   .agent_tool = "articles_update"
  r.add_action("DELETE", "/articles/:id") { |ctx| McpController.new(ctx).process(:destroy) { |c| c.destroy } }
   .agent_tool = "articles_delete"
  r.add_action("GET", "/limited") { |ctx| McpController.new(ctx).process(:limited) { |c| c.limited } }
   .agent_tool = "limited_list"
  r.add_action("GET", "/pages/:id") { |ctx| McpController.new(ctx).process(:page) { |c| c.page } }
   .agent_tool = "pages_get"
  r.add_action("POST", "/quiet") { |ctx| McpController.new(ctx).process(:quiet) { |c| c.quiet } }
   .agent_tool = "quiet_create"
  r
end

# `hosts` is Config#hosts_from_env.
def mcp_app(path = "/mcp", rate = 0, hosts = Field.no_words, router = mcp_router, env = "test")
  config = Cybertrain::Config.new
  config.env = env
  config.secret_key_base = "agent-mcp-secret"
  config.log_level = :none
  config.static_files = false
  config.csrf = false
  config.agent_path = path
  config.agent_rate_limit = rate
  config.agent_failure_limit = 0
  config.allowed_hosts = ["localhost", "www.example.test"]
  config.hosts_from_env = hosts
  config.release = "v12"
  config.database_path = ":memory:"
  Cybertrain::Application.new(router: router, url_resolver: ->(name, args, options) { "/" }, name: "blog", config: config)
end

Cybertrain::Agent.store = McpStore.new
APP = mcp_app

def reset
  Cybertrain::RateLimit.reset_all!
  McpStore::LINES.clear
  McpStore::MODE[0] = "ok"
  Article.delete_all
  nil
end

# What every request of a client carries.
def client_headers
  { "Host" => "app.test", "Authorization" => "Bearer ctat_good", "Content-Type" => "application/json",
    "Accept" => "application/json, text/event-stream" }
end

# `changes` has the headers that differ; an empty value leaves one out.
def headers_with(changes)
  out = client_headers
  changes.each_key do |name|
    out[name] = changes[name].to_s
    out.delete(name) if changes[name].to_s.empty?
  end
  out
end

NO_CHANGES = { "Host" => "app.test" }

def post(body, changes = NO_CHANGES, app = APP)
  Cybertrain::Test::Client.new(app).request("POST", "/mcp", body, headers_with(changes))
end

def told(res) = "#{res.status} #{res.body}"

def an_article = Article.create({ "title" => "First", "body" => "long enough body" })
