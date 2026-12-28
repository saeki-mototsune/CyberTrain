require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "stringio"

# The order Controller#process runs things in (docs/design.md D70): the
# before callbacks, the action, the implicit render, the after callbacks;
# an exception anywhere in that goes to the rescue_from handler and skips
# whatever had not run yet. The after callbacks run last declared first,
# as in Rails; test/controller_callbacks_rails.rb has the nesting of around
# callbacks. `Vary: Accept` is added by whatever renders (a
# callback, the action, the implicit render, the handler), so the after
# callbacks see it and can drop it (D159).
# test/controller.rb covers the callbacks' own order (base class first,
# only:/except:, skips) and what each rescue_from form answers; this program
# pins what happens between the steps.
#
# cybertrain/controller pulls in cybertrain/model and the SQLite FFI
# bindings, so the snapshot comes from the compiled binary, never `spin test
# --regen` (spikes/NOTES.md rule 23).

# The exceptions whose handler raises are logged, with the time.
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

# What ran, in order; cleared by each dispatch.
TRAIL = []

class Boom < StandardError
end

class Hush < StandardError
end

class OrderController < Cybertrain::Controller
  around_action :around, only: [:framed, :framed_ghost]
  before_action :first
  before_action { |c| c.second }
  after_action :third
  after_action { |c| c.fourth }
  rescue_from(Boom) do |c, e|
    TRAIL << "rescue #{e.message} performed=#{c.performed?}"
    c.response_body = nil if c.request.header("x-take-back") == "1"
    c.render plain: "rescued #{e.message}", status: 500
  end
  rescue_from(Hush, with: :hush)

  # Renders nothing: quiet.html.erb is the implicit render.
  def quiet
    TRAIL << "quiet performed=#{performed?}"
  end

  def loud
    TRAIL << "loud"
    render plain: "loud"
  end

  # No template: the implicit render raises.
  def ghost
    TRAIL << "ghost"
  end

  def explode
    TRAIL << "explode"
    raise Boom, "in action"
  end

  def rendered_then_explode
    render plain: "half done", status: :created
    response.set_header("X-Half", "1")
    raise Boom, "after render"
  end

  def whisper
    TRAIL << "whisper"
    raise Hush, "quietly"
  end

  def unhandled
    TRAIL << "unhandled"
    raise ArgumentError, "nobody rescues this"
  end

  def first
    TRAIL << "first"
    raise Boom, "in before" if request.header("x-raise") == "before"

    render plain: "halted", status: :forbidden if request.header("x-halt") == "1"
  end

  def second
    TRAIL << "second"
  end

  # The implicit render has happened by now: the body is the template's.
  def third
    TRAIL << "third performed=#{performed?} body=#{response.body.to_s.strip}"
    raise Boom, "in after" if request.header("x-raise") == "after"
  end

  def fourth
    TRAIL << "fourth"
    response.drop_header("Vary") if request.header("x-drop") == "1"
  end

  # A handler that answers nothing: no implicit render follows it.
  def hush
    TRAIL << "hush #{rescued_exception.message}"
  end

  # What gen/controllers.rb emits for this class.
  def run_callback(name)
    case name
    when :first then first
    when :third then third
    when :hush then hush
    else super
    end
  end
end

# An around callback: the implicit render is inside its yield.
class FramedOrderController < OrderController
  def controller_path = "order"
  around_action :frame

  def frame
    TRAIL << "frame performed=#{performed?}"
    yield
    TRAIL << "framed performed=#{performed?} body=#{response.body.to_s.strip}"
  ensure
    TRAIL << "unframe"
  end

  def run_around(name, &block)
    case name
    when :frame then frame(&block)
    else super
    end
  end
end

Cybertrain::Views.configure("test/fixtures/views", cache: true)
Cybertrain::Views.layout_name = "layouts/none"

# `accept` makes the format come from the Accept header, so the response
# gets `Vary: Accept` when (and only when) something renders it.
def build_ctx(extra_name, extra_value, take_back = "")
  headers = { "host" => "example.test", "accept" => "text/html" }
  headers[extra_name] = extra_value unless extra_name.empty?
  headers["x-take-back"] = take_back unless take_back.empty?
  Cybertrain::Context.new(Cybertrain::Request.new("GET", "/order", headers, ""))
end

# Plays the part of gen/routes.rb: literal action names, literal bodies.
def dispatch(action, extra_name = "", extra_value = "", take_back = "")
  TRAIL.clear
  c = OrderController.new(build_ctx(extra_name, extra_value, take_back))
  case action
  when :quiet then c.process(:quiet) { |x| x.quiet }
  when :loud then c.process(:loud) { |x| x.loud }
  when :ghost then c.process(:ghost) { |x| x.ghost }
  when :explode then c.process(:explode) { |x| x.explode }
  when :rendered_then_explode then c.process(:rendered_then_explode) { |x| x.rendered_then_explode }
  when :whisper then c.process(:whisper) { |x| x.whisper }
  when :unhandled then c.process(:unhandled) { |x| x.unhandled }
  else raise ArgumentError, "no route for #{action}"
  end
  c
end

test "before callbacks, the action, the implicit render with its Vary, the after callbacks" do
  c = dispatch(:quiet)
  assert_equal ["first", "second", "quiet performed=false", "fourth", "third performed=true body=quiet page"], TRAIL
  assert_equal "quiet page\n", c.response.body
  assert_equal 200, c.response.status
  assert_equal "Accept", c.response.header("Vary")
end

test "the implicit render happens inside an around callback, as does its exception" do
  TRAIL.clear
  FramedOrderController.new(build_ctx("", "")).process(:quiet) { |x| x.quiet }
  assert_equal ["first", "second", "frame performed=false", "quiet performed=false", "framed performed=true body=quiet page",
                "unframe", "fourth", "third performed=true body=quiet page"], TRAIL
  TRAIL.clear
  assert_raises("Cybertrain::Template::MissingTemplate") do
    FramedOrderController.new(build_ctx("", "")).process(:ghost) { |x| x.ghost }
  end
  assert_equal ["first", "second", "frame performed=false", "ghost", "unframe"], TRAIL
end

test "an action that rendered is not rendered again before the after callbacks" do
  c = dispatch(:loud)
  assert_equal ["first", "second", "loud", "fourth", "third performed=true body=loud"], TRAIL
  assert_equal "loud", c.response.body
  assert_equal "text/plain; charset=utf-8", c.response.header("Content-Type")
end

test "a before callback that renders stops the later callbacks, the action, the implicit render and the after callbacks" do
  c = dispatch(:quiet, "x-halt", "1")
  assert_equal ["first"], TRAIL
  assert_equal 403, c.response.status
  assert_equal "halted", c.response.body
  # The callback's render adds Vary: it describes the response, whoever answered.
  assert_equal "Accept", c.response.header("Vary")
end

test "an after callback sees the Vary the render added and can drop it" do
  c = dispatch(:quiet, "x-drop", "1")
  assert_equal ["first", "second", "quiet performed=false", "fourth", "third performed=true body=quiet page"], TRAIL
  assert_equal "quiet page\n", c.response.body
  assert_nil c.response.header("Vary")
  c = dispatch(:loud, "x-drop", "1")
  assert_equal "loud", c.response.body
  assert_nil c.response.header("Vary")
end

test "an exception in the action goes to rescue_from: no implicit render, no after callbacks" do
  c = dispatch(:explode)
  assert_equal ["first", "second", "explode", "rescue in action performed=false"], TRAIL
  assert_equal 500, c.response.status
  assert_equal "rescued in action", c.response.body
  assert_equal "Accept", c.response.header("Vary")
end

test "an exception in a before callback goes to rescue_from: nothing after it runs" do
  c = dispatch(:quiet, "x-raise", "before")
  assert_equal ["first", "rescue in before performed=false"], TRAIL
  assert_equal "rescued in before", c.response.body
  assert_equal "Accept", c.response.header("Vary")
end

test "an exception in an after callback goes to rescue_from, which may not render again, as in Rails" do
  msg = assert_raises("Cybertrain::DoubleRenderError") { dispatch(:quiet, "x-raise", "after") }
  assert msg.start_with?("Render and/or redirect were called multiple times in this action.")
  assert_equal ["first", "second", "quiet performed=false", "fourth",
                "third performed=true body=quiet page", "rescue in after performed=true"], TRAIL
end

test "a handler that takes the answer back renders its own" do
  c = dispatch(:quiet, "x-raise", "after", "1")
  assert_equal "rescue in after performed=true", TRAIL.last
  assert_equal 500, c.response.status
  assert_equal "rescued in after", c.response.body
  assert_equal "text/plain; charset=utf-8", c.response.header("Content-Type")
end

test "a handler runs on the response the action left: its headers stay" do
  assert_raises("Cybertrain::DoubleRenderError") { dispatch(:rendered_then_explode) }
  assert_equal ["first", "second", "rescue after render performed=true"], TRAIL
  c = dispatch(:rendered_then_explode, "", "", "1")
  assert_equal 500, c.response.status
  assert_equal "rescued after render", c.response.body
  assert_equal "1", c.response.header("X-Half")
end

test "a handler that renders nothing leaves the response unperformed: no implicit render after it" do
  c = dispatch(:whisper)
  assert_equal ["first", "second", "whisper", "hush quietly"], TRAIL
  refute c.performed?
  assert_equal "", c.response.body.to_s
  # Nothing rendered, so nothing added it.
  assert_nil c.response.header("Vary")
end

test "an exception in the implicit render skips the after callbacks and propagates" do
  msg = assert_raises("Cybertrain::Template::MissingTemplate") { dispatch(:ghost) }
  assert_equal "Missing template test/fixtures/views/order/ghost.html.erb", msg
  assert_equal ["first", "second", "ghost"], TRAIL
end

test "an exception without a handler skips the after callbacks and propagates" do
  msg = assert_raises("ArgumentError") { dispatch(:unhandled) }
  assert_equal "nobody rescues this", msg
  assert_equal ["first", "second", "unhandled"], TRAIL
end

Cybertrain::Test.run!
