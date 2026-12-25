# cybertrain-test: standalone -- it loads the models of test/fixtures/gen_agent, whose Article other tests define too

require "json"
require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/application"
require "cybertrain/middleware/error_pages"
require "cybertrain/test/client"
require "cybertrain/agent"
require_relative "fixtures/gen_agent/gen/models/article"
require_relative "fixtures/gen_agent/gen/models/comment"
require_relative "fixtures/gen_agent/gen/models/badge"
require_relative "fixtures/gen_agent/gen/models/event"
require_relative "fixtures/gen_agent/gen/models/slot"
require_relative "fixtures/gen_agent/gen/models/venue"
require_relative "fixtures/gen_agent/app/models/article"
require_relative "fixtures/gen_agent/app/models/comment"
require_relative "fixtures/gen_agent/app/models/badge"
require_relative "fixtures/gen_agent/app/models/event"
require_relative "fixtures/gen_agent/app/models/slot"
require_relative "fixtures/gen_agent/app/models/venue"

# The REST door for programs (Cybertrain::Agent::Access and Dispatcher): a
# request with an access token runs the application's own action as the
# token's user, and what a browser is told with a redirect or a page comes
# back as a status and JSON. Every row of the outcomes, the refusals before
# the action, the limits and the audit log, through a whole
# Cybertrain::Application with its session and CSRF check. Controllers,
# routes and tools are hand-written in the shape gen writes them; the store
# keeps its tokens and lines in memory. cybertrain/agent links SQLite through
# FFI, so the snapshot comes from the compiled binary (spikes/NOTES.md rule
# 23).

ACCESS_LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(ACCESS_LOG)
Cybertrain::DB.connect(":memory:")
Cybertrain::DB.with do |c|
  c.execute("CREATE TABLE articles (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, body TEXT NOT NULL, " \
            "created_at TEXT, updated_at TEXT)")
  c.execute("CREATE TABLE comments (id INTEGER PRIMARY KEY AUTOINCREMENT, article_id INTEGER, commenter TEXT, " \
            "body TEXT, created_at TEXT, updated_at TEXT)")
  c.execute("CREATE TABLE venues (id INTEGER PRIMARY KEY, name TEXT)")
  c.execute("CREATE TABLE badges (id INTEGER PRIMARY KEY, event_id INTEGER, color TEXT)")
  c.execute("CREATE TABLE slots (id INTEGER PRIMARY KEY, event_id INTEGER, title TEXT, minutes INTEGER)")
  c.execute("CREATE TABLE events (id INTEGER PRIMARY KEY, venue_id INTEGER, name TEXT, state TEXT, seats INTEGER, " \
            "rows INTEGER, score REAL, price REAL, open_to_all INTEGER, held_on TEXT, doors_at TEXT, extras TEXT)")
end

GOOD = "ctat_good"
AUTH = { "Authorization" => "Bearer #{GOOD}" }

# Tokens and the audit log in memory; a mode makes the log fail.
class MemoryStore < Cybertrain::Agent::Store
  LINES = Array.new(0) { "" }
  MODE = ["ok"]

  def verify_agent(raw)
    case raw
    when GOOD then Cybertrain::Agent::Grant.new(3, 7, "laptop")
    when "ctat_other" then Cybertrain::Agent::Grant.new(4, 8, "server")
    end
  end

  def start_agent_event(entry)
    raise "no table" if MODE[0] == "raise"
    return 0 if MODE[0] == "none"

    LINES << "start"
    LINES.size
  end

  def finish_agent_event(id, entry)
    raise "gone" if MODE[0] == "no finish"

    LINES[id - 1] = "#{entry.agent_token_name}:#{entry.agent_user_id} [#{entry.agent_tool}] #{entry.agent_route} " \
                    "##{entry.agent_record_id} (#{entry.agent_arguments}) #{entry.agent_result} #{entry.agent_status} " \
                    "#{entry.agent_client_ip}"
    nil
  end
end

# What the actions saw and did.
RAN = Array.new(0) { "" }

class BaseController < Cybertrain::Controller
  before_action :resume_session

  def controller_path = "articles"

  def resume_session
    @user_id = agent_request? ? agent_user_id : session[:user_id].to_s.to_i
  end

  def run_callback(name)
    case name
    when :resume_session then resume_session
    else super
    end
  end
end

class ArticlesController < BaseController
  before_action :find_article, only: [:show, :update, :destroy]

  def index
    RAN << "from #{params[:from]}"
  end

  def show
    render json: @article.to_json(only: ["id", "title"])
  end

  def create
    RAN << "create by #{@user_id}"
    @article = Article.new(params.expect(article: [:title, :body]))
    if @article.save
      flash[:notice] = "Created"
      redirect_to "/articles/#{@article.id}"
    else
      render html: "<form>", status: :unprocessable_entity
    end
  end

  # Redirects either way, as many applications do.
  def update
    RAN << "update"
    if @article.update(params.expect(article: [:title, :body]))
      redirect_to "/articles"
    else
      redirect_to "/articles/#{@article.id}/edit"
    end
  end

  # Deletes, archives or keeps the article, as its title has it.
  def destroy
    case @article.title
    when "Published" then flash[:notice] = "It is published."
    when "Archived" then @article.update({ "body" => "archived, not deleted" })
    when "Swept" then Article.where(id: @article.id).delete_all
    when "Elsewhere" then Article.find(@article.id).destroy
    when "Columns" then @article.update_columns({ "body" => "archived, not deleted" })
    when "Queued" then return render(json: '{"queued":true}', status: 202)
    else @article.destroy
    end
    redirect_to "/articles"
  end

  def find_article
    @article = Article.find_by(id: params[:id])
    head :not_found if @article.nil?
  end

  def run_callback(name)
    case name
    when :find_article then find_article
    else super
    end
  end

  def view_assigns
    { "article" => @article }
  end
end

# Tells nothing of its changes, as a model written by hand.
class UntrackedArticle < Article
  def changed_names__dirty(saved) = Cybertrain::Dirty::UNTRACKED
end

# One action per outcome.
class OutcomesController < BaseController
  before_action :send_away, only: [:sent_away]
  before_action :forbid, only: [:forbidden]
  rate_limit to: 1, within: 60, only: [:limited], store: :memory, with: :slow_down
  rescue_from ArgumentError, with: :handled

  def sent_away = head(:ok)
  def forbidden = head(:ok)
  def limited = render(plain: "ok")

  def seen
    names = Array.new(0) { "" }
    ["cookie", "authorization", "if-none-match", "accept", "x-forwarded-for", "content-type"].each do |name|
      names << "#{name}=#{request.header(name)}"
    end
    signed = cookies.signed[:user_id].nil? ? "none" : "some"
    render plain: "#{@user_id} #{session.keys.size} #{signed} #{request.client_ip} #{names.join(" ")} #{params[:id]}"
  end

  def alerted
    RAN << "alerted"
    flash[:alert] = "The shop is closed."
    redirect_to "/"
  end

  def broken
    raise "secret detail"
  end

  def answered
    raise ArgumentError, "sorry"
  end

  def csv
    response.set_header("Content-Disposition", "attachment")
    response.content_type = "text/csv"
    response.body = "a,b"
    response.performed!
  end

  def moved = redirect_to("/articles")
  def nothing = head(:no_content)
  def teapot = render(json: '{"reason":"teapot"}', status: 409)

  def cookied
    session[:user_id] = "9"
    cookies[:theme] = "dark"
    render plain: "ok"
  end

  # Saves, then has no format a program asked for.
  def csv_only
    @article = Article.create({ "title" => "Only csv", "body" => "long enough body" })
    head :not_acceptable
  end

  def records
    RAN << request.body
    response.set_header("Location", "/own")
    render json: '{"own":true}', status: :created
  end

  # Finds the record; what it does with it is in the title that is sent.
  def quiet
    @article = Article.find(params[:id])
    sent = params.expect(article: [:title, :body])
    case sent["title"]
    when "forgotten" then nil
    when "assigned" then @article.assign_attributes(sent)
    when "redirected"
      @article.assign_attributes(sent)
      return redirect_to("/articles")
    when "refused"
      @article.assign_attributes(sent)
      return head(:conflict)
    when "own json"
      @article.assign_attributes(sent)
      return render(json: '{"queued":true}', status: 202)
    when "hidden"
      @article = nil
      return redirect_to("/articles")
    when "untracked"
      @article = UntrackedArticle.new({ "title" => "Untracked" })
      return redirect_to("/articles")
    when "half"
      @article.update({ "body" => "another long body" })
      @article.assign_attributes(sent)
    else @article.update(sent)
    end
    head :not_acceptable
  end

  def unsaved
    @article = Article.new({ "title" => "Never" })
    return head(:not_acceptable) if params[:how] == "406"
    return render(json: '{"queued":true}', status: 202) if params[:how] == "json"

    redirect_to "/articles"
  end

  def draft
    @draft = Article.create(params.expect(article: [:title, :body]))
    redirect_to "/drafts"
  end

  # Creates, and has no instance variable that says so.
  def silent = redirect_to("/articles")

  def crashed
    @article = Article.create({ "title" => "Saved", "body" => "long enough body" })
    raise "secret detail"
  end

  def handled = render(plain: "sorry", status: :bad_request)

  def slow_down = redirect_to("/slow")
  def send_away = redirect_to("/session/new")
  def forbid = render(plain: "Editors only", status: :forbidden)

  def run_callback(name)
    case name
    when :send_away then send_away
    when :forbid then forbid
    when :slow_down then slow_down
    when :handled then handled
    else super
    end
  end

  def view_assigns
    { "article" => @article, "draft" => @draft }
  end
end

# An event and its slots.
class EventsController < BaseController
  def update
    @event = Event.find(params[:id])
    @event.update(params.expect(event: [:name, { slots_attributes: [:title] }]))
    return head(:not_acceptable) if @event.name == "Stream only"

    redirect_to "/articles"
  end

  def view_assigns
    { "event" => @event }
  end
end

# No before callback asks who the agent acts for.
class PublicController < Cybertrain::Controller
  def index
    RAN << "public"
    render plain: "public"
  end
end

Field = Cybertrain::Agent::Field

def article_fields
  [Field.scalar_field("title", :string, false, ""), Field.scalar_field("body", :string, false, "")]
end

def add_tool(name, kind, verb, pattern, key = "", fields = Field.no_fields, query = Field.no_words)
  models = key == "article" ? ["Article"] : Field.no_words
  Cybertrain::Agent.register_tool(
    Cybertrain::Agent::Tool.new(name, kind, verb, pattern, key, "article", models, fields, query, "")
  )
end

def outcome_route(router, verb, name, &block)
  router.add_action(verb, "/#{name}", &block).agent_tool = name
end

def access_router
  r = Cybertrain::Router.new
  r.add_action("GET", "/articles") { |ctx| ArticlesController.new(ctx).process(:index) { |c| c.index } }
   .agent_tool = "articles_list"
  r.add_action("POST", "/articles") { |ctx| ArticlesController.new(ctx).process(:create) { |c| c.create } }
   .agent_tool = "articles_create"
  r.add_action("GET", "/articles/new") { |ctx| ctx.response.body = "new" }
  r.add_action("GET", "/articles/:id") { |ctx| ArticlesController.new(ctx).process(:show) { |c| c.show } }
   .agent_tool = "articles_get"
  r.add_action("PATCH", "/articles/:id") { |ctx| ArticlesController.new(ctx).process(:update) { |c| c.update } }
   .agent_tool = "articles_update"
  r.add_action("DELETE", "/articles/:id") { |ctx| ArticlesController.new(ctx).process(:destroy) { |c| c.destroy } }
   .agent_tool = "articles_delete"
  outcome_route(r, "GET", "sent_away") { |ctx| OutcomesController.new(ctx).process(:sent_away) { |c| c.sent_away } }
  outcome_route(r, "GET", "forbidden") { |ctx| OutcomesController.new(ctx).process(:forbidden) { |c| c.forbidden } }
  outcome_route(r, "GET", "limited") { |ctx| OutcomesController.new(ctx).process(:limited) { |c| c.limited } }
  outcome_route(r, "GET", "seen") { |ctx| OutcomesController.new(ctx).process(:seen) { |c| c.seen } }
  outcome_route(r, "POST", "alerted") { |ctx| OutcomesController.new(ctx).process(:alerted) { |c| c.alerted } }
  outcome_route(r, "GET", "broken") { |ctx| OutcomesController.new(ctx).process(:broken) { |c| c.broken } }
  outcome_route(r, "GET", "answered") { |ctx| OutcomesController.new(ctx).process(:answered) { |c| c.answered } }
  outcome_route(r, "GET", "csv") { |ctx| OutcomesController.new(ctx).process(:csv) { |c| c.csv } }
  outcome_route(r, "GET", "moved") { |ctx| OutcomesController.new(ctx).process(:moved) { |c| c.moved } }
  outcome_route(r, "GET", "nothing") { |ctx| OutcomesController.new(ctx).process(:nothing) { |c| c.nothing } }
  outcome_route(r, "GET", "teapot") { |ctx| OutcomesController.new(ctx).process(:teapot) { |c| c.teapot } }
  outcome_route(r, "GET", "cookied") { |ctx| OutcomesController.new(ctx).process(:cookied) { |c| c.cookied } }
  outcome_route(r, "POST", "csv_only") { |ctx| OutcomesController.new(ctx).process(:csv_only) { |c| c.csv_only } }
  outcome_route(r, "POST", "records") { |ctx| OutcomesController.new(ctx).process(:records) { |c| c.records } }
  outcome_route(r, "POST", "unsaved") { |ctx| OutcomesController.new(ctx).process(:unsaved) { |c| c.unsaved } }
  outcome_route(r, "POST", "silent") { |ctx| OutcomesController.new(ctx).process(:silent) { |c| c.silent } }
  outcome_route(r, "POST", "crashed") { |ctx| OutcomesController.new(ctx).process(:crashed) { |c| c.crashed } }
  r.add_action("PATCH", "/events/:id") { |ctx| EventsController.new(ctx).process(:update) { |c| c.update } }
   .agent_tool = "events_update"
  r.add_action("PATCH", "/quiet/:id") { |ctx| OutcomesController.new(ctx).process(:quiet) { |c| c.quiet } }
   .agent_tool = "quiet"
  # A get tool two segments below the collection, of another record.
  r.add_action("GET", "/articles/:article_id/comments/:id") { |ctx| ctx.response.body = "comment" }
   .agent_tool = "comments_get"
  r.add_action("POST", "/drafts") { |ctx| OutcomesController.new(ctx).process(:draft) { |c| c.draft } }
   .agent_tool = "drafts_create"
  # A scope of any depth above the collection.
  r.add_action("POST", "/in/*place/articles") { |ctx| ArticlesController.new(ctx).process(:create) { |c| c.create } }
   .agent_tool = "placed_create"
  r.add_action("GET", "/in/*place/articles/:id") { |ctx| ArticlesController.new(ctx).process(:show) { |c| c.show } }
   .agent_tool = "placed_get"
  outcome_route(r, "GET", "public") { |ctx| PublicController.new(ctx).process(:index) { |c| c.index } }
  r
end

add_tool("articles_list", :list, "GET", "/articles", "", Field.no_fields, ["from"])
add_tool("articles_create", :create, "POST", "/articles", "article", article_fields)
add_tool("articles_get", :get, "GET", "/articles/:id")
add_tool("articles_update", :update, "PATCH", "/articles/:id", "article", article_fields)
add_tool("articles_delete", :delete, "DELETE", "/articles/:id")
["sent_away", "forbidden", "limited", "seen", "broken", "answered", "csv", "moved", "nothing", "teapot", "cookied",
 "public"].each { |name| add_tool(name, :list, "GET", "/#{name}") }
add_tool("alerted", :create, "POST", "/alerted")
add_tool("unsaved", :create, "POST", "/unsaved", "", [Field.scalar_field("how", :string, false, "")])
add_tool("silent", :create, "POST", "/silent")
add_tool("crashed", :create, "POST", "/crashed")
Cybertrain::Agent.register_tool(
  Cybertrain::Agent::Tool.new(
    "events_update", :update, "PATCH", "/events/:id", "event", "event", ["Event"],
    [Field.scalar_field("name", :string, false, ""),
     Field.nested_field("slots_attributes", :object_list, ["Slot"], [Field.scalar_field("title", :string, true, nil)])],
    Field.no_words, ""
  )
)
add_tool("quiet", :update, "PATCH", "/quiet/:id", "article", article_fields)
Cybertrain::Agent.register_tool(
  Cybertrain::Agent::Tool.new("drafts_create", :create, "POST", "/drafts", "article", "draft", ["Article"],
                              article_fields, Field.no_words, "")
)
add_tool("csv_only", :create, "POST", "/csv_only")
add_tool("records", :create, "POST", "/records", "",
         [Field.nested_field("slots_attributes", :object_list, Field.no_words,
                             [Field.scalar_field("id", :integer, false, nil)])])

add_tool("placed_create", :create, "POST", "/in/*place/articles", "article", article_fields)
add_tool("placed_get", :get, "GET", "/in/*place/articles/:id")

# Last, where a search from the end meets it first.
Cybertrain::Agent.register_tool(
  Cybertrain::Agent::Tool.new("comments_get", :get, "GET", "/articles/:article_id/comments/:id", "", "comment",
                              Field.no_words, Field.no_fields, Field.no_words, "")
)

Cybertrain::Agent.store = MemoryStore.new
Cybertrain::Views.configure("test/fixtures/views/formats", cache: true)

ROUTER = access_router

def access_app(rate = 0, failures = 0)
  config = Cybertrain::Config.new
  config.env = "test"
  config.secret_key_base = "agent-access-secret"
  config.log_level = :info
  config.csrf = true
  config.static_files = false
  config.agent_rate_limit = rate
  config.agent_failure_limit = failures
  Cybertrain::Application.new(router: ROUTER, url_resolver: ->(name, args, options) { "/" }, name: "the \"blog\"",
                             config: config)
end

APP = access_app

def reset
  Cybertrain::RateLimit.reset_all!
  MemoryStore::LINES.clear
  MemoryStore::MODE[0] = "ok"
  RAN.clear
  Article.delete_all
  nil
end

def read(path, headers = AUTH)
  Cybertrain::Test::Client.new(APP).get(path, headers)
end

def write(verb, path, body, headers = AUTH)
  head = { "Content-Type" => "application/json" }
  headers.each { |k, v| head[k] = v }
  Cybertrain::Test::Client.new(APP).request(verb, path, body, head)
end

def told(res) = "#{res.status} #{res.body}"

def an_article(title = "First")
  Article.create({ "title" => title, "body" => "long enough body" })
end

test "an action with JSON answers it as it is" do
  reset
  id = an_article.id
  res = read("/articles/#{id}")
  assert_equal "200 {\"id\":#{id},\"title\":\"First\"}", told(res)
  assert_equal "no-store", res.header("Cache-Control")
  assert_equal ["laptop:7 [articles_get] GET /articles/:id ##{id} (id) success 200 127.0.0.1"], MemoryStore::LINES
end

test "an action without JSON answers its page, without the layout" do
  reset
  res = read("/articles?from=here")
  assert_equal 200, res.status
  assert_equal "text/html; charset=utf-8", res.header("Content-Type")
  assert_equal "<p>Index</p>\n", res.body
  assert_equal ["from here"], RAN
  assert_equal ["laptop:7 [articles_list] GET /articles # (from) success 200 127.0.0.1"], MemoryStore::LINES
end

test "HEAD runs the GET tool" do
  reset
  res = Cybertrain::Test::Client.new(APP).request("HEAD", "/articles", "", AUTH)
  assert_equal 200, res.status
  assert_equal ["laptop:7 [articles_list] HEAD /articles # () success 200 127.0.0.1"], MemoryStore::LINES
end

test "a create that redirects is a 201 with the record and its place" do
  reset
  res = write("POST", "/articles", '{"article":{"title":"T","body":"long enough body"}}')
  article = Article.last
  assert_equal "201 {\"id\":#{article.id},\"title\":\"T\",\"body\":\"long enough body\"}", told(res)
  assert_equal "/articles/#{article.id}", res.header("Location")
  assert_nil res.header("Set-Cookie")
  assert_equal 0, res.cookies.size
  assert_equal ["create by 7"], RAN
  assert_equal ["laptop:7 [articles_create] POST /articles ##{article.id} (title body) success 201 127.0.0.1"], MemoryStore::LINES
end

test "a create under a glob names the record's place with the segment that was sent" do
  reset
  res = write("POST", "/in/news%20desk/articles", '{"article":{"title":"T","body":"long enough body"}}')
  assert_equal 201, res.status
  place = res.header("Location").to_s
  assert_equal "/in/news%20desk/articles/#{Article.last.id}", place
  assert_equal 200, read(place).status
end

test "an update that redirects is a 200 with what was sent" do
  reset
  id = an_article.id
  res = write("PATCH", "/articles/#{id}", '{"article":{"title":"New"}}')
  assert_equal "200 {\"id\":#{id},\"title\":\"New\"}", told(res)
  assert_nil res.header("Location")
  assert_equal "New", Article.find(id).title
end

test "a delete is a 204" do
  reset
  id = an_article.id
  assert_equal "204 ", told(Cybertrain::Test::Client.new(APP).request("DELETE", "/articles/#{id}", "", AUTH))
  assert_equal 0, Article.count
  assert_equal ["laptop:7 [articles_delete] DELETE /articles/:id ##{id} (id) success 204 127.0.0.1"], MemoryStore::LINES
end

test "a record with errors is a 422 with them, whether the action rendered or redirected" do
  reset
  res = write("POST", "/articles", '{"article":{"title":"","body":"short"}}')
  assert_equal 422, res.status
  assert_equal '{"error":"Title can\'t be blank; Body is too short (minimum is 10 characters)",' \
               '"errors":{"title":["can\'t be blank"],"body":["is too short (minimum is 10 characters)"]}}', res.body
  id = an_article.id
  res = write("PATCH", "/articles/#{id}", '{"article":{"body":"short"}}')
  assert_equal 422, res.status
  assert res.body.include?('"errors":{"body":')
  assert_equal "laptop:7 [articles_update] PATCH /articles/:id ##{id} (id body) invalid 422 127.0.0.1", MemoryStore::LINES[1]
end

test "a flash alert is a 422 with its text" do
  reset
  assert_equal '422 {"error":"The shop is closed."}', told(write("POST", "/alerted", "{}"))
end

test "a before callback that redirects is a 403, one that answers keeps its status" do
  reset
  assert_equal '403 {"error":"Not allowed"}', told(read("/sent_away"))
  assert_nil read("/sent_away").header("Location")
  assert_equal '403 {"error":"Editors only"}', told(read("/forbidden"))
  assert_equal '404 {"error":"Not Found"}', told(read("/articles/12345"))
end

test "a rate limit is a 429 with the seconds, also one that redirects" do
  reset
  travel_to(Time.at(1_800_000_010))
  assert_equal "200 ok", told(read("/limited"))
  res = read("/limited")
  assert_equal '429 {"error":"Too many requests: try again in 60 seconds","retry_after":60}', told(res)
  assert_equal "60", res.header("Retry-After")
  assert MemoryStore::LINES[1].end_with?("limited 429 127.0.0.1")
end

# What the application's reporter is handed.
class KeepingSubscriber < Cybertrain::ErrorSubscriber
  KEPT = Array.new(0) { "" }

  def report(event)
    KEPT << "#{event.error_message} at #{event.error_where}"
    nil
  end
end

test "an exception is a 500 that does not repeat the message, reported as the error pages do" do
  reset
  Cybertrain.error.subscribe(KeepingSubscriber.new)
  assert_equal '500 {"error":"Internal server error"}', told(read("/broken"))
  Cybertrain.error.drain_reports(2.0)
  assert_equal 1, KeepingSubscriber::KEPT.size
  assert KeepingSubscriber::KEPT[0].include?("secret detail")
  assert ACCESS_LOG.string.include?("RuntimeError: secret detail")
  assert MemoryStore::LINES[0].end_with?("error 500 127.0.0.1")
  assert_equal '400 {"error":"sorry"}', told(read("/answered"))
  assert_equal 1, KeepingSubscriber::KEPT.size
end

test "a write that saves and has no format for programs is a success, once" do
  reset
  res = write("POST", "/csv_only", "{}")
  assert_equal 201, res.status
  assert_equal "{\"id\":#{Article.last.id}}", res.body
  assert_equal 1, Article.count
end

MAYBE_SAVED = '406 {"error":"The action has no answer in a format a program reads; it may have saved its changes"}'

test "an update without a format is a success only when the record shows the save" do
  reset
  id = an_article.id
  path = "/quiet/#{id}"
  assert_equal MAYBE_SAVED, told(write("PATCH", path, '{"article":{"title":"forgotten"}}'))
  assert MemoryStore::LINES[0].end_with?("(id title) unconfirmed 406 127.0.0.1")
  assert_equal "First", Article.find(id).title
  sent = '{"article":{"title":"New"}}'
  assert_equal "200 {\"id\":#{id},\"title\":\"New\"}", told(write("PATCH", path, sent))
  # The same again: nothing to write, and the record holds what was sent.
  assert_equal 200, write("PATCH", path, sent).status
end

test "an update that leaves the record changed and unsaved is a 422, whatever page it answers" do
  reset
  path = "/quiet/#{an_article.id}"
  unsaved = '422 {"error":"The record was not saved"}'
  assert_equal unsaved, told(write("PATCH", path, '{"article":{"title":"redirected"}}'))
  assert_equal unsaved, told(write("PATCH", path, '{"article":{"title":"assigned"}}'))
  # A save of something else is not a save of what was sent.
  assert_equal unsaved, told(write("PATCH", path, '{"article":{"title":"half"}}'))
  # A refusal of the action's own, and JSON of its own, say more.
  assert_equal '409 {"error":"Conflict"}', told(write("PATCH", path, '{"article":{"title":"refused"}}'))
  assert_equal '202 {"queued":true}', told(write("PATCH", path, '{"article":{"title":"own json"}}'))
  # A model that tracks no changes cannot tell: the action is believed.
  assert_equal 200, write("PATCH", path, '{"article":{"title":"untracked"}}').status
end

test "a create whose record was not saved is a 422" do
  reset
  assert_equal '422 {"error":"The record was not saved"}', told(write("POST", "/unsaved", "{}"))
  assert_equal '422 {"error":"The record was not saved"}', told(write("POST", "/unsaved", '{"how":"406"}'))
  assert MemoryStore::LINES[0].end_with?("invalid 422 127.0.0.1")
  # In JSON of its own the action says what it did.
  assert_equal '202 {"queued":true}', told(write("POST", "/unsaved", '{"how":"json"}'))
end

test "a write whose record cannot be found is not called a success" do
  reset
  unconfirmed = '200 {"message":"The action finished, but its record could not be read: nothing confirms that it was saved."}'
  res = write("POST", "/silent", "{}")
  assert_equal unconfirmed, told(res)
  assert_equal "application/json; charset=utf-8", res.header("Content-Type")
  assert_nil res.header("Location")
  assert_equal unconfirmed, told(write("PATCH", "/quiet/#{an_article.id}", '{"article":{"title":"hidden"}}'))
  assert MemoryStore::LINES[0].end_with?("unconfirmed 200 127.0.0.1")
  assert MemoryStore::LINES[1].end_with?("unconfirmed 200 127.0.0.1")
end

test "a delete that did not happen is a 422; one that archives the record is a success" do
  reset
  delete = ->(title) { Cybertrain::Test::Client.new(APP).request("DELETE", "/articles/#{an_article(title).id}", "", AUTH) }
  kept = '422 {"error":"The record is still there"}'
  assert_equal kept, told(delete.call("Published"))
  assert MemoryStore::LINES[0].end_with?("invalid 422 127.0.0.1")
  assert_equal "204 ", told(delete.call("Archived"))
  # Written past the record: nothing tells it from a delete that was refused.
  assert_equal kept, told(delete.call("Columns"))
  # In JSON of its own the action says what it did.
  assert_equal '202 {"queued":true}', told(delete.call("Queued"))
  assert_equal 4, Article.count
end

test "a delete that the record in hand does not know of is a success" do
  reset
  ["Swept", "Elsewhere"].each do |title|
    id = an_article(title).id
    assert_equal "204 ", told(Cybertrain::Test::Client.new(APP).request("DELETE", "/articles/#{id}", "", AUTH))
    assert MemoryStore::LINES.last.end_with?("##{id} (id) success 204 127.0.0.1")
  end
  assert_equal 0, Article.count
end

def an_event
  Event.create({ "name" => "Fair", "venue_id" => Venue.create({ "name" => "Hall" }).id })
end

test "an empty list of nested records changes nothing" do
  reset
  Slot.delete_all
  path = "/events/#{an_event.id}"
  assert_equal 200, write("PATCH", path, '{"event":{"name":"New","slots_attributes":[]}}').status
  assert_equal 0, Slot.count
  assert_equal "New", Event.last.name
  assert_equal 200, write("PATCH", path, '{"event":{"slots_attributes":[{"title":"a"}]}}').status
  assert_equal ["a"], Slot.all.to_a.map { |slot| slot.title }
  # Nothing else was sent: the action finds no event in its parameters.
  assert_equal 400, write("PATCH", path, '{"event":{"slots_attributes":[]}}').status
  assert_equal 1, Slot.count
end

test "an update without a format that wrote nested records says that it may have saved" do
  reset
  Slot.delete_all
  path = "/events/#{an_event.id}"
  assert_equal 200, write("PATCH", path, '{"event":{"name":"Stream only"}}').status
  assert_equal MAYBE_SAVED, told(write("PATCH", path, '{"event":{"slots_attributes":[{"title":"a"}]}}'))
  assert_equal 1, Slot.count
  assert MemoryStore::LINES[1].end_with?("(id slots_attributes) unconfirmed 406 127.0.0.1")
end

test "an action that raises after its save leaves the record's id in the audit log" do
  reset
  assert_equal '500 {"error":"Internal server error"}', told(write("POST", "/crashed", "{}"))
  assert_equal ["laptop:7 [crashed] POST /crashed ##{Article.last.id} () error 500 127.0.0.1"], MemoryStore::LINES
end

test "a created record with no path of its own has no Location" do
  reset
  res = write("POST", "/drafts", '{"article":{"title":"D","body":"long enough body"}}')
  assert_equal "201 {\"id\":#{Article.last.id},\"title\":\"D\",\"body\":\"long enough body\"}", told(res)
  assert_nil res.header("Location")
end

test "the action's own answer keeps its status, headers and JSON" do
  reset
  res = read("/csv")
  assert_equal "200 a,b", told(res)
  assert_equal "attachment", res.header("Content-Disposition")
  assert_equal '409 {"reason":"teapot"}', told(read("/teapot"))
  assert_equal "204 ", told(read("/nothing"))
  res = read("/moved")
  assert_equal '302 {"error":"Redirected to /articles"}', told(res)
  assert_equal "/articles", res.header("Location")
  assert MemoryStore::LINES[3].end_with?("redirected 302 127.0.0.1")
end

test "a list of records reaches the action keyed by index, and its own JSON comes back" do
  reset
  res = write("POST", "/records", '{"slots_attributes":[{"id":1},{"id":2}]}')
  assert_equal '201 {"own":true}', told(res)
  assert_equal "/own", res.header("Location")
  assert_equal ['{"slots_attributes":{"0":{"id":1},"1":{"id":2}}}'], RAN
end

test "a token that is not valid is a 401, with no line in the audit log" do
  reset
  res = read("/articles", { "Authorization" => "Bearer ctat_wrong" })
  assert_equal '401 {"error":"The access token is not valid"}', told(res)
  assert_equal 'Bearer realm="the blog"', res.header("WWW-Authenticate")
  assert_equal 401, read("/no/such/path", { "Authorization" => "Bearer ctat_wrong" }).status
  assert_equal 0, MemoryStore::LINES.size
end

test "a token in any spelling of the header keeps the cookie out" do
  reset
  ["bearer ctat_wrong", "BEARER ctat_wrong", "Token ctat_wrong", "Token token=\"ctat_wrong\""].each do |value|
    assert_equal 401, read("/articles", { "Authorization" => value, "Cookie" => "session=x" }).status
  end
  sent = { "Authorization" => "bearer ctat_good", "Cookie" => "user_id=1; session=x", "If-None-Match" => "*",
           "X-Forwarded-For" => "10.0.0.9" }
  body = read("/seen", sent).body
  assert body.start_with?("7 0 none ")
  assert body.include?(" cookie= authorization= if-none-match= accept=application/json, text/html " \
                       "x-forwarded-for=10.0.0.9 content-type=")
end

test "an access token anywhere in the header keeps the cookie out" do
  reset
  ["Basic abc, Bearer ctat_wrong", "Bearer x, Bearer ctat_wrong", "Bearer\tctat_wrong", "Bearer \"ctat_wrong\"",
   "Token realm=\"a\", token=\"ctat_wrong\"", "Token token = \"ctat_wrong\"", "Token Token=\"ctat_wrong\"",
   "Token token=\"ctat_wrong\", x=\"#{"y" * 8192}\"", "Bearer \xFF, Bearer ctat_wrong", "ctat_wrong"].each do |value|
    assert_equal "401 {\"error\":\"The access token is not valid\"}", told(read("/articles/new", { "Authorization" => value }))
  end
  assert_equal 0, MemoryStore::LINES.size
  # It counts as a wrong token.
  client = Cybertrain::Test::Client.new(access_app(0, 1))
  odd = { "Authorization" => "Basic abc, Bearer ctat_wrong" }
  assert_equal 401, client.get("/articles", odd).status
  assert_equal 429, client.get("/articles", odd).status
end

test "a header without an access token reaches the application, whatever its bytes" do
  reset
  ["Bearer \xFF", "Bearer xctat_y", "Bearer a.ctat_b.c", "Basic Y3RhdF8=", "Bearer"].each do |value|
    assert_equal "200 new", told(read("/articles/new", { "Authorization" => value }))
  end
end

test "another Bearer token, or none, goes on to the application" do
  reset
  other = read("/articles/new", { "Authorization" => "Bearer eyJhbGciOi" })
  assert_equal "200 new", told(other)
  assert_equal "200 new", told(read("/articles/new", { "Host" => "www.example.com" }))
  # The browser's write is still the CSRF check's.
  assert_equal 403, write("POST", "/articles", "{}", { "Authorization" => "Bearer eyJhbGciOi" }).status
  assert_equal 0, MemoryStore::LINES.size
end

test "_method changes nothing" do
  reset
  id = an_article.id
  form = { "Content-Type" => "application/x-www-form-urlencoded" }
  AUTH.each { |k, v| form[k] = v }
  assert_equal 404, Cybertrain::Test::Client.new(APP).request("POST", "/articles/#{id}", "_method=delete", form).status
  assert_equal 404, write("POST", "/articles/#{id}?_method=delete", "{}").status
  assert_equal 1, Article.count
end

test "what no tool answers is a 404 with a line" do
  reset
  assert_equal '404 {"error":"Not found"}', told(read("/articles/new"))
  assert_equal 404, read("/none").status
  assert_equal 404, read("/articles/1.csv").status
  assert_equal ["laptop:7 [] GET /articles/new # () refused 404 127.0.0.1", "laptop:7 [] GET # () refused 404 127.0.0.1",
                "laptop:7 [] GET /articles/:id # () refused 404 127.0.0.1"], MemoryStore::LINES
end

test "a .json path is the same call" do
  reset
  id = an_article.id
  assert_equal 200, read("/articles/#{id}.json").status
  assert_equal 201, write("POST", "/articles.json", '{"article":{"title":"J","body":"long enough body"}}').status
end

test "an application that does not ask for the user is refused" do
  reset
  assert_equal '403 {"error":"This action is not open to access tokens"}', told(read("/public"))
  assert_equal 0, RAN.size
end

test "a write needs a JSON body and no query string" do
  reset
  sent = '{"article":{"title":"T","body":"long enough body"}}'
  form = { "Content-Type" => "application/x-www-form-urlencoded" }
  AUTH.each { |k, v| form[k] = v }
  client = Cybertrain::Test::Client.new(APP)
  assert_equal 415, client.request("POST", "/articles", "article[title]=T", form).status
  assert_equal 415, client.request("POST", "/articles", sent, AUTH).status
  assert_equal 400, write("POST", "/articles?article[title]=x", sent).status
  assert_equal '400 {"error":"request body is not valid JSON"}', told(write("POST", "/articles", "{"))
  assert_equal '400 {"error":"The body must be a JSON object"}', told(write("POST", "/articles", "[]"))
  assert_equal 400, write("POST", "/articles", "{\"article\":{\"title\":\"\xFF\"}}").status
  assert_equal 0, RAN.size
  assert_equal 6, MemoryStore::LINES.size
end

test "arguments are checked before the action, and only names are kept" do
  reset
  res = write("POST", "/articles", '{"article":{"title":5,"s3cret":"s3cret"}}')
  assert_equal '422 {"error":"title must be a string; s3cret is not an argument of this tool",' \
               '"errors":{"title":["must be a string"],"s3cret":["is not an argument of this tool"]}}', told(res)
  assert_equal '422 {"error":"article is required","errors":{"article":["is required"]}}', told(write("POST", "/articles", "{}"))
  assert_equal 422, read("/articles?sort=x").status
  assert_equal 422, write("DELETE", "/articles/1", '{"why":"x"}').status
  assert_equal 0, RAN.size
  assert_equal "laptop:7 [articles_create] POST /articles # (title) invalid 422 127.0.0.1", MemoryStore::LINES[0]
end

test "a write that the audit log cannot take is not run; a read is" do
  reset
  sent = '{"article":{"title":"T","body":"long enough body"}}'
  ["raise", "none"].each do |mode|
    MemoryStore::MODE[0] = mode
    assert_equal 503, write("POST", "/articles", sent).status
    assert_equal 200, read("/articles").status
  end
  assert_equal ["from ", "from "], RAN
  MemoryStore::MODE[0] = "no finish"
  assert_equal 201, write("POST", "/articles", sent).status
end

test "the cookies and the session the action writes do not get out" do
  reset
  res = read("/cookied")
  assert_equal "200 ok", told(res)
  assert_equal 0, res.cookies.size
end

test "a token has its number of calls a minute, and past it no line" do
  reset
  travel_to(Time.at(1_800_000_010))
  client = Cybertrain::Test::Client.new(access_app(2, 0))
  assert_equal 200, client.get("/articles", AUTH).status
  assert_equal 200, client.get("/articles", AUTH).status
  res = client.get("/articles", AUTH)
  assert_equal 429, res.status
  assert_equal "50", res.header("Retry-After")
  assert_equal 2, MemoryStore::LINES.size
  assert_equal 200, client.get("/articles", { "Authorization" => "Bearer ctat_other" }).status
  travel_to(Time.at(1_800_000_060))
  assert_equal 200, client.get("/articles", AUTH).status
end

test "an address has its number of wrong tokens a minute" do
  reset
  travel_to(Time.at(1_800_000_010))
  client = Cybertrain::Test::Client.new(access_app(0, 2))
  wrong = { "Authorization" => "Bearer ctat_wrong" }
  2.times { assert_equal 401, client.get("/articles", wrong).status }
  assert_equal 429, client.get("/articles", wrong).status
  # A good token waits too: the answer does not tell which one is good.
  assert_equal 429, client.get("/articles", AUTH).status
  client.peer_address = "10.1.1.1"
  assert_equal 200, client.get("/articles", AUTH).status
  # The browser's requests from the address are not its business.
  client.peer_address = "127.0.0.1"
  assert_equal 200, client.get("/articles/new").status
  Cybertrain::RateLimit.reset_all!
  assert_equal 200, client.get("/articles", AUTH).status
end

test "the error pages leave the JSON alone" do
  reset
  client = Cybertrain::Test::Client.new(Cybertrain::ErrorPages.new(APP, "test/fixtures/error_pages"))
  assert_equal '404 {"error":"Not found"}', told(client.get("/none", AUTH))
  assert_equal '500 {"error":"Internal server error"}', told(client.get("/broken", AUTH))
  assert_equal "404 <h1>404 page</h1>\n", told(client.get("/none"))
end

test "what cannot be read is a 400 in JSON, with a line" do
  reset
  ["/articles/%FF", "/articles?from=%zz", "/articles?from=\xFF", "/articles?%zz=1"].each do |path|
    res = read(path)
    assert_equal 400, res.status
    assert res.body.start_with?("{\"error\":")
  end
  assert_equal ["laptop:7 [] GET # () refused 400 127.0.0.1", "laptop:7 [articles_list] GET /articles # () refused 400 127.0.0.1",
                "laptop:7 [articles_list] GET /articles # () refused 400 127.0.0.1",
                "laptop:7 [articles_list] GET /articles # () refused 400 127.0.0.1"], MemoryStore::LINES
end

test "the dispatcher runs a named tool with a body of its own" do
  reset
  dispatcher = Cybertrain::Agent::Dispatcher.new(ROUTER)
  grant = Cybertrain::Agent::Grant.new(3, 7, "laptop")
  outer = Cybertrain::Request.new("POST", "/mcp", { "cookie" => "a=b" }, "{}", "10.2.2.2")
  sent = '{"article":{"title":"T","body":"long enough body"}}'
  res = dispatcher.run("articles_create", "POST", "/articles", sent, grant, outer)
  assert_equal 201, res.result_status
  assert_equal :json, res.result_kind
  assert_equal Article.last.id.to_s, res.result_record_id
  assert_equal "10.2.2.2", MemoryStore::LINES[0].split(" ").last
  res = dispatcher.run("articles_get", "POST", "/articles", sent, grant, outer)
  assert_equal 404, res.result_status
  assert_equal :error, res.result_kind
  res = dispatcher.run("articles_create", "POST", "/articles", '{"article":{"title":""}}', grant, outer)
  assert_equal ["title", "body"], res.result_errors.keys
  assert_equal :html, dispatcher.run("articles_list", "GET", "/articles?from=x", "", grant, outer).result_kind
  assert_equal :empty, dispatcher.run("nothing", "GET", "/nothing", "", grant, outer).result_kind
end

test "a call leaves the caller's locale and log scope as they were" do
  reset
  I18n.available_locales = [:en, :ja]
  I18n.locale = :ja
  outer = Cybertrain::Request.new("POST", "/mcp", { "host" => "x" }, "{}", "10.2.2.2")
  scope = Cybertrain::RequestId.scope_for(outer, "abc", [:request_id])
  scope.scope_where = "McpDoor"
  saved = Cybertrain::Logger.swap_scope(scope)
  grant = Cybertrain::Agent::Grant.new(3, 7, "laptop")
  Cybertrain::Agent::Dispatcher.new(ROUTER).run("articles_list", "GET", "/articles", "", grant, outer)
  assert_equal :ja, I18n.locale
  assert_equal "McpDoor", scope.scope_where
  Cybertrain::Logger.swap_scope(saved)
  I18n.locale = nil
  I18n.available_locales = [:en]
end

test "no token is in the log" do
  assert ACCESS_LOG.string.include?("/articles")
  assert !ACCESS_LOG.string.include?("ctat_")
end

Cybertrain::Test.run!
