# An application/json request body in params (Cybertrain::JsonBody, the
# Router's assemble_params): the shapes JSON values take as Params, the
# order of the sources, and the faults, which Controller#params raises
# (docs/design.md D162).
require "cybertrain/router"
require "cybertrain/controller"
require "stringio"
require "cybertrain/test"

def json_params(text)
  params = Cybertrain::Params.new
  Cybertrain::JsonBody.fill_text(params, text)
  params
end

def json_error(text)
  json_params(text)
  "none"
rescue Cybertrain::QueryTooDeep
  "QueryTooDeep"
rescue Cybertrain::QueryTooMany
  "QueryTooMany"
rescue Cybertrain::QueryMalformed
  "QueryMalformed"
end

test "strings, numbers and booleans are Strings; null leaves the key out" do
  p = json_params('{"title":"Hi","count":12,"ratio":2.5,"draft":true,"public":false,"note":null}')
  assert_equal "Hi", p[:title]
  assert_equal "12", p[:count]
  assert_equal "2.5", p[:ratio]
  assert_equal "true", p[:draft]
  assert_equal "false", p[:public]
  assert_nil p[:note]
  refute p.key?(:note)
end

test "objects nest and arrays of scalars are lists, as a form sends them" do
  p = json_params('{"message":{"body":"Hello","meta":{"source":"bot"}},"tags":["a",1,true,null,{"x":1},["y"]],"none":[]}')
  h = p.expect(message: [:body, meta: [:source]])
  assert_equal "Hello", h["body"]
  assert_equal({ "source" => "bot" }, h["meta"])
  assert_equal ["a", "1", "true"], p.list(:tags)
  assert_equal [], p.list(:none)
  assert p.key?(:none)
end

test "a root array goes under _json; a root scalar adds nothing" do
  assert_equal ["1", "2"], json_params("[1,2]").list(:_json)
  assert json_params('"text"').empty?
end

test "a body that is not JSON, too deep or too large is refused" do
  assert_equal "QueryMalformed", json_error('{"title":')
  assert_equal "QueryMalformed", json_error("title=Hi")
  deep = +""
  33.times { deep << '{"a":' }
  deep << "1"
  33.times { deep << "}" }
  assert_equal "QueryTooDeep", json_error(deep)
  ok = +""
  32.times { ok << '{"a":' }
  ok << "1"
  32.times { ok << "}" }
  assert_equal "none", json_error(ok)
  many = +"["
  4097.times { |i| many << (i.zero? ? "1" : ",1") }
  many << "]"
  assert_equal "QueryTooMany", json_error(many)
end

def build_ctx(method, target, body, headers)
  Cybertrain::Context.new(Cybertrain::Request.new(method, target, headers, body, "127.0.0.1"))
end

def json_router
  router = Cybertrain::Router.new
  router.post("/rooms/:room_id/messages", "messages") do |c|
    c.response.body = "room=#{c.params[:room_id]} body=#{c.params.nested(:message)[:body]} page=#{c.params[:page]}"
  end
  router
end

test "the Router takes a JSON body into params, after the query string and before the route" do
  body = '{"message":{"body":"Hi"},"page":"body","room_id":"9"}'
  ctx = build_ctx("POST", "/rooms/3/messages?page=query", body, { "content-type" => "application/json; charset=utf-8" })
  json_router.call(ctx)
  assert_equal "room=3 body=Hi page=body", ctx.response.body
end

test "a body of another type is not read as JSON" do
  ctx = build_ctx("POST", "/rooms/3/messages", '{"page":"x"}', { "content-type" => "text/plain" })
  json_router.call(ctx)
  assert_equal "room=3 body= page=", ctx.response.body
end

test "a JSON body that does not parse is routed, its QueryMalformed kept for the controller" do
  ctx = build_ctx("POST", "/rooms/3/messages?page=q", "{", { "content-type" => "application/json" })
  json_router.call(ctx)
  assert_equal "room=3 body= page=q", ctx.response.body
  assert_equal "Cybertrain::QueryMalformed", ctx.params_error_class
  assert_equal "request body is not valid JSON", ctx.params_error_message
end

test "a JSON body past the limits keeps its own class" do
  deep = +""
  40.times { deep << "{\"a\":" }
  deep << "1"
  40.times { deep << "}" }
  ctx = build_ctx("POST", "/rooms/3/messages", deep, { "content-type" => "application/json" })
  json_router.call(ctx)
  assert_equal "Cybertrain::QueryTooDeep", ctx.params_error_class
end

# A JSON API's controller: one action reads params, one reads only the body.
class JsonBodyMessagesController < Cybertrain::Controller
  def create
    render plain: "body=#{params.nested(:message)[:body]}"
  end

  def raw
    render plain: "raw=#{request.body}", status: 422
  end
end

# The same, with the application's own answer for a body it cannot read.
class JsonBodyEnvelopeController < JsonBodyMessagesController
  rescue_from(Cybertrain::QueryInvalid) { |c, e| c.render json: { "error" => e.message }, status: :bad_request }
end

def json_controller_router(controller)
  router = Cybertrain::Router.new
  router.post("/messages", "messages") do |ctx|
    c = controller == "envelope" ? JsonBodyEnvelopeController.new(ctx) : JsonBodyMessagesController.new(ctx)
    c.process(:create) { |x| x.create }
  end
  router.post("/raw", "raw") do |ctx|
    c = JsonBodyMessagesController.new(ctx)
    c.process(:raw) { |x| x.raw }
  end
  router
end

def post_json(controller, path, body)
  ctx = build_ctx("POST", path, body, { "content-type" => "application/json" })
  json_controller_router(controller).call(ctx)
  ctx.response
end

test "an action reads a JSON body that parses through params" do
  res = post_json("plain", "/messages", '{"message":{"body":"Hi"}}')
  assert_equal 200, res.status
  assert_equal "body=Hi", res.body
end

test "reading params with a body that does not parse answers 400 without a handler" do
  saved = Cybertrain.logger
  sink = StringIO.new
  Cybertrain.logger = Cybertrain::Logger.new(sink)
  res = post_json("plain", "/messages", "{")
  Cybertrain.logger = saved
  assert_equal 400, res.status
  assert_includes res.body, "request body is not valid JSON"
  assert_includes sink.string, "rejected request (400 Bad Request): request body is not valid JSON"
end

test "rescue_from Cybertrain::QueryInvalid answers a body that does not parse" do
  res = post_json("envelope", "/messages", "{")
  assert_equal 400, res.status
  assert_equal "{\"error\":\"request body is not valid JSON\"}", res.body
end

test "an action that does not read params runs with a body that does not parse" do
  res = post_json("plain", "/raw", "{")
  assert_equal 422, res.status
  assert_equal "raw={", res.body
end

Cybertrain::Test.run!
