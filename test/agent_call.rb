require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/rate_limit"
require "cybertrain/router"
require "cybertrain/application"
require "cybertrain/test/client"

# What the core records and refuses when a program calls an action for a
# user (Cybertrain::AgentCall on the Context): the routes it may take, what
# became of the before callbacks and the action, and the layout it leaves
# out. The requests go straight to the router with a Context of their own,
# without a session or a flash, as the entry middleware sends them.
# Controllers and routes are hand-written in the shape gen/controllers.rb and
# gen/routes.rb emit; templates are test/fixtures/views/formats/**.
# cybertrain/controller links SQLite through FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

# The names of the action bodies and after callbacks that ran.
AGENT_CALL_RAN = Array.new(0) { "" }

class AgentCallBaseController < Cybertrain::Controller
  before_action :resume_session

  def controller_path = "articles"

  # The line `generate agent_tokens` adds to an application's own.
  def resume_session
    @user_id = agent_request? ? agent_user_id : 0
  end

  def run_callback(name)
    case name
    when :resume_session then resume_session
    else super
    end
  end
end

class AgentCallArticlesController < AgentCallBaseController
  before_action :stop_here, only: [:halted]
  before_action :go_away, only: [:sent_away]
  before_action :break_down, only: [:broken_before]
  after_action :note_after
  after_action :break_down, only: [:broken_after]
  rescue_from ArgumentError, with: :bad_argument

  def index
    AGENT_CALL_RAN << "index"
    @title = "Hello"
  end

  def show
    AGENT_CALL_RAN << "show"
    @title = "Hello"
    render :show, layout: "wrap"
  end

  def create
    AGENT_CALL_RAN << "create"
    @title = "Made"
    redirect_to "/articles"
  end

  def formats
    respond_to { |format| format.html { render html: "a page" } }
  end

  def whoami
    render plain: "#{agent_request?} #{@user_id}"
  end

  def halted
    AGENT_CALL_RAN << "halted"
  end

  def sent_away
    AGENT_CALL_RAN << "sent_away"
  end

  def broken_before
    AGENT_CALL_RAN << "broken_before"
  end

  def broken_after
    AGENT_CALL_RAN << "broken_after"
    @title = "Saved"
    render plain: "saved"
  end

  def handled
    @title = "Half done"
    raise ArgumentError, "handled"
  end

  def unhandled
    @title = "Half done"
    raise "unhandled"
  end

  def stop_here
    @title = "Stopped"
    head :not_found
  end

  def go_away
    redirect_to "/session/new"
  end

  def break_down
    raise ArgumentError, "before"
  end

  def bad_argument
    # Rendering twice raises, so the action's answer is taken back.
    self.response_body = nil
    render plain: "bad argument", status: :bad_request
  end

  def note_after
    AGENT_CALL_RAN << "after"
  end

  def run_callback(name)
    case name
    when :stop_here then stop_here
    when :go_away then go_away
    when :break_down then break_down
    when :bad_argument then bad_argument
    when :note_after then note_after
    else super
    end
  end

  def view_assigns
    { "title" => @title, "user_id" => @user_id }
  end
end

class AgentCallTooMany < StandardError
end

# A support desk's own agent_request?: whether the visitor asked for a person.
class AgentCallSupportController < AgentCallBaseController
  def agent_request? = true

  def resume_session
    @title = "Hello"
    @user_id = agent_user_id
  end

  def index
    @title = "Hello"
  end

  def view_assigns
    { "title" => @title }
  end
end

# Its before callbacks never ask who the agent acts for.
class AgentCallUnhookedController < Cybertrain::Controller
  before_action :look_around

  def look_around
    @title = "Seen"
  end

  def index
    AGENT_CALL_RAN << "unhooked"
    render plain: "public"
  end

  def run_callback(name)
    case name
    when :look_around then look_around
    else super
    end
  end

  def view_assigns
    { "title" => @title }
  end
end

# Around callbacks: one around every action, and one an action that answers
# itself, takes the action's exception or raises once the rest is done.
class AgentCallAroundController < AgentCallBaseController
  around_action :wrap
  around_action :gate, only: :gated
  around_action :mend, only: [:mended, :mended_before]
  around_action :late, only: :late_raise
  before_action :stop_here, only: :halted
  before_action :break_down, only: :mended_before
  after_action :note_after

  def index
    AGENT_CALL_RAN << "index"
    @title = "Around"
    render plain: "around"
  end

  def mended
    AGENT_CALL_RAN << "mended"
    raise ArgumentError, "mend me"
  end

  def wrap
    AGENT_CALL_RAN << "wrap+"
    yield
    AGENT_CALL_RAN << "wrap-"
  end

  def gate
    render plain: "gate"
  end

  def mend
    yield
  rescue ArgumentError
    render plain: "mended"
  end

  def late
    yield
    raise ArgumentError, "late"
  end

  def stop_here
    head :not_found
  end

  def break_down
    raise ArgumentError, "before"
  end

  def note_after
    AGENT_CALL_RAN << "after"
  end

  def run_callback(name)
    case name
    when :stop_here then stop_here
    when :break_down then break_down
    when :note_after then note_after
    else super
    end
  end

  def run_around(name, &block)
    case name
    when :wrap then wrap(&block)
    when :gate then gate
    when :mend then mend(&block)
    when :late then late(&block)
    else super
    end
  end

  def view_assigns
    { "title" => @title }
  end
end

# Nothing asks for the agent's user: refused, inside an around callback.
class AgentCallAroundUnhookedController < AgentCallAroundController
  skip_before_action :resume_session
  # Takes the refusal back, since rendering twice raises.
  rescue_from(ArgumentError) do |c, _e|
    c.response_body = nil
    c.render plain: "late", status: :bad_request
  end

  def view_assigns
    { "title" => "Secret" }
  end
end

# A rate limit inside an around callback, which goes on after the refusal; in
# late_raise it raises then.
class AgentCallAroundLimitedController < AgentCallAroundController
  rate_limit to: 1, within: 60, store: :memory, name: "around"
end

class AgentCallAroundLimitedLateController < AgentCallAroundLimitedController
  # Takes the refusal back, since rendering twice raises.
  rescue_from(ArgumentError) do |c, _e|
    c.response_body = nil
    c.render plain: "late", status: :bad_request
  end
end

class AgentCallLimitedController < AgentCallBaseController
  rate_limit to: 1, within: 60, only: [:plain], store: :memory, name: "plain"
  rate_limit to: 1, within: 60, only: [:with_method], store: :memory, name: "with", with: :slow_down
  rate_limit to: 1, within: 60, only: [:with_silent], store: :memory, name: "silent", with: :note_it
  rate_limit to: 1, within: 60, only: [:with_redirect], store: :memory, name: "redirect",
             redirect_to: "/session/new", alert: "Try again later."
  rate_limit to: 1, within: 60, only: [:with_rescued], store: :memory, name: "rescued", with: :boom
  rate_limit to: 1, within: 60, only: [:with_unhandled], store: :memory, name: "unhandled", with: :crash
  rate_limit to: 1, within: 60, only: [:with_client_error], store: :memory, name: "client", with: :read_missing
  rescue_from AgentCallTooMany, with: :too_many
  rate_limit to: 5, within: 60, only: [:key_answers], store: :memory, name: "key", by: :key_or_stop

  def plain
    render plain: "ok"
  end

  def with_method
    render plain: "ok"
  end

  def with_silent
    render plain: "ok"
  end

  def with_redirect
    render plain: "ok"
  end

  def with_rescued
    render plain: "ok"
  end

  def with_unhandled
    render plain: "ok"
  end

  def with_client_error
    render plain: "ok"
  end

  def key_answers
    render plain: "ok"
  end

  def slow_down
    redirect_to "/slow"
  end

  def boom
    raise AgentCallTooMany, "slow down"
  end

  def crash
    raise "crash"
  end

  def read_missing
    params.require(:missing)
  end

  def too_many
    head 429
  end

  def note_it
    AGENT_CALL_RAN << "note_it"
  end

  # Answers the request itself while asked for a key: no limit is reached.
  def key_or_stop
    head :forbidden
    "somebody"
  end

  def rate_limit_key(name)
    case name
    when :key_or_stop then key_or_stop.to_s
    else super
    end
  end

  def run_callback(name)
    case name
    when :slow_down then slow_down
    when :note_it then note_it
    when :boom then boom
    when :crash then crash
    when :read_missing then read_missing
    when :too_many then too_many
    else super
    end
  end

  def view_assigns
    { "user_id" => @user_id }
  end
end

Cybertrain::Views.configure("test/fixtures/views/formats", cache: true)

def agent_call_router
  r = Cybertrain::Router.new
  r.add_action("GET", "/articles") { |ctx| AgentCallArticlesController.new(ctx).process(:index) { |c| c.index } }
   .agent_tool = "articles_list"
  r.add_action("POST", "/articles") { |ctx| AgentCallArticlesController.new(ctx).process(:create) { |c| c.create } }
   .agent_tool = "articles_create"
  # Drawn before the marked /articles/:id, which it hides.
  r.add_action("GET", "/articles/own") { |ctx| ctx.response.body = "own" }
  r.add_action("GET", "/articles/:id") { |ctx| AgentCallArticlesController.new(ctx).process(:show) { |c| c.show } }
   .agent_tool = "articles_get"
  r.add_action("GET", "/whoami") { |ctx| AgentCallArticlesController.new(ctx).process(:whoami) { |c| c.whoami } }
   .agent_tool = "whoami"
  r.add_action("DELETE", "/articles/:id") { |ctx| AgentCallArticlesController.new(ctx).process(:whoami) { |c| c.whoami } }
   .agent_tool = "articles_delete"
  r.add_action("GET", "/formats") { |ctx| AgentCallArticlesController.new(ctx).process(:formats) { |c| c.formats } }
   .agent_tool = "formats"
  r.add_action("GET", "/halted") { |ctx| AgentCallArticlesController.new(ctx).process(:halted) { |c| c.halted } }
   .agent_tool = "halted"
  r.add_action("GET", "/sent_away") { |ctx| AgentCallArticlesController.new(ctx).process(:sent_away) { |c| c.sent_away } }
   .agent_tool = "sent_away"
  r.add_action("GET", "/broken_before") { |ctx| AgentCallArticlesController.new(ctx).process(:broken_before) { |c| c.broken_before } }
   .agent_tool = "broken_before"
  r.add_action("GET", "/handled") { |ctx| AgentCallArticlesController.new(ctx).process(:handled) { |c| c.handled } }
   .agent_tool = "handled"
  r.add_action("GET", "/unhandled") { |ctx| AgentCallArticlesController.new(ctx).process(:unhandled) { |c| c.unhandled } }
   .agent_tool = "unhandled"
  r.add_action("GET", "/support") { |ctx| AgentCallSupportController.new(ctx).process(:index) { |c| c.index } }
   .agent_tool = "support"
  r.add_action("GET", "/unhooked") { |ctx| AgentCallUnhookedController.new(ctx).process(:index) { |c| c.index } }
   .agent_tool = "unhooked"
  r.add_action("GET", "/plain") { |ctx| AgentCallLimitedController.new(ctx).process(:plain) { |c| c.plain } }
   .agent_tool = "plain"
  r.add_action("GET", "/with_method") { |ctx| AgentCallLimitedController.new(ctx).process(:with_method) { |c| c.with_method } }
   .agent_tool = "with_method"
  r.add_action("GET", "/with_silent") { |ctx| AgentCallLimitedController.new(ctx).process(:with_silent) { |c| c.with_silent } }
   .agent_tool = "with_silent"
  r.add_action("GET", "/with_redirect") { |ctx| AgentCallLimitedController.new(ctx).process(:with_redirect) { |c| c.with_redirect } }
   .agent_tool = "with_redirect"
  r.add_action("GET", "/with_rescued") { |ctx| AgentCallLimitedController.new(ctx).process(:with_rescued) { |c| c.with_rescued } }
   .agent_tool = "with_rescued"
  r.add_action("GET", "/with_unhandled") { |ctx| AgentCallLimitedController.new(ctx).process(:with_unhandled) { |c| c.with_unhandled } }
   .agent_tool = "with_unhandled"
  r.add_action("GET", "/with_client_error") { |ctx| AgentCallLimitedController.new(ctx).process(:with_client_error) { |c| c.with_client_error } }
   .agent_tool = "with_client_error"
  r.add_action("GET", "/broken_after") { |ctx| AgentCallArticlesController.new(ctx).process(:broken_after) { |c| c.broken_after } }
   .agent_tool = "broken_after"
  r.add_action("GET", "/key_answers") { |ctx| AgentCallLimitedController.new(ctx).process(:key_answers) { |c| c.key_answers } }
   .agent_tool = "key_answers"
  r
end

AGENT_CALL_ROUTER = agent_call_router

# The request as an agent of user 7 makes it, for `tool` ("" for any).
def agent_call_send(verb, path, tool = "")
  AGENT_CALL_RAN.clear
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(verb, path, {}, ""))
  ctx.agent_call = Cybertrain::AgentCall.new(7, tool)
  AGENT_CALL_ROUTER.call(ctx)
  ctx
end

# The same request as a browser makes it.
def agent_call_browse(verb, path)
  AGENT_CALL_RAN.clear
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(verb, path, {}, ""))
  AGENT_CALL_ROUTER.call(ctx)
  ctx
end

# The route an agent's request would take, asked without running it.
def agent_call_route(verb, path)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(verb, path, {}, ""))
  ctx.agent_call = Cybertrain::AgentCall.new(7, "")
  route = AGENT_CALL_ROUTER.matched_route(ctx)
  route.nil? ? "none" : "#{route.path_pattern} #{route.agent_tool} #{route.takes_agent?(ctx.agent_call)} #{ctx.route_params["id"]}"
end

test "a new call has recorded nothing" do
  call = Cybertrain::AgentCall.new(7, "articles_list")
  assert_equal 7, call.agent_user_id
  assert_equal "articles_list", call.agent_tool
  refute call.resumed?
  assert_equal :none, call.agent_outcome
  assert_equal 0, call.agent_retry_after
  assert_equal 0, call.agent_assigns.size
end

test "a marked route is taken, by any call and by its own tool's" do
  assert_equal 200, agent_call_send("GET", "/articles").response.status
  assert_equal 200, agent_call_send("GET", "/articles", "articles_list").response.status
  assert_equal "index,after", AGENT_CALL_RAN.join(",")
end

test "a route without a tool answers 404, and no later route is tried" do
  ctx = agent_call_send("GET", "/articles/own")
  assert_equal 404, ctx.response.status
  assert_equal "Not Found", ctx.response.body
  assert_equal "", AGENT_CALL_RAN.join(",")
  assert_equal :none, ctx.agent_call.agent_outcome
end

test "matched_route names the route a request would take, and runs nothing" do
  AGENT_CALL_RAN.clear
  assert_equal "/articles/:id articles_get true 5", agent_call_route("GET", "/articles/5")
  assert_equal "/articles articles_list true ", agent_call_route("HEAD", "/articles")
  # The first that matches, though an agent may not have it.
  assert_equal "/articles/own  false ", agent_call_route("GET", "/articles/own")
  assert_equal "none", agent_call_route("POST", "/articles/5")
  assert_equal "none", agent_call_route("GET", "/nowhere")
  assert_equal "", AGENT_CALL_RAN.join(",")
end

test "HEAD takes the GET route's tool, and a path no route has is a 404" do
  assert_equal 200, agent_call_send("HEAD", "/articles", "articles_list").response.status
  assert_equal "index,after", AGENT_CALL_RAN.join(",")
  assert_equal 404, agent_call_send("GET", "/nowhere").response.status
end

test "a .json path is the same call for an agent, whose formats are its Accept header's" do
  # The action has HTML alone: with the extension it would answer 406.
  assert_equal 406, agent_call_browse("GET", "/formats.json").response.status
  agent = agent_call_send("GET", "/formats.json", "formats")
  assert_equal 200, agent.response.status
  assert_equal "a page", agent.response.body
end

test "a route of another tool answers 404" do
  ctx = agent_call_send("GET", "/articles", "articles_get")
  assert_equal 404, ctx.response.status
  assert_equal "", AGENT_CALL_RAN.join(",")
  assert_equal :none, ctx.agent_call.agent_outcome
end

test "the controller knows the agent's user, and asking marks the call resumed" do
  ctx = agent_call_send("GET", "/whoami")
  assert_equal "true 7", ctx.response.body
  assert ctx.agent_call.resumed?
end

test "before callbacks that never asked for the user: 403, and the action does not run" do
  ctx = agent_call_send("GET", "/unhooked")
  assert_equal 403, ctx.response.status
  assert_equal "", ctx.response.body.to_s
  assert_equal :refused, ctx.agent_call.agent_outcome
  refute ctx.agent_call.resumed?
  assert_equal "", AGENT_CALL_RAN.join(",")
  assert_equal 0, ctx.agent_call.agent_assigns.size
end

test "a before callback that answers is :halted" do
  ctx = agent_call_send("GET", "/halted")
  assert_equal 404, ctx.response.status
  assert_equal :halted, ctx.agent_call.agent_outcome
  assert_equal "Stopped", ctx.agent_call.agent_assigns["title"]
  assert_equal "", AGENT_CALL_RAN.join(",")
  ctx = agent_call_send("GET", "/sent_away")
  assert_equal 302, ctx.response.status
  assert_equal :halted, ctx.agent_call.agent_outcome
end

test "a rate limit is :limited with the seconds, however it answers" do
  travel_to(Time.at(1_800_000_000)) do
    ["/plain", "/with_method", "/with_silent", "/with_redirect", "/with_rescued"].each do |path|
      first = agent_call_send("GET", path)
      assert_equal 200, first.response.status
      assert_equal :done, first.agent_call.agent_outcome
      assert_equal 0, first.agent_call.agent_retry_after
    end
  end
  travel_to(Time.at(1_800_000_020)) do
    expected = { "/plain" => 429, "/with_method" => 302, "/with_silent" => 429, "/with_redirect" => 303, "/with_rescued" => 429 }
    expected.each do |path, status|
      ctx = agent_call_send("GET", path)
      assert_equal status, ctx.response.status
      assert_equal :limited, ctx.agent_call.agent_outcome
      assert_equal 40, ctx.agent_call.agent_retry_after
      assert_equal 7, ctx.agent_call.agent_assigns["user_id"]
    end
  end
end

test "a with: method that raises what no rescue_from takes is :raised" do
  travel_to(Time.at(1_800_000_000)) do
    assert_equal 200, agent_call_send("GET", "/with_unhandled").response.status
    ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/with_unhandled", {}, ""))
    ctx.agent_call = Cybertrain::AgentCall.new(7, "")
    assert_raises("RuntimeError") { AGENT_CALL_ROUTER.call(ctx) }
    assert_equal :raised, ctx.agent_call.agent_outcome
    # A client fault: the framework's own 400, not a handler's answer.
    assert_equal 200, agent_call_send("GET", "/with_client_error").response.status
    ctx = agent_call_send("GET", "/with_client_error")
    assert_equal 400, ctx.response.status
    assert_equal :raised, ctx.agent_call.agent_outcome
  end
end

test "an after callback that raises is :raised, though the action has run" do
  ctx = agent_call_send("GET", "/broken_after")
  assert_equal 400, ctx.response.status
  assert_equal :raised, ctx.agent_call.agent_outcome
  # The last declared runs first, so note_after never does.
  assert_equal "broken_after", AGENT_CALL_RAN.join(",")
  assert_equal "Saved", ctx.agent_call.agent_assigns["title"]
end

# An action of the two controllers above, as an agent of user 7 calls it.
def agent_call_around(controller, action)
  AGENT_CALL_RAN.clear
  case action
  when :mended then controller.process(:mended) { |c| c.mended }
  when :gated then controller.process(:gated) { |c| c.index }
  when :halted then controller.process(:halted) { |c| c.index }
  when :mended_before then controller.process(:mended_before) { |c| c.index }
  when :late_raise then controller.process(:late_raise) { |c| c.index }
  else controller.process(:index) { |c| c.index }
  end
  AGENT_CALL_RAN.join(",")
end

def agent_call_context
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/around", {}, ""))
  ctx.agent_call = Cybertrain::AgentCall.new(7, "")
  ctx
end

test "an action inside an around callback runs once, its callbacks too, and is :done" do
  ctx = agent_call_context
  assert_equal "wrap+,index,after,wrap-", agent_call_around(AgentCallAroundController.new(ctx), :index)
  assert_equal :done, ctx.agent_call.agent_outcome
  assert_equal "Around", ctx.agent_call.agent_assigns["title"]
end

test "an around callback that answers instead of the action, or a halt inside one, is :halted" do
  ctx = agent_call_context
  assert_equal "wrap+,wrap-", agent_call_around(AgentCallAroundController.new(ctx), :gated)
  assert_equal "gate", ctx.response.body
  assert_equal :halted, ctx.agent_call.agent_outcome
  ctx = agent_call_context
  assert_equal "wrap+,wrap-", agent_call_around(AgentCallAroundController.new(ctx), :halted)
  assert_equal 404, ctx.response.status
  assert_equal :halted, ctx.agent_call.agent_outcome
end

test "an exception of the action that an around callback answers is :raised" do
  ctx = agent_call_context
  assert_equal "wrap+,mended,wrap-", agent_call_around(AgentCallAroundController.new(ctx), :mended)
  assert_equal "mended", ctx.response.body
  assert_equal :raised, ctx.agent_call.agent_outcome
  # A before callback's exception: the action never started.
  ctx = agent_call_context
  assert_equal "wrap+,wrap-", agent_call_around(AgentCallAroundController.new(ctx), :mended_before)
  assert_equal :halted, ctx.agent_call.agent_outcome
end

test "a refusal inside around callbacks: 403, no after callback, no assigns, whatever they do next" do
  ctx = agent_call_context
  assert_equal "wrap+,wrap-", agent_call_around(AgentCallAroundUnhookedController.new(ctx), :index)
  assert_equal 403, ctx.response.status
  assert_equal :refused, ctx.agent_call.agent_outcome
  assert_equal 0, ctx.agent_call.agent_assigns.size
  ctx = agent_call_context
  assert_equal "wrap+", agent_call_around(AgentCallAroundUnhookedController.new(ctx), :late_raise)
  assert_equal 400, ctx.response.status
  assert_equal :raised, ctx.agent_call.agent_outcome
  assert_equal 0, ctx.agent_call.agent_assigns.size
end

test "a rate limit reached inside an around callback is :limited, whatever that does next" do
  travel_to(Time.at(1_800_000_000)) do
    ctx = agent_call_context
    assert_equal "wrap+,index,after,wrap-", agent_call_around(AgentCallAroundLimitedController.new(ctx), :index)
    assert_equal :done, ctx.agent_call.agent_outcome
    ctx = agent_call_context
    assert_equal "wrap+,wrap-", agent_call_around(AgentCallAroundLimitedController.new(ctx), :index)
    assert_equal 429, ctx.response.status
    assert_equal :limited, ctx.agent_call.agent_outcome
    assert_equal 60, ctx.agent_call.agent_retry_after
    # The around callback raises after the refusal it saw, and a rescue_from
    # answers.
    agent_call_around(AgentCallAroundLimitedLateController.new(agent_call_context), :index)
    ctx = agent_call_context
    assert_equal "wrap+", agent_call_around(AgentCallAroundLimitedLateController.new(ctx), :late_raise)
    assert_equal 400, ctx.response.status
    assert_equal :limited, ctx.agent_call.agent_outcome
  end
end

test "a by: method that answers the request itself is :halted" do
  ctx = agent_call_send("GET", "/key_answers")
  assert_equal 403, ctx.response.status
  assert_equal :halted, ctx.agent_call.agent_outcome
  assert_equal 0, ctx.agent_call.agent_retry_after
end

test "an exception is :raised, whether rescue_from answers it or it goes on" do
  ctx = agent_call_send("GET", "/handled")
  assert_equal 400, ctx.response.status
  assert_equal "bad argument", ctx.response.body
  assert_equal :raised, ctx.agent_call.agent_outcome
  assert_equal "Half done", ctx.agent_call.agent_assigns["title"]

  ctx = agent_call_send("GET", "/broken_before")
  assert_equal :raised, ctx.agent_call.agent_outcome
  assert_equal 7, ctx.agent_call.agent_assigns["user_id"]
  assert_equal "", AGENT_CALL_RAN.join(",")

  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/unhandled", {}, ""))
  ctx.agent_call = Cybertrain::AgentCall.new(7, "")
  assert_raises("RuntimeError") { AGENT_CALL_ROUTER.call(ctx) }
  assert_equal :raised, ctx.agent_call.agent_outcome
  assert_equal "Half done", ctx.agent_call.agent_assigns["title"]
end

test "a finished action is :done and its instance variables are kept" do
  ctx = agent_call_send("POST", "/articles")
  assert_equal 302, ctx.response.status
  assert_equal :done, ctx.agent_call.agent_outcome
  assert_equal "Made", ctx.agent_call.agent_assigns["title"]
  assert_equal 7, ctx.agent_call.agent_assigns["user_id"]
  assert_equal "create,after", AGENT_CALL_RAN.join(",")
end

test "a template renders without its layout for an agent only" do
  Cybertrain::Views.layout_name = "layouts/wrap"
  agent = agent_call_send("GET", "/articles")
  named = agent_call_send("GET", "/articles/1")
  browser = agent_call_browse("GET", "/articles")
  Cybertrain::Views.layout_name = "layouts/application"
  assert_equal "<p>Index</p>", agent.response.body.strip
  assert_equal "<p>Hello</p>", named.response.body.strip
  assert browser.response.body.start_with?("<html class=\"wrap\">")
end

test "an application's own agent_request? does not take its layout away" do
  Cybertrain::Views.layout_name = "layouts/wrap"
  browser = agent_call_browse("GET", "/support")
  agent = agent_call_send("GET", "/support")
  Cybertrain::Views.layout_name = "layouts/application"
  assert browser.response.body.start_with?("<html class=\"wrap\">")
  assert_equal "<p>Index</p>", agent.response.body.strip
end

test "without an agent call, marked and unmarked routes behave as before" do
  ctx = agent_call_browse("GET", "/articles")
  assert ctx.agent_call.nil?
  assert_equal 200, ctx.response.status
  assert_equal "index,after", AGENT_CALL_RAN.join(",")
  assert_equal "own", agent_call_browse("GET", "/articles/own").response.body
  assert_equal "false 0", agent_call_browse("GET", "/whoami").response.body
  assert_equal "public", agent_call_browse("GET", "/unhooked").response.body
  assert_equal 404, agent_call_browse("GET", "/halted").response.status
  assert agent_call_browse("GET", "/articles/1").response.body.start_with?("<html class=\"wrap\">")
end

# Sends a request with an X-Agent header to the router as an agent's.
class AgentCallEntry < Cybertrain::Middleware
  def initialize(app, router, env)
    super(app)
    @router = router
    @env = env
  end

  def call(ctx)
    id = ctx.request.header("x-agent").to_s.to_i
    return super if id == 0

    inner = Cybertrain::Context.new(Cybertrain::Request.new(ctx.request.method, ctx.request.path, {}, ""))
    inner.agent_call = Cybertrain::AgentCall.new(id, "")
    @router.call(inner)
    ctx.response.status = inner.response.status
    ctx.response.body = inner.response.body
    ctx.response.set_header("X-Entry", "#{@env} #{inner.agent_call.agent_outcome}")
    ctx.response.performed!
    nil
  end
end

class AgentCallFeature < Cybertrain::Feature
  def feature_name
    "agent_call_test"
  end

  def feature_entry(app, router, config, name)
    AgentCallEntry.new(app, router, config.env)
  end

  def feature_route_problem(router, config)
    router.routes.any? { |route| route.agent_tool == "whoami" } && config.agent_path == "/whoami" ? "agent_path is taken" : ""
  end
end

test "a feature's entry has the router and sits outside the session and the CSRF check, inside the host check" do
  config = Cybertrain::Config.new
  config.env = "test"
  config.secret_key_base = "agent-call-secret"
  config.log_level = :none
  config.csrf = true
  config.static_files = false
  bare = Cybertrain::Application.new(router: agent_call_router, url_resolver: ->(name, args, options) { "/" }, config: config)
  # No CSRF token: the check refuses the request before the router.
  assert_equal 403, Cybertrain::Test::Client.new(bare).post("/articles", {}, { "x-agent" => "7" }).status

  Cybertrain::Features.register_feature(AgentCallFeature.new)
  app = Cybertrain::Application.new(router: agent_call_router, url_resolver: ->(name, args, options) { "/" }, config: config)
  client = Cybertrain::Test::Client.new(app)
  res = client.post("/articles", {}, { "x-agent" => "7" })
  assert_equal 302, res.status
  assert_equal "test done", res.header("X-Entry")
  assert_nil res.header("Set-Cookie")
  assert_equal 403, client.post("/articles", {}).status
  assert_equal "false 0", client.get("/whoami").body
  # Outside MethodOverride too: _method does not turn an agent's POST into
  # a DELETE.
  AGENT_CALL_RAN.clear
  assert_equal 404, client.post("/articles/1", { "_method" => "delete" }, { "x-agent" => "7" }).status
  assert_equal "", AGENT_CALL_RAN.join(",")

  # Inside the host check, which development has: a name that was pointed at
  # this machine from outside opens nothing to a program.
  local = Cybertrain::Config.new
  local.env = "development"
  local.secret_key_base = "agent-call-secret"
  local.log_level = :none
  local.static_files = false
  local.allowed_hosts = ["agent.example"]
  app = Cybertrain::Application.new(router: agent_call_router, url_resolver: ->(name, args, options) { "/" }, config: local)
  client = Cybertrain::Test::Client.new(app)
  assert_equal 403, client.post("/articles", {}, { "x-agent" => "7", "host" => "elsewhere.example" }).status
  assert_equal "", AGENT_CALL_RAN.join(",")
  assert_equal 302, client.post("/articles", {}, { "x-agent" => "7", "host" => "agent.example" }).status
  assert_equal "create,after", AGENT_CALL_RAN.join(",")
end

test "a feature sees the routes and the settings before the boot, and names what is wrong" do
  config = Cybertrain::Config.new
  assert_equal "", Cybertrain::Features.route_problem(AGENT_CALL_ROUTER, config)
  config.agent_path = "/whoami"
  assert_equal "agent_path is taken", Cybertrain::Features.route_problem(AGENT_CALL_ROUTER, config)
  assert_equal "", Cybertrain::Features.route_problem(Cybertrain::Router.new, config)
end

Cybertrain::Test.run!
