require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/rails_names"
require "stringio"

# One answer an action (docs/design.md D270): what raises DoubleRenderError,
# what Rails lets through, and the response's accessors. run_callback is
# hand-written in the shape the generator emits.
#
# cybertrain/controller links SQLite through FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

# The exceptions whose handler raises are logged, with the time.
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

class DoubleTrouble < StandardError
end

class DoubleRenderController < Cybertrain::Controller
  def controller_path = "double"

  # `name` answers first or second, by the names the test gives.
  def answer(name)
    case name
    when "render" then render plain: "render"
    when "json" then render json: { "a" => 1 }
    when "head" then head :no_content
    when "redirect" then redirect_to "/x"
    when "back" then redirect_back fallback_location: "/x"
    when "data" then send_data "data", filename: "a.txt"
    when "blob" then send_blob "blob", filename: "a.txt", content_type: "text/plain"
    when "stream" then stream { |out| out.write("x") }
    when "stale" then stale?(etag: "v1")
    when "body" then self.response_body = "body"
    when "string" then render_to_string(plain: "string")
    when "basic" then request_http_basic_authentication
    when "respond" then respond_to { |format| format.any { render plain: "any" } }
    end
    nil
  end

  def twice(one, two)
    answer(one)
    answer(two)
  end

  # `x and return`: what follows it is never reached.
  def left(name)
    case name
    when "render" then render plain: "first" and return
    when "render()" then render(json: { "a" => 1 }) and return
    when "template" then render(html: "first") and return
    when "head" then head(:no_content) and return
    when "redirect" then redirect_to("/x") and return
    when "back" then redirect_back(fallback_location: "/x") and return
    when "back to" then redirect_back_or_to("/x") and return
    when "data" then send_data("data") and return
    when "blob" then send_blob("blob", filename: "a.txt", content_type: "text/plain") and return
    when "stream" then stream { |out| out.write("x") } and return
    when "basic" then request_http_basic_authentication and return
    when "token" then request_http_token_authentication and return
    when "respond" then respond_to { |format| format.any { render plain: "any" } } and return
    when "fresh" then fresh_when(etag: "v1") and return
    when "fresh not" then fresh_when(etag: "v2") and return
    when "unless" then render plain: "first" and return unless performed?
    end
    render plain: "second"
  end

  def taken_back
    render json: { "a" => 1 }, status: :created
    self.response_body = nil
    render plain: "again"
  end
end

# render in a callback of each kind.
class DoubleCallbackController < DoubleRenderController
  before_action :gate, only: [:gated]
  after_action :late, only: [:late_render]
  after_action :shout, only: [:shouted]
  rescue_from DoubleTrouble, with: :trouble

  def gated = render(plain: "action")
  def late_render = render(plain: "action")
  def shouted = render(plain: "quiet")
  def gate = render(plain: "gate", status: :forbidden)
  def late = head(:ok)

  # What an after_action does in Rails to change the answer.
  def shout
    response.body = response.body.upcase
    headers["X-Shout"] = 1
  end

  def troubled = raise(DoubleTrouble, "no")

  def rendered_then_troubled
    render plain: "half"
    raise DoubleTrouble, "no"
  end

  def trouble = render(plain: "sorry", status: :conflict)

  def run_callback(name)
    case name
    when :gate then gate
    when :late then late
    when :shout then shout
    when :trouble then trouble
    else super
    end
  end
end

# Actions under the names of the new accessors.
class DoubleNamesController < Cybertrain::Controller
  def controller_path = "names"
  def status = render(plain: "status page")
  def headers = head(:ok)
  def location = redirect_to("/map")
end

class DoubleResponseController < Cybertrain::Controller
  def controller_path = "double"

  def written
    self.status = :accepted
    self.content_type = :json
    self.location = "/jobs/1"
    self.response_body = ["{", "}"]
  end

  def read
    response.headers["X-One"] = 1
    headers["x-one"] = 2
    response.set_header("X-Two", "b")
    response.delete_header("x-two")
    headers.delete("X-None")
    before = response_body.nil?
    render json: { "ok" => true }, status: 201
    [before, status, content_type, media_type, location, response_body, response.charset, response.successful?,
     response.redirect?, response.get_header("X-ONE"), response.has_header?("X-Two"), headers.key?("x-one"),
     headers.fetch("nope", "default")]
  end
end

def double_context(headers = {})
  sent = { "host" => "example.test", "if-none-match" => "" }
  headers.each { |name, value| sent[name] = value }
  Cybertrain::Context.new(Cybertrain::Request.new("GET", "/double", sent, ""))
end

DOUBLE_ETAG = DoubleRenderController.new(double_context).then do |c|
  c.answer("stale")
  c.response.header("ETag").to_s
end

# "ok", or the class raised, for one after another.
def double(one, two)
  c = DoubleRenderController.new(double_context({ "if-none-match" => DOUBLE_ETAG }))
  c.process(:twice) { |x| x.twice(one, two) }
  "ok #{c.response.status} #{c.response.body}"
rescue AbstractController::DoubleRenderError
  "raises"
end

test "a second answer raises, whatever the first was" do
  answers = %w[render json head redirect back data blob stream stale body respond]
  answers.each { |one| assert_equal "#{one}: raises", "#{one}: #{double(one, "render")}" }
  %w[render json head redirect back data blob stream respond].each do |two|
    assert_equal "#{two}: raises", "#{two}: #{double("render", two)}"
  end
end

# The status and the body, with DOUBLE_ETAG as the client's.
def left(name)
  c = DoubleRenderController.new(double_context({ "if-none-match" => DOUBLE_ETAG }))
  c.process(:left) { |x| x.left(name) }
  "#{c.response.status} #{c.response.body}"
end

test "`and return` after an answer returns" do
  %w[render render() template head redirect back data blob stream basic token respond fresh unless].each do |name|
    refute "#{name}: 200 second" == "#{name}: #{left(name)}"
  end
  assert_equal "200 first", left("render")
  assert_equal "204 ", left("head")
  assert_equal "302 ", left("back to")
  assert_equal "304 ", left("fresh")
  assert_equal "200 second", left("fresh not")
end

test "the message is Rails'" do
  puts assert_raises("Cybertrain::DoubleRenderError") {
    DoubleRenderController.new(double_context).twice("render", "render")
  }
end

test "what may follow or precede an answer" do
  assert_equal "ok 200 render", double("string", "render")
  assert_equal "ok 200 render", double("render", "string")
  assert_equal "ok 200 body", double("render", "body")
  assert_equal "ok 401 HTTP Basic: Access denied.\n", double("render", "basic")
end

test "response_body = nil takes the answer back" do
  c = DoubleRenderController.new(double_context)
  c.process(:taken_back) { |x| x.taken_back }
  assert_equal 201, c.response.status
  assert_equal "again", c.response.body
  assert_equal "text/plain", c.response.media_type
end

test "a before callback that rendered runs no action, and an after callback may change the answer" do
  c = DoubleCallbackController.new(double_context)
  c.process(:gated) { |x| x.gated }
  assert_equal "403 gate", "#{c.response.status} #{c.response.body}"
  c = DoubleCallbackController.new(double_context)
  c.process(:shouted) { |x| x.shouted }
  assert_equal "QUIET 1", "#{c.response.body} #{c.response.header("x-shout")}"
  c = DoubleCallbackController.new(double_context)
  assert_raises("Cybertrain::DoubleRenderError") { c.process(:late_render) { |x| x.late_render } }
end

test "a rescue_from handler renders once, and not after a render" do
  c = DoubleCallbackController.new(double_context)
  c.process(:troubled) { |x| x.troubled }
  assert_equal "409 sorry", "#{c.response.status} #{c.response.body}"
  c = DoubleCallbackController.new(double_context)
  assert_raises("Cybertrain::DoubleRenderError") { c.process(:rendered_then_troubled) { |x| x.rendered_then_troubled } }
end

test "actions named status, headers and location run" do
  c = DoubleNamesController.new(double_context)
  c.process(:status) { |x| x.status }
  assert_equal "200 status page", "#{c.response.status} #{c.response.body}"
  c = DoubleNamesController.new(double_context)
  c.process(:headers) { |x| x.headers }
  assert_equal 200, c.response.status
  c = DoubleNamesController.new(double_context)
  c.process(:location) { |x| x.location }
  assert_equal "/map", c.response.header("Location")
end

test "the controller writes the response's status, type, Location and body" do
  c = DoubleResponseController.new(double_context)
  c.process(:written) { |x| x.written }
  assert_equal 202, c.response.status
  assert_equal "application/json", c.response.media_type
  assert_equal "/jobs/1", c.response.header("Location")
  assert_equal "{}", c.response.body
  assert c.performed?
end

test "the controller reads the response back" do
  c = DoubleResponseController.new(double_context)
  assert_equal [true, 201, "application/json; charset=utf-8", "application/json", nil, "{\"ok\":true}", "utf-8", true,
                false, "2", false, true, "default"].inspect, c.read.inspect
end

test "a header with a line break is refused, by either way in" do
  c = DoubleResponseController.new(double_context)
  c.headers["X-C"] = "c"
  names = []
  c.headers.each_key { |name| names << name }
  assert_equal ["X-C"], names
  assert_raises("ArgumentError") { c.headers["X-A"] = "a\r\nX-B: b" }
  assert_raises("ArgumentError") { c.location = "/a\nX-B: b" }
end

Cybertrain::Test.run!
