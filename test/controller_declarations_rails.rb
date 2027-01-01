require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/controller"
require "cybertrain/rails_names"
require "cybertrain/rate_limit"
require "cybertrain/model"
require "cybertrain/middleware/session_store"
require "cybertrain/middleware/csrf_protection"
require "cybertrain/middleware/error_pages"
require "cybertrain/router"

# The declarations of a Rails controller other than its callbacks: the names
# of ActionController, rescue_from's forms, protect_from_forgery, skips with
# an empty only:, rate_limit's scope:, and the statuses of exceptions nothing
# rescues. The case tables are written by hand here; gen's are tested in
# test/gen_callbacks.rb. CSRF is driven through the production order
# (SessionStore -> CsrfProtection -> Router).

# The log lines have the time in them.
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

Cybertrain::DB.connect(":memory:")

CDR_TRAIL = []

class CdrBase < ActionController::Base
  def view_assigns = {}

  def token
    session[:seen] = "yes"
    flash[:notice] = "hello"
    cookies[:theme] = "dark"
    render plain: session.csrf_token!
  end

  def show
    render plain: "seen=#{session[:seen]} notice=#{flash[:notice]} theme=#{cookies[:theme]}"
  end

  def write
    before = "seen=#{session[:seen]} notice=#{flash[:notice]} theme=#{cookies[:theme]}"
    session[:seen] = "changed"
    cookies[:theme] = "light"
    render plain: before
  end

  def ping = render(plain: "pong")
end

# --- forgery ---------------------------------------------------------------

class CdrStrictController < CdrBase
  protect_from_forgery with: :exception
end

class CdrNullController < CdrBase
  protect_from_forgery with: :null_session
end

# Without with:, the parent's way.
class CdrNullKidController < CdrNullController
  protect_from_forgery only: :write
end

class CdrResetController < CdrBase
  protect_from_forgery with: :reset_session
end

# Without a condition the check stays first wherever its line is written.
class CdrOrderedController < CdrBase
  before_action { |_c| CDR_TRAIL << "first" }
  protect_from_forgery with: :exception
  before_action { |_c| CDR_TRAIL << "second" }
end

class CdrEarlierController < CdrOrderedController
  prepend_before_action { |_c| CDR_TRAIL << "earlier" }
end

# The order `cybertrain generate authentication` makes: the concern's
# callback reads the session, and the protection is declared below the
# include.
class CdrSignedController < CdrBase
  before_action :resume_session

  def who = render(plain: "cur=#{@cur} session=#{session[:seen]}")

  def run_callback(name)
    case name
    when :resume_session then resume_session
    else super
    end
  end

  private

  def resume_session
    @cur = session[:seen]
    CDR_TRAIL << "resumed #{@cur}"
  end
end

class CdrSignedNullController < CdrSignedController
  protect_from_forgery with: :null_session
end

class CdrSignedResetController < CdrSignedController
  protect_from_forgery with: :reset_session, only: :who
end

class CdrSignedNullKidController < CdrSignedNullController
  before_action { |_c| CDR_TRAIL << "kid" }
  before_action :verify_authenticity_token
end

class CdrSignedSkippedController < CdrSignedController
  skip_forgery_protection
end

class CdrSignedAgainController < CdrSignedSkippedController
  protect_from_forgery with: :null_session
end

# An application's method of the check's name is not run in its place.
class CdrStandInController < CdrBase
  skip_forgery_protection only: :show

  private

  def verify_authenticity_token = nil
end

class CdrConditionController < CdrBase
  protect_from_forgery with: :exception, unless: :api_key?

  def callback_condition?(name)
    case name
    when :api_key? then api_key?
    else super
    end
  end

  private

  def api_key? = request.header("x-key") == "sesame"
end

# Conditions that read what a callback above the line sets.
class CdrUserController < CdrBase
  before_action :load_user

  def run_callback(name)
    case name
    when :load_user then load_user
    else super
    end
  end

  def callback_condition?(name)
    case name
    when :cookie_user? then cookie_user?
    when :token_user? then token_user?
    else super
    end
  end

  def who = render(plain: "user=#{@user}")

  private

  def load_user
    @user = session[:seen]
    @token = request.header("x-key")
    CDR_TRAIL << "loaded #{@user}"
  end

  def cookie_user? = !@user.nil?
  def token_user? = @token == "sesame"
end

class CdrPlacedIfController < CdrUserController
  protect_from_forgery with: :exception, if: :cookie_user?
  before_action { |_c| CDR_TRAIL << "below" }
end

class CdrPlacedUnlessController < CdrUserController
  protect_from_forgery with: :exception, unless: :token_user?
end

class CdrPlacedNameController < CdrUserController
  before_action :verify_authenticity_token, if: :cookie_user?
end

# With prepend: true the condition is asked first, before @token is set.
class CdrPrependedController < CdrUserController
  protect_from_forgery with: :null_session, unless: :token_user?, prepend: true
end

# An empty condition is none.
class CdrNilConditionController < CdrUserController
  protect_from_forgery with: :null_session, if: nil, unless: []
end

class CdrUserStrictController < CdrUserController
  protect_from_forgery with: :exception
end

class CdrStrictThenIfController < CdrUserStrictController
  protect_from_forgery if: :cookie_user?
end

class CdrIfThenStrictController < CdrPlacedIfController
  protect_from_forgery with: :exception
end

# A skip's condition is asked where the check runs.
class CdrPlacedSkipController < CdrPlacedIfController
  skip_forgery_protection if: :token_user?
end

class CdrFirstSkipController < CdrUserStrictController
  skip_forgery_protection if: :token_user?
end

class CdrSkipIfController < CdrBase
  skip_forgery_protection if: :api_key?

  def callback_condition?(name)
    case name
    when :api_key? then api_key?
    else super
    end
  end

  private

  def api_key? = request.header("x-key") == "sesame"
end

class CdrSkipNameController < CdrBase
  skip_before_action :verify_authenticity_token, only: %i[write]
end

# A skip whose list turned out empty skips nothing.
class CdrSkipNoneController < CdrBase
  skip_before_action :verify_authenticity_token, only: []
end

class CdrSkipNone2Controller < CdrBase
  skip_forgery_protection only: []
end

# Declared again below a skip.
class CdrAgainController < CdrSkipNameController
  protect_from_forgery with: :exception
end

class CdrRescuedController < CdrBase
  rescue_from ActionController::InvalidAuthenticityToken do |c, e|
    c.render plain: "stale form: #{e.message}", status: :unprocessable_content
  end
end

# A handler of StandardError is not asked for what was never an exception.
class CdrStandardController < CdrBase
  rescue_from(StandardError) { |c, e| c.render plain: "standard #{e.class.name}", status: 500 }
end

class CdrApiController < ActionController::API
  def view_assigns = {}
  def write = render(plain: "api wrote")
end

class CdrApiCheckedController < CdrApiController
  protect_from_forgery with: :exception
end

CDR_ROUTER = Cybertrain::Router.new

def cdr_draw(path, &handler)
  CDR_ROUTER.add_action("GET", path, &handler)
  CDR_ROUTER.add_action("POST", path, &handler)
end

cdr_draw("/token") { |ctx| CdrStrictController.new(ctx).process(:token) { |c| c.token } }
cdr_draw("/show") { |ctx| CdrStrictController.new(ctx).process(:show) { |c| c.show } }
cdr_draw("/strict") { |ctx| CdrStrictController.new(ctx).process(:write) { |c| c.write } }
cdr_draw("/null") { |ctx| CdrNullController.new(ctx).process(:write) { |c| c.write } }
cdr_draw("/null_kid") { |ctx| CdrNullKidController.new(ctx).process(:write) { |c| c.write } }
cdr_draw("/null_kid_ping") { |ctx| CdrNullKidController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/reset") { |ctx| CdrResetController.new(ctx).process(:show) { |c| c.show } }
cdr_draw("/ordered") { |ctx| CdrOrderedController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/earlier") { |ctx| CdrEarlierController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/signed_null") { |ctx| CdrSignedNullController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/signed_reset") { |ctx| CdrSignedResetController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/signed_null_kid") { |ctx| CdrSignedNullKidController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/signed_again") { |ctx| CdrSignedAgainController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/stand_in") { |ctx| CdrStandInController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/condition") { |ctx| CdrConditionController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/placed_if") { |ctx| CdrPlacedIfController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/placed_unless") { |ctx| CdrPlacedUnlessController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/placed_name") { |ctx| CdrPlacedNameController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/prepended") { |ctx| CdrPrependedController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/nil_condition") { |ctx| CdrNilConditionController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/strict_then_if") { |ctx| CdrStrictThenIfController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/if_then_strict") { |ctx| CdrIfThenStrictController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/placed_skip") { |ctx| CdrPlacedSkipController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/first_skip") { |ctx| CdrFirstSkipController.new(ctx).process(:who) { |c| c.who } }
cdr_draw("/skip_if") { |ctx| CdrSkipIfController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/skip_name") { |ctx| CdrSkipNameController.new(ctx).process(:write) { |c| c.write } }
cdr_draw("/skip_name_ping") { |ctx| CdrSkipNameController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/skip_none") { |ctx| CdrSkipNoneController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/skip_none2") { |ctx| CdrSkipNone2Controller.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/again") { |ctx| CdrAgainController.new(ctx).process(:write) { |c| c.write } }
cdr_draw("/rescued") { |ctx| CdrRescuedController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/standard") { |ctx| CdrStandardController.new(ctx).process(:ping) { |c| c.ping } }
cdr_draw("/api") { |ctx| CdrApiController.new(ctx).process(:write) { |c| c.write } }
cdr_draw("/api_checked") { |ctx| CdrApiCheckedController.new(ctx).process(:write) { |c| c.write } }

CDR_APP = Cybertrain::SessionStore.new(Cybertrain::CsrfProtection.new(CDR_ROUTER), secret: "declarations-secret")

def cdr_client
  client = Cybertrain::Test::Client.new(CDR_APP)
  client.get("/token")
  client
end

def cdr_post(path, headers = {})
  res = cdr_client.post(path, {}, headers)
  "#{res.status} #{res.body}"
end

REJECTED = "403 Invalid authenticity token"

test "ActionController::Base and ::API are controllers of their own" do
  assert_equal "Cybertrain::Controller", ActionController::Base.superclass.name
  assert_equal "Cybertrain::Controller", ActionController::API.superclass.name
  assert_equal ["CdrStrictController", "CdrBase", "ActionController::Base", "Cybertrain::Controller"],
               Cybertrain::Controller.lineage(CdrStrictController)
end

test "protect_from_forgery with: :exception is the protection every controller has" do
  assert_equal REJECTED, cdr_post("/strict")
  client = Cybertrain::Test::Client.new(CDR_APP)
  token = client.get("/token").body
  assert_equal 200, client.post("/strict", { "authenticity_token" => token }).status
end

test "with: :null_session runs the action without the visitor's session, flash and cookies" do
  client = cdr_client
  res = client.post("/null", {})
  assert_equal "seen= notice= theme=", res.body
  assert_equal [], res.cookies
  # Nothing was written back: the visitor's own are as they were.
  assert_equal "seen=yes notice=hello theme=dark", client.get("/show").body
end

test "without with: the parent's way stays, and only: leaves the other actions unchecked" do
  assert_equal "200 seen= notice= theme=", cdr_post("/null_kid")
  assert_equal "200 pong", cdr_post("/null_kid_ping")
end

test "with: :reset_session empties the visitor's session" do
  client = cdr_client
  assert_equal "seen= notice= theme=dark", client.post("/reset", {}).body
  assert_equal "seen= notice= theme=dark", client.get("/show").body
end

test "the check stays first in the chain; a later prepend_before_action goes before it" do
  CDR_TRAIL.clear
  assert_equal REJECTED, cdr_post("/ordered")
  assert_equal [], CDR_TRAIL
  assert_equal REJECTED, cdr_post("/earlier")
  assert_equal ["earlier"], CDR_TRAIL
end

test "no callback above protect_from_forgery sees the visitor's session of a failed request" do
  %w[/signed_null /signed_reset /signed_null_kid /signed_again].each do |path|
    CDR_TRAIL.clear
    assert_equal "200 cur= session=", cdr_post(path)
    assert_equal "resumed ", CDR_TRAIL[0]
  end
end

test "an application's verify_authenticity_token does not stand in for the check" do
  assert_equal REJECTED, cdr_post("/stand_in")
end

test "the conditions of protect_from_forgery and of a skip decide per request" do
  assert_equal REJECTED, cdr_post("/condition")
  assert_equal "200 pong", cdr_post("/condition", { "x-key" => "sesame" })
  assert_equal REJECTED, cdr_post("/skip_if")
  assert_equal "200 pong", cdr_post("/skip_if", { "x-key" => "sesame" })
end

# cdr_post, and the callbacks that ran.
def cdr_trail(path, headers = {})
  CDR_TRAIL.clear
  answer = cdr_post(path, headers)
  "#{answer} | #{CDR_TRAIL.join(", ")}"
end

test "a condition is asked at the line's place, and reads what a callback above it sets" do
  assert_equal "#{REJECTED} | loaded yes", cdr_trail("/placed_if")
  assert_equal "#{REJECTED} | loaded yes", cdr_trail("/placed_unless")
  assert_equal "200 user=yes | loaded yes", cdr_trail("/placed_unless", { "x-key" => "sesame" })
  assert_equal "#{REJECTED} | loaded yes", cdr_trail("/placed_name")
  # A visitor without a session is no cookie_user?.
  CDR_TRAIL.clear
  assert_equal "user=", Cybertrain::Test::Client.new(CDR_APP).post("/placed_if", {}).body
  assert_equal ["loaded ", "below"], CDR_TRAIL
end

test "a check with prepend: true, or with an empty condition, runs first" do
  assert_equal "200 user= | loaded ", cdr_trail("/prepended")
  assert_equal "200 user= | loaded ", cdr_trail("/prepended", { "x-key" => "sesame" })
  assert_equal "200 user= | loaded ", cdr_trail("/nil_condition")
end

test "the last line gives the check its place: a child's condition, or a child's line without one" do
  assert_equal "#{REJECTED} | loaded yes", cdr_trail("/strict_then_if")
  assert_equal "#{REJECTED} | ", cdr_trail("/if_then_strict")
end

test "the condition of a skip is asked where the check runs" do
  assert_equal "#{REJECTED} | loaded yes", cdr_trail("/placed_skip")
  assert_equal "200 user=yes | loaded yes, below", cdr_trail("/placed_skip", { "x-key" => "sesame" })
  assert_equal "#{REJECTED} | ", cdr_trail("/first_skip", { "x-key" => "sesame" })
end

test "skip_before_action :verify_authenticity_token is skip_forgery_protection" do
  assert_equal "200 seen=yes notice=hello theme=dark", cdr_post("/skip_name")
  assert_equal REJECTED, cdr_post("/skip_name_ping")
  assert_equal REJECTED, cdr_post("/again")
end

test "a skip with an empty only: skips nothing" do
  assert_equal REJECTED, cdr_post("/skip_none")
  assert_equal REJECTED, cdr_post("/skip_none2")
end

test "a rescue_from of InvalidAuthenticityToken answers; one of StandardError is not asked" do
  assert_equal "422 stale form: Can't verify CSRF token authenticity.", cdr_post("/rescued")
  assert_equal REJECTED, cdr_post("/standard")
end

test "ActionController::API has no check unless it declares one" do
  assert_equal "200 api wrote", cdr_post("/api")
  assert_equal REJECTED, cdr_post("/api_checked")
end

test "protect_from_forgery refuses what it cannot honour" do
  e = assert_raises("ArgumentError") { CdrBase.protect_from_forgery(with: :nothing) }
  assert_equal "protect_from_forgery with: takes :exception, :null_session or :reset_session (got :nothing)", e
  e = assert_raises("ArgumentError") { CdrBase.protect_from_forgery(store: :cookie) }
  assert_equal "protect_from_forgery store: takes :session, where the token is kept (got :cookie)", e
end

# --- skips with an empty list ------------------------------------------------

class CdrGuardedController < ActionController::Base
  before_action :require_authentication

  def view_assigns = {}
  def index = render(plain: "index")

  def run_callback(name)
    case name
    when :require_authentication then require_authentication
    else super
    end
  end

  private

  def require_authentication = head(:unauthorized)
end

class CdrEmptySkipController < CdrGuardedController
  skip_before_action :require_authentication, only: []
end

class CdrEmptyOpenController < CdrGuardedController
  allow_unauthenticated_access only: []
end

class CdrNilOpenController < CdrGuardedController
  allow_unauthenticated_access only: nil, except: []
end

# An empty list is no limit on a callback, which may protect something.
class CdrEmptyOnlyController < CdrGuardedController
  before_action :require_authentication, only: []
end

def cdr_context(path = "/x", headers = {})
  Cybertrain::Context.new(Cybertrain::Request.new("GET", path, headers, "", ""))
end

def cdr_status(controller) = controller.response.status

test "allow_unauthenticated_access only: [] opens no action, nil all of them" do
  c = CdrEmptySkipController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal 401, cdr_status(c)
  c = CdrEmptyOpenController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal 401, cdr_status(c)
  c = CdrNilOpenController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal 200, cdr_status(c)
end

test "before_action only: [] runs for every action" do
  c = CdrEmptyOnlyController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal 401, cdr_status(c)
end

# --- rescue_from ---------------------------------------------------------------

class CdrTeapot < StandardError; end
class CdrKettle < StandardError; end

class CdrRescuesController < ActionController::Base
  class Gone < StandardError; end

  rescue_from CdrTeapot, CdrKettle, with: :pot
  rescue_from "Gone", "::CdrNever", with: :gone
  rescue_from "ActionController::ParameterMissing", with: :missing
  rescue_from "Cybertrain::QueryMalformed" do |c, _e|
    c.render plain: "query", status: :bad_request
  end

  def view_assigns = {}
  def teapot = raise(CdrTeapot, "tea")
  def kettle = raise(CdrKettle, "water")
  def gone_action = raise(Gone, "bye")
  def missing_action = params.require(:post)
  def query = raise(Cybertrain::QueryMalformed, "odd")

  def run_callback(name)
    case name
    when :pot then pot(rescued_exception)
    when :gone then gone
    when :missing then missing
    else super
    end
  end

  private

  def pot(error) = render(plain: "pot #{error.message}", status: 418)
  def gone = render(plain: "gone", status: :gone)
  def missing = render(plain: "missing", status: :bad_request)
end

def cdr_answer(controller) = "#{controller.response.status} #{controller.response.body}"

test "rescue_from takes several classes, and names as Strings" do
  c = CdrRescuesController.new(cdr_context)
  c.process(:teapot) { |x| x.teapot }
  assert_equal "418 pot tea", cdr_answer(c)
  c = CdrRescuesController.new(cdr_context)
  c.process(:kettle) { |x| x.kettle }
  assert_equal "418 pot water", cdr_answer(c)
  c = CdrRescuesController.new(cdr_context)
  c.process(:gone_action) { |x| x.gone_action }
  assert_equal "410 gone", cdr_answer(c)
  c = CdrRescuesController.new(cdr_context)
  c.process(:missing_action) { |x| x.missing_action }
  assert_equal "400 missing", cdr_answer(c)
  c = CdrRescuesController.new(cdr_context)
  c.process(:query) { |x| x.query }
  assert_equal "400 query", cdr_answer(c)
end

# A String names a class of the running controller, or of a parent of its.
class CdrNamesController < ActionController::Base
  class Spent < StandardError; end

  rescue_from("Lost", "Spent") { |c, e| c.render plain: "#{e.class.name}: #{e.message}", status: 410 }

  def view_assigns = {}
end

class CdrNamesKidController < CdrNamesController
  class Lost < StandardError; end

  rescue_from("::Spent") { |c, _e| c.render plain: "top level only", status: 410 }

  def lost = raise(Lost, "map")
  def spent = raise(CdrNamesController::Spent, "coin")
end

test "a String of rescue_from is looked up in the running controller and its parents" do
  c = CdrNamesKidController.new(cdr_context)
  c.process(:lost) { |x| x.lost }
  assert_equal "410 CdrNamesKidController::Lost: map", cdr_answer(c)
  c = CdrNamesKidController.new(cdr_context)
  c.process(:spent) { |x| x.spent }
  assert_equal "410 CdrNamesController::Spent: coin", cdr_answer(c)
end

test "rescue_from refuses a line without a handler, and what is no class" do
  e = assert_raises("ArgumentError") { CdrRescuesController.rescue_from(CdrTeapot) }
  assert_equal "Need a handler. Pass the with: keyword argument or provide a block.", e
  e = assert_raises("ArgumentError") { CdrRescuesController.rescue_from(:teapot, with: :pot) }
  assert_equal ":teapot must be an Exception class or a String referencing an Exception class", e
end

# --- statuses of what nothing rescues ---------------------------------------------

class CdrRaisesController < ActionController::Base
  def view_assigns = {}
  def record = raise(Cybertrain::RecordNotFound, "Couldn't find Post with id=9")
  def route = raise(ActionController::RoutingError, "Not Found")
  def format = raise(ActionController::UnknownFormat, "no")
  def token = raise(ActionController::InvalidAuthenticityToken, "no")
  def many = raise(ActionController::TooManyRequests, "no")
  def bad = raise(ActionController::BadRequest, "odd input")
  def missing = params.require(:post)
  def other = raise(CdrTeapot, "tea")
  def invalid = raise(Cybertrain::RecordInvalid, "Validation failed: Title can't be blank")
  def unsaved = raise(Cybertrain::RecordNotSaved, "Failed to save the record")
  def stale = raise(Cybertrain::StaleObjectError.new(Cybertrain::Model.new, "update"))

  def redirected
    redirect_to "/elsewhere"
    raise Cybertrain::RecordNotFound, "late"
  end
end

class CdrFindsController < CdrRaisesController
  rescue_from(Cybertrain::RecordNotFound) { |c, e| c.render plain: "own: #{e.message}", status: 404 }
  rescue_from(ActionController::ParameterMissing) { |c, e| c.render plain: "no #{e.param}", status: 400 }
end

def cdr_raise(action, &body)
  c = CdrRaisesController.new(cdr_context)
  c.process(action, &body)
  "#{c.response.status} #{c.response.header("Content-Type")} #{c.response.body}"
end

test "an exception with a status of its own answers it when nothing rescues it" do
  assert_equal "404 text/plain; charset=utf-8 Not Found", cdr_raise(:record) { |x| x.record }
  assert_equal "404 text/plain; charset=utf-8 Not Found", cdr_raise(:route) { |x| x.route }
  assert_equal "406 text/plain; charset=utf-8 Not Acceptable", cdr_raise(:format) { |x| x.format }
  assert_equal "403 text/plain; charset=utf-8 Forbidden", cdr_raise(:token) { |x| x.token }
  assert_equal "429 text/plain; charset=utf-8 Too Many Requests", cdr_raise(:many) { |x| x.many }
  assert_equal "400 text/plain; charset=utf-8 odd input", cdr_raise(:bad) { |x| x.bad }
  assert_equal "422 text/plain; charset=utf-8 Unprocessable Content", cdr_raise(:invalid) { |x| x.invalid }
  assert_equal "422 text/plain; charset=utf-8 Unprocessable Content", cdr_raise(:unsaved) { |x| x.unsaved }
  assert_equal "409 text/plain; charset=utf-8 Conflict", cdr_raise(:stale) { |x| x.stale }
  assert cdr_raise(:missing) { |x| x.missing }.start_with?("400 ")
  assert_raises("CdrTeapot") { cdr_raise(:other) { |x| x.other } }
end

test "the 404 drops a redirect written before it, and a rescue_from still comes first" do
  c = CdrRaisesController.new(cdr_context)
  c.process(:redirected) { |x| x.redirected }
  assert_equal "404 Not Found", cdr_answer(c)
  assert_nil c.response.header("Location")
  c = CdrFindsController.new(cdr_context)
  c.process(:record) { |x| x.record }
  assert_equal "404 own: Couldn't find Post with id=9", cdr_answer(c)
  c = CdrFindsController.new(cdr_context)
  c.process(:missing) { |x| x.missing }
  assert_equal "400 no post", cdr_answer(c)
end

class CdrReraisesController < CdrRaisesController
  rescue_from(Cybertrain::RecordNotFound) { |_c, e| raise e }
  rescue_from CdrTeapot, with: :not_found
  rescue_from(ActionController::TooManyRequests) { |_c, _e| raise ActionController::BadRequest, "said" }
  rescue_from(ActionController::UnknownFormat) { |_c, _e| raise CdrKettle, "boils" }

  def run_callback(name)
    case name
    when :not_found then not_found
    else super
    end
  end

  private

  def not_found = raise(ActionController::RoutingError, "Not here: 9")
end

test "what a rescue handler raises has its status too, and its message stays out of the body" do
  c = CdrReraisesController.new(cdr_context)
  c.process(:record) { |x| x.record }
  assert_equal "404 Not Found", cdr_answer(c)
  c = CdrReraisesController.new(cdr_context)
  c.process(:other) { |x| x.other }
  assert_equal "404 Not Found", cdr_answer(c)
  c = CdrReraisesController.new(cdr_context)
  c.process(:many) { |x| x.many }
  assert_equal "400 said", cdr_answer(c)
  assert_raises("CdrKettle") do
    c = CdrReraisesController.new(cdr_context)
    c.process(:format) { |x| x.format }
  end
end

test "the 404 is logged as a client's error" do
  out = StringIO.new
  before = Cybertrain.logger
  Cybertrain.logger = Cybertrain::Logger.new(out)
  cdr_raise(:record) { |x| x.record }
  Cybertrain.logger = before
  assert_includes out.string, "rejected request (404 Not Found): Couldn't find Post with id=9"
end

# --- UnknownFormat ---------------------------------------------------------------

class CdrFormatsController < ActionController::Base
  rescue_from(ActionController::UnknownFormat) { |c, _e| c.render plain: "no such format", status: 406 }

  def view_assigns = {}

  def index
    respond_to { |format| format.json { render json: {} } }
  end
end

test "a format nothing answers goes to a rescue_from of UnknownFormat" do
  c = CdrFormatsController.new(cdr_context("/x", { "accept" => "text/csv" }))
  c.process(:index) { |x| x.index }
  assert_equal "406 no such format", cdr_answer(c)
end

# --- rate_limit -------------------------------------------------------------------

class CdrLimitedController < ActionController::Base
  rate_limit to: 1, within: 60, store: :memory, name: nil
  rescue_from(ActionController::TooManyRequests) { |c, e| c.render plain: "slow down: #{e.message}", status: 429 }

  def view_assigns = {}
  def index = render(plain: "ok")
end

class CdrScopedController < ActionController::Base
  rate_limit to: 5, within: 60, scope: "searches"
  rate_limit to: 9, within: 60, scope: :searches, name: :long
end

test "a reached limit goes to a rescue_from of TooManyRequests" do
  c = CdrLimitedController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal "200 ok", cdr_answer(c)
  c = CdrLimitedController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal "429 slow down: Rate limit exceeded", cdr_answer(c)
  refute c.response.header("Retry-After").nil?
end

test "rate_limit keeps scope: and name:, and refuses what it cannot honour" do
  limits = Cybertrain::RateLimit.all.select { |l| l.limit_scope == "searches" }
  assert_equal ["searches ", "searches long"], limits.map { |l| "#{l.limit_scope} #{l.limit_name}" }
  e = assert_raises("ArgumentError") { CdrScopedController.rate_limit(to: 1, within: 1, scope: "searches") }
  assert_includes e, "is already taken in CdrScopedController"
  e = assert_raises("ArgumentError") { CdrScopedController.rate_limit(to: 1, within: 1, scope: "a:b") }
  assert_equal "rate_limit scope: may not contain \":\" (got \"a:b\")", e
  e = assert_raises("ArgumentError") { CdrScopedController.rate_limit(to: 1, within: 1, scope: "a", store: :memory) }
  assert_includes e, "needs store: :cache"
end

# A scope: that reads like a controller's path is not that controller's.
class CdrPathController < ActionController::Base
  rate_limit to: 1, within: 60
  rate_limit to: 1, within: 60, scope: "cdr_path"

  def view_assigns = {}
  def index = render(plain: "ok")
end

test "an explicit scope: counts apart from the controller of that path" do
  c = CdrPathController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal "200 ok", cdr_answer(c)
  c = CdrPathController.new(cdr_context)
  c.process(:index) { |x| x.index }
  assert_equal 429, cdr_status(c)
end

# --- allow_browser ----------------------------------------------------------------

class CdrBrowsersController < ActionController::Base
  allow_browser versions: :modern, if: :enforced?

  def view_assigns = {}
  def index = render(plain: "ok")

  def callback_condition?(name)
    case name
    when :enforced? then enforced?
    else super
    end
  end

  private

  def enforced? = request.header("x-enforce") == "1"
end

CDR_OLD = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/80.0.0.0 Safari/537.36"

test "allow_browser takes if:" do
  c = CdrBrowsersController.new(cdr_context("/x", { "user-agent" => CDR_OLD }))
  c.process(:index) { |x| x.index }
  assert_equal 200, cdr_status(c)
  c = CdrBrowsersController.new(cdr_context("/x", { "user-agent" => CDR_OLD, "x-enforce" => "1" }))
  c.process(:index) { |x| x.index }
  assert_equal 406, cdr_status(c)
end

# --- helper, wrap_parameters, Rails -------------------------------------------------

module CdrHelper
end

class CdrPlainController < ActionController::Base
  helper :all
  helper CdrHelper, :cdr
  wrap_parameters false
end

test "helper and wrap_parameters false are declarations; the rest is refused" do
  assert_nil CdrPlainController.helper("cdr")
  e = assert_raises("ArgumentError") { CdrPlainController.helper { 1 } }
  assert_includes e, "helper takes no block"
  e = assert_raises("ArgumentError") { CdrPlainController.wrap_parameters(:post) }
  assert_includes e, "wrap_parameters takes false"
end

class CdrLoggingController < ActionController::Base
  def view_assigns = {}

  def index
    logger.info("from the action")
    render plain: "logged"
  end
end

test "logger is Cybertrain.logger, in an action and in the class" do
  out = StringIO.new
  before = Cybertrain.logger
  Cybertrain.logger = Cybertrain::Logger.new(out)
  c = CdrLoggingController.new(cdr_context)
  c.process(:index) { |x| x.index }
  CdrLoggingController.logger.info("from the class")
  Cybertrain.logger = before
  assert_equal "200 logged", cdr_answer(c)
  assert_includes out.string, "from the action"
  assert_includes out.string, "from the class"
end

test "Rails.env and Rails.logger are CyberTrain's" do
  assert_equal Cybertrain.env, Rails.env
  refute Rails.env.production?
  assert_equal Cybertrain.logger.object_id, Rails.logger.object_id
  refute Rails.logger.debug?
  Rails.logger.info { "counted" }
end

Cybertrain::Test.run!
