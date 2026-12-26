require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"

# The callback declarations as Rails spells them, and the chain they make:
# the nesting of before, after and around callbacks, declarations that
# repeat a name, conditions and skips. Every expected trail is what
# ActionPack 8.1 answers for the same classes, but for the tests that say
# so. The run_callback, run_around and callback_condition? tables are what
# gen/controllers.rb is to emit.
#
# cybertrain/controller pulls in cybertrain/model and the SQLite FFI
# bindings, so the snapshot comes from the compiled binary, never `spin test
# --regen` (spikes/NOTES.md rule 23).

# What ran, in order; cleared by each dispatch.
CBR_TRAIL = []

class CbrBoom < StandardError
end

class CbrBaseController < Cybertrain::Controller
  rescue_from(CbrBoom) do |c, e|
    CBR_TRAIL << "rescue #{e.message}"
    c.render plain: "rescued"
  end

  def index
    CBR_TRAIL << "index"
    raise CbrBoom, "index" if asked?("boom")

    render plain: "index"
  end

  def show
    CBR_TRAIL << "show"
    render plain: "show"
  end

  def edit
    CBR_TRAIL << "edit"
    render plain: "edit"
  end

  # Whether the request's x-ask header has this word.
  def asked?(word) = request.header("x-ask").to_s.split(" ").include?(word)

  def b1 = CBR_TRAIL << "b1"
  def b2 = CBR_TRAIL << "b2"
  def b3 = CBR_TRAIL << "b3"
  def a1 = CBR_TRAIL << "a1"
  def a2 = CBR_TRAIL << "a2"
  def a3 = CBR_TRAIL << "a3"

  def stop
    CBR_TRAIL << "stop"
    render plain: "stopped" if asked?("stop")
  end

  def w1
    CBR_TRAIL << "w1+"
    yield
    CBR_TRAIL << "w1-"
  end

  def w2
    CBR_TRAIL << "w2+"
    yield
  ensure
    CBR_TRAIL << "w2-"
  end

  # Hands its block on, as `I18n.with_locale(locale, &block)` does.
  def w3(&block)
    CBR_TRAIL << "w3+"
    w3_inner(3, &block)
    CBR_TRAIL << "w3-"
  end

  def w3_inner(_count, &block)
    block.call
  end

  def shut
    CBR_TRAIL << "shut"
    render plain: "shut"
  end

  def swallow
    yield
  rescue CbrBoom => e
    CBR_TRAIL << "swallow #{e.message}"
    render plain: "swallowed"
  end

  def yes? = asked?("yes")
  def other? = asked?("other")
  # Truthy or nil, not true or false.
  def word = asked?("word") ? "word" : nil

  def run_callback(name)
    case name
    when :b1 then b1
    when :b2 then b2
    when :b3 then b3
    when :a1 then a1
    when :a2 then a2
    when :a3 then a3
    when :stop then stop
    else super
    end
  end

  def run_around(name, &block)
    case name
    when :w1 then w1(&block)
    when :w2 then w2(&block)
    when :w3 then w3(&block)
    when :shut then shut
    when :swallow then swallow(&block)
    else super
    end
  end

  def callback_condition?(name)
    case name
    when :yes? then !!yes?
    when :other? then !!other?
    when :word then !!word
    else super
    end
  end
end

# --- the order -------------------------------------------------------------------

class CbrOrderController < CbrBaseController
  before_action :b1, :b2
  after_action :a1
  around_action :w1
  after_action :a2, :a3
  before_action :stop
  around_action :w2, :w3
  before_action :b3
end

class CbrShutController < CbrBaseController
  after_action :a1
  around_action :w1
  after_action :a2
  around_action :shut
  before_action :b1
  after_action :a3
end

class CbrSwallowController < CbrBaseController
  after_action :a1
  around_action :swallow
  after_action :a2
end

class CbrBlocksController < CbrBaseController
  before_action(:b1) { |c| c.b2 }
  around_action do |controller, action|
    controller.b3
    action.call
    controller.a3
  end
  after_action(only: :index) { |c| c.a1 }
  after_action(only: :index) { |c| c.a2 }
end

# --- names declared twice, prepend -------------------------------------------------

class CbrTwiceController < CbrBaseController
  before_action :b1, only: :show
  before_action :b2
  after_action :b1
  before_action :b1, only: :index
end

class CbrChildController < CbrTwiceController
  before_action :b3
  before_action :b2, only: [:show]
  after_action :b1, only: :show
end

class CbrPrependController < CbrBaseController
  before_action :b1
  around_action :w1
  prepend_before_action :b2, :b3
  append_before_action :stop
  prepend_around_action :w2
  append_around_action :w3
  after_action :a1
  prepend_after_action :a2
  append_after_action :a3
end

class CbrPrependChildController < CbrPrependController
  before_action :b1, prepend: true
end

# --- conditions ------------------------------------------------------------------

class CbrConditionsController < CbrBaseController
  before_action :b1, if: :yes?
  before_action :b2, unless: :yes?
  before_action :b3, if: [:yes?, :word], only: :index
  after_action :a1, if: :yes?, unless: [:other?, :word]
  around_action :w1, if: :yes?
  after_action :a2, if: nil, unless: []
end

class CbrListsController < CbrBaseController
  before_action :b1, only: :show
  before_action :b2, only: "index"
  before_action :b3, except: %w[index show]
  after_action :a1, only: %i[index show], except: :show
  after_action :a2, only: [:nowhere]
end

# --- skips -----------------------------------------------------------------------

class CbrSkipBaseController < CbrBaseController
  before_action :b1, :b2, :b3
  around_action :w1
  after_action :a1, :a2
end

class CbrSkipController < CbrSkipBaseController
  skip_before_action :b1, :b2, only: :show
  skip_before_action :b3, if: :yes?
  skip_around_action :w1, except: :index
  skip_after_action :a1
  skip_after_action :a2, only: "show", unless: :word
end

class CbrSkipAgainController < CbrSkipController
  before_action :b1
  after_action :a1
  skip_before_action :b2, only: :edit
end

class CbrSkipNilController < CbrSkipBaseController
  skip_before_action :b1, if: nil
  skip_before_action :b2, only: nil
  skip_before_action :b3, raise: false
  skip_before_action :never, raise: false
end

class CbrSkipKindController < CbrSkipBaseController
  skip_after_action :b1
end

class CbrSkipMissingController < CbrSkipBaseController
  skip_before_action :gone, only: :index
end

class CbrSkipTwiceController < CbrSkipBaseController
  skip_before_action :b1
  skip_before_action :b1
end

# --- concerns -------------------------------------------------------------------

class CbrSpliceController < CbrBaseController
  before_action :b1, :b2
  # include CbrGate here
  skip_before_action :b3
  before_action :b1
  prepend_before_action :stop
  # include CbrLate here
  after_action :a1
end

# What gen/concerns.rb writes once the classes are loaded.
class CbrSpliceController
  concern_insert_at(1, 0)
  before_action :b3
  after_action :a2
  skip_before_action :b2
  around_action :w1
  concern_insert_done
  concern_insert_at(6, 0)
  before_action :b2
  concern_insert_done
end

class CbrSpliceSkipController < CbrSkipBaseController
  skip_before_action :b1
  # include a concern that declares :b1 again
  before_action :stop
end

class CbrSpliceSkipController
  concern_insert_at(0, 0, 1)
  before_action :b1
  concern_insert_done
end

# --- names no table has -------------------------------------------------------------

class CbrGhostController < Cybertrain::Controller
  around_action :nowhere, only: :index
  before_action :nothing, if: :unknown?, only: :show

  def index = render(plain: "index")
  def show = render(plain: "show")
end

# The guide's example of an around callback that hands its block on.
class CbrLocaleController < Cybertrain::Controller
  around_action :use_locale

  def index = render(plain: I18n.locale.to_s)

  def show = raise(CbrBoom, "boom")

  def use_locale(&block) = I18n.with_locale(:ja, &block)

  def run_around(name, &block)
    case name
    when :use_locale then use_locale(&block)
    else super
    end
  end
end

def cbr_ctx(ask)
  headers = { "host" => "example.test", "x-ask" => ask }
  Cybertrain::Context.new(Cybertrain::Request.new("GET", "/cbr", headers, ""))
end

# Plays the part of gen/routes.rb: literal action names, literal bodies.
def cbr_run(controller, action)
  CBR_TRAIL.clear
  case action
  when :index then controller.process(:index) { |c| c.index }
  when :show then controller.process(:show) { |c| c.show }
  when :edit then controller.process(:edit) { |c| c.edit }
  end
  CBR_TRAIL.join(" ")
end

test "before callbacks run in order, after callbacks in reverse, around callbacks nested" do
  c = CbrOrderController.new(cbr_ctx(""))
  assert_equal "b1 b2 w1+ stop w2+ w3+ b3 index w3- w2- a3 a2 w1- a1", cbr_run(c, :index)
  assert_equal "index", c.response.body
end

test "an around callback runs the action in another locale, and puts the earlier one back" do
  saved = I18n.available_locales
  I18n.available_locales = [:en, :ja]
  c = CbrLocaleController.new(cbr_ctx(""))
  cbr_run(c, :index)
  assert_equal "ja", c.response.body
  assert_equal :en, I18n.locale
  assert_raises("CbrBoom") { cbr_run(CbrLocaleController.new(cbr_ctx("")), :show) }
  assert_equal :en, I18n.locale
ensure
  I18n.available_locales = saved
end

test "a before callback that renders halts: the around callbacks entered return, no after callback runs" do
  c = CbrOrderController.new(cbr_ctx("stop"))
  assert_equal "b1 b2 w1+ stop w1-", cbr_run(c, :index)
  assert_equal "stopped", c.response.body
end

test "an exception passes the around callbacks: ensure runs, the after callbacks do not, rescue_from answers" do
  c = CbrOrderController.new(cbr_ctx("boom"))
  assert_equal "b1 b2 w1+ stop w2+ w3+ b3 index w2- rescue index", cbr_run(c, :index)
  assert_equal "rescued", c.response.body
end

test "an around callback that does not yield leaves out what is inside it, not the after callbacks around it" do
  c = CbrShutController.new(cbr_ctx(""))
  assert_equal "w1+ shut a2 w1- a1", cbr_run(c, :index)
  assert_equal "shut", c.response.body
end

test "an around callback may rescue the action: the after callbacks around it run" do
  c = CbrSwallowController.new(cbr_ctx("boom"))
  assert_equal "index swallow index a1", cbr_run(c, :index)
  assert_equal "swallowed", c.response.body
end

test "a block runs after the names of its line, and an around block calls the rest of the chain" do
  assert_equal "b1 b2 b3 index a2 a1 a3", cbr_run(CbrBlocksController.new(cbr_ctx("")), :index)
  assert_equal "b1 b2 b3 show a3", cbr_run(CbrBlocksController.new(cbr_ctx("")), :show)
end

test "a name declared again replaces the earlier declaration of the same kind" do
  assert_equal "b2 b1 index b1", cbr_run(CbrTwiceController.new(cbr_ctx("")), :index)
  assert_equal "b2 show b1", cbr_run(CbrTwiceController.new(cbr_ctx("")), :show)
end

test "a subclass declaring a parent's name again replaces it for itself only" do
  assert_equal "b1 b3 index", cbr_run(CbrChildController.new(cbr_ctx("")), :index)
  assert_equal "b3 b2 show b1", cbr_run(CbrChildController.new(cbr_ctx("")), :show)
  assert_equal "b2 b1 index b1", cbr_run(CbrTwiceController.new(cbr_ctx("")), :index)
end

test "prepend_ puts a callback first, before the parents' too; append_ is the plain form" do
  assert_equal "w2+ b3 b2 b1 w1+ stop w3+ index a3 a1 w3- w1- w2- a2", cbr_run(CbrPrependController.new(cbr_ctx("")), :index)
  assert_equal "b1 w2+ b3 b2 w1+ stop w3+ index a3 a1 w3- w1- w2- a2",
               cbr_run(CbrPrependChildController.new(cbr_ctx("")), :index)
end

test "if: and unless: take one method or several, and all must hold with only:" do
  assert_equal "b2 index a2", cbr_run(CbrConditionsController.new(cbr_ctx("")), :index)
  assert_equal "b1 w1+ index a2 w1- a1", cbr_run(CbrConditionsController.new(cbr_ctx("yes")), :index)
  assert_equal "b1 b3 w1+ index a2 w1-", cbr_run(CbrConditionsController.new(cbr_ctx("yes word")), :index)
  assert_equal "b1 w1+ show a2 w1-", cbr_run(CbrConditionsController.new(cbr_ctx("yes word")), :show)
  assert_equal "b1 w1+ index a2 w1-", cbr_run(CbrConditionsController.new(cbr_ctx("yes other")), :index)
end

test "only: and except: take a Symbol, a String or an Array of either" do
  assert_equal "b2 index a1", cbr_run(CbrListsController.new(cbr_ctx("")), :index)
  assert_equal "b1 show", cbr_run(CbrListsController.new(cbr_ctx("")), :show)
  assert_equal "b3 edit", cbr_run(CbrListsController.new(cbr_ctx("")), :edit)
end

test "a skip leaves out several names, for some actions or when its condition holds" do
  assert_equal "b1 b2 b3 w1+ index w1-", cbr_run(CbrSkipController.new(cbr_ctx("")), :index)
  assert_equal "b1 b2 w1+ index a2 w1-", cbr_run(CbrSkipController.new(cbr_ctx("yes word")), :index)
  assert_equal "b3 show", cbr_run(CbrSkipController.new(cbr_ctx("word")), :show)
  assert_equal "b1 b2 b3 edit a2", cbr_run(CbrSkipController.new(cbr_ctx("word")), :edit)
end

test "a subclass declaring a skipped callback again runs it, and may narrow another further" do
  assert_equal "b3 b1 show a1", cbr_run(CbrSkipAgainController.new(cbr_ctx("")), :show)
  assert_equal "b3 b1 edit a1 a2", cbr_run(CbrSkipAgainController.new(cbr_ctx("word")), :edit)
  assert_equal "b2 b3 w1+ b1 index a1 w1-", cbr_run(CbrSkipAgainController.new(cbr_ctx("")), :index)
end

test "a skip with an if: that is nil never applies; raise: false lets the callback be missing" do
  assert_equal "b1 w1+ index a2 a1 w1-", cbr_run(CbrSkipNilController.new(cbr_ctx("")), :index)
end

# Rails raises as the class body runs; here the chain is first built by a
# request (gen/concerns.rb adds a concern's callbacks after the classes).
test "skipping a callback nothing declared, or one already skipped, raises Rails' ArgumentError" do
  msg = assert_raises("ArgumentError") { cbr_run(CbrSkipMissingController.new(cbr_ctx("")), :show) }
  assert_equal "Before process_action callback :gone has not been defined", msg
  assert_equal [], CBR_TRAIL
  msg = assert_raises("ArgumentError") { cbr_run(CbrSkipKindController.new(cbr_ctx("")), :index) }
  assert_equal "After process_action callback :b1 has not been defined", msg
  msg = assert_raises("ArgumentError") { cbr_run(CbrSkipTwiceController.new(cbr_ctx("")), :index) }
  assert_equal "Before process_action callback :b1 has not been defined", msg
end

test "a concern's lines go where the include was written, whatever later lines did to the chain" do
  # As one body: b1 b2 | b3 a2 skip-b2 w1 | skip-b3 b1 stop(first) | b2 | a1
  assert_equal "stop w1+ b1 b2 index a1 w1- a2", cbr_run(CbrSpliceController.new(cbr_ctx("")), :index)
end

test "a concern included below a skip declares the skipped callback again" do
  assert_equal "b2 b3 w1+ b1 stop index a2 a1 w1-", cbr_run(CbrSpliceSkipController.new(cbr_ctx("")), :index)
end

test "a lambda, a String or another object that reaches the running program raises" do
  gen = "`spin run gen` makes a method of a lambda (run it)"
  msg = assert_raises("ArgumentError") { CbrGhostController.before_action(-> { 1 }) }
  assert_equal "a callback is a method name when the program runs; #{gen}", msg
  msg = assert_raises("ArgumentError") { CbrGhostController.before_action(:b1, if: -> { true }) }
  assert_equal "if: and unless: take method names when the program runs; #{gen}", msg
  msg = assert_raises("ArgumentError") { CbrGhostController.skip_before_action(:b1, unless: [:yes?, -> { true }]) }
  assert_equal "if: and unless: take method names when the program runs; #{gen}", msg
  # Never read as "no condition", which would skip the callback always.
  msg = assert_raises("ArgumentError") { CbrGhostController.skip_before_action(:b1, if: false) }
  assert_equal "if: and unless: take method names when the program runs; #{gen}", msg
  msg = assert_raises("ArgumentError") { CbrGhostController.after_action("b1") }
  assert_includes msg, "Passing string to define a callback is not supported"
  msg = assert_raises("ArgumentError") { CbrGhostController.around_action(:b1, if: "yes?") }
  assert_includes msg, "Passing string to be evaluated in :if and :unless conditional options is not supported"
  msg = assert_raises("ArgumentError") { CbrGhostController.skip_before_action(:b1, only: 3) }
  assert_equal "only: and except: take action names, a Symbol, a String or an Array of them (got 3)", msg
end

test "a name the generated tables do not have raises UnknownCallback" do
  msg = assert_raises("UnknownCallback") { cbr_run(CbrGhostController.new(cbr_ctx("")), :index) }
  assert_equal "unknown around callback :nowhere in CbrGhostController (run `spin run gen`)", msg
  msg = assert_raises("UnknownCallback") { cbr_run(CbrGhostController.new(cbr_ctx("")), :show) }
  assert_equal "unknown callback condition :unknown? in CbrGhostController (run `spin run gen`)", msg
end

# A class method's closure, as gen names its method, replaces nothing.
class CbrClosureController < CbrBaseController
  def self.role(**options) = before_action(:before_action_l9__cbr, **options)
  role only: :index
  role only: :show
  before_action :b1, only: :index
  before_action :b1, only: :show

  def before_action_l9__cbr = CBR_TRAIL << "role"

  def run_callback(name)
    name == :before_action_l9__cbr ? before_action_l9__cbr : super
  end
end

test "a closure's callback replaces no earlier one, a method's does" do
  controller = CbrClosureController.new(cbr_ctx(""))
  cbr_run(controller, :index)
  assert_equal "role index", CBR_TRAIL.join(" ")
  cbr_run(CbrClosureController.new(cbr_ctx("")), :show)
  assert_equal "role b1 show", CBR_TRAIL.join(" ")
end

Cybertrain::Test.run!
