# What an action sends of a parameter that is no String (docs/design.md D266):
# the client chooses whether params[:q] is a text, a list, a level, a list of
# records or a file. Each is given to every method that answers with a value,
# in a controller behind a real Server: the client always gets an answer, and
# no markup of its own back. The controller loads the SQLite FFI bindings, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
require "socket"
require "stringio"
require "cybertrain/test"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/http/server"
require "cybertrain/middleware/session_store"
require "cybertrain/generator/url_support"

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

class SentController < Cybertrain::Controller
  rescue_from ArgumentError, with: :refused

  def refused
    render plain: "refused: #{@rescued_exception.message}", status: :unprocessable_entity
  end

  def run_callback(name)
    case name
    when :refused then refused
    else super
    end
  end

  def send_it(way)
    value = params[:q]
    case way
    when "html" then render html: value
    when "kept" then render html: session[:q]
    when "json" then render html: JSON.parse("[\"<i>\"]")
    when "safe" then render html: Cybertrain::Html.safe("<b>#{Cybertrain::Html.escape(value.to_s)}</b>")
    when "plain" then render plain: value
    when "number" then render plain: 5
    when "type" then render plain: "x", content_type: value
    when "data" then send_data value, filename: "a.txt"
    when "data_type" then send_data "x", type: value
    when "redirect" then redirect_to value
    when "nowhere" then redirect_to nil
    when "header" then answer_with { response.set_header("X-Q", value) }
    when "headers" then answer_with { response.headers["X-Q"] = value }
    when "body" then response.body = value
                     response.performed!
    when "status" then answer_with_status(value)
    when "cookie" then answer_with { response.add_cookie(value) }
    when "cookies" then answer_with { response.cookies << value }
    when "stream"
      response.body = nil
      stream(content_type: "text/plain") { |out| out.write("streamed") }
    end
  end

  def answer_with_status(value)
    response.status = value
    response.body = "x"
    response.performed!
  end

  def answer_with
    yield
    render plain: "x"
  end

  def keep
    session[:q] = params[:q]
    render plain: "kept"
  end
end

ROUTES = Cybertrain::Router.new
ROUTES.get("/keep", "keep") { |ctx| SentController.new(ctx).process(:keep) { |c| c.keep } }
ROUTES.add("GET", "/:way", "sent") { |ctx| SentController.new(ctx).process(:sent) { |c| c.send_it(ctx.params[:way].to_s) } }
ROUTES.add("POST", "/:way", "sent_file") { |ctx| SentController.new(ctx).process(:sent) { |c| c.send_it(ctx.params[:way].to_s) } }

class SentHandler < Cybertrain::HttpHandler
  def initialize
    @stack = Cybertrain::SessionStore.new(ROUTES, secret: "s" * 64)
  end

  def call(request)
    ctx = Cybertrain::Context.new(request)
    @stack.call(ctx)
    ctx.response
  rescue StandardError => e
    failed = Cybertrain::Response.new
    failed.reset_to(500, "error page: #{e.class.name}")
    failed
  end
end

SERVER = Cybertrain::Server.new(SentHandler.new, port: 0, read_timeout: 2, logger: Cybertrain::Logger.new(StringIO.new, :info))
SERVER.start

def read_all(sock)
  out = +""
  while true
    break if sock.wait_readable(5).nil?

    chunk = read_some(sock)
    break if chunk.empty?

    out << chunk
  end
  out
end

def read_some(sock)
  sock.readpartial(16_384)
rescue EOFError, Errno::ECONNRESET
  ""
end

def exchange(raw)
  sock = TCPSocket.new("127.0.0.1", SERVER.port)
  sock.write(raw)
  got = read_all(sock)
  sock.close
  got
end

# Status, the named headers and the body of an answer; "no answer" for none.
def summary(raw)
  return "no answer" if raw.empty?

  head, body = raw.split("\r\n\r\n", 2)
  lines = head.to_s.split("\r\n")
  out = lines[0].to_s.split(" ")[1].to_s
  lines.each do |line|
    out += " | #{line}" if line.start_with?("X-Q:", "Location:", "Set-Cookie: [") || line == "Content-Type: [\"<b>1\"]"
  end
  "#{out} | #{body}"
end

KINDS = { "text" => "q=%3Cb%3E1", "list" => "q[]=%3Cb%3E1", "level" => "q[a]=%3Cb%3E1", "records" => "q[][a]=%3Cb%3E1" }.freeze

def sent(way, kind)
  summary(exchange("GET /#{way}?#{KINDS[kind]} HTTP/1.1\r\nHost: t\r\nConnection: close\r\n\r\n"))
end

def sent_file(way)
  body = "--B\r\nContent-Disposition: form-data; name=\"q\"; filename=\"<b>.txt\"\r\nContent-Type: text/plain\r\n\r\nx\r\n--B--\r\n"
  summary(exchange("POST /#{way} HTTP/1.1\r\nHost: t\r\nConnection: close\r\n" \
                   "Content-Type: multipart/form-data; boundary=B\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}"))
end

test "render html: escapes whatever the client sent, and what a session or JSON gives back" do
  assert_equal "200 | &lt;b&gt;1", sent("html", "text")
  assert_equal "200 | [&quot;&lt;b&gt;1&quot;]", sent("html", "list")
  %w[level records].each { |kind| refute sent("html", kind).include?("<b>") }
  assert sent("html", "records").include?("&lt;b&gt;1")
  refute sent_file("html").include?("<b>")
  assert_equal "200 | [&quot;&lt;i&gt;&quot;]", sent("json", "text")
  assert_equal "200 | <b>&lt;b&gt;1</b>", sent("safe", "text")
  raw = exchange("GET /keep?q[]=%3Cb%3E1 HTTP/1.1\r\nHost: t\r\nConnection: close\r\n\r\n")
  cookie = raw.split("\r\n").find { |line| line.start_with?("Set-Cookie: ") }.to_s.delete_prefix("Set-Cookie: ").split(";")[0].to_s
  kept = summary(exchange("GET /kept HTTP/1.1\r\nHost: t\r\nCookie: #{cookie}\r\nConnection: close\r\n\r\n"))
  assert_equal "200 | [&quot;&lt;b&gt;1&quot;]", kept
end

test "a body, a content type and a header are the value's text" do
  assert_equal "200 | <b>1", sent("plain", "text")
  assert_equal "200 | 5", sent("number", "text")
  %w[plain data body].each { |way| assert_equal [way, "200 | [\"<b>1\"]"], [way, sent(way, "list")] }
  %w[type data_type].each { |way| assert_equal [way, "200 | Content-Type: [\"<b>1\"] | x"], [way, sent(way, "list")] }
  %w[header headers].each { |way| assert_equal [way, "200 | X-Q: [\"<b>1\"] | x"], [way, sent(way, "list")] }
  %w[plain data body type data_type header headers].each do |way|
    %w[level records].each { |kind| assert sent(way, kind).start_with?("200"), "#{way} #{kind}: #{sent(way, kind)}" }
    answered = sent_file(way)
    assert answered.start_with?("200") || answered.start_with?("500 | error page: "), "#{way} file: #{answered}"
  end
end

test "a cookie is the value's text, and a stream stays one" do
  %w[cookie cookies].each do |way|
    assert_equal [way, "200 | Set-Cookie: [\"<b>1\"] | x"], [way, sent(way, "list")]
    %w[level records].each { |kind| assert sent(way, kind).start_with?("200"), "#{way} #{kind}: #{sent(way, kind)}" }
  end
  assert sent("stream", "text").include?("streamed"), sent("stream", "text")
end

test "response.status= refuses in the action what is no status" do
  %w[text list level records].each do |kind|
    assert sent("status", kind).start_with?("422 | refused: unknown status"), "#{kind}: #{sent("status", kind)}"
  end
  coded = exchange("GET /status?q=404 HTTP/1.1\r\nHost: t\r\nConnection: close\r\n\r\n")
  assert coded.start_with?("HTTP/1.1 404 Not Found"), coded
end

test "redirect_to refuses in the action what is no address" do
  assert_equal "500 | error page: Cybertrain::UnsafeRedirectError", sent("redirect", "text")
  %w[list level records].each do |kind|
    assert sent("redirect", kind).start_with?("422 | refused: redirect_to takes a path or a URL"), sent("redirect", kind)
  end
  assert sent_file("redirect").start_with?("422 | refused: redirect_to takes a path or a URL")
  assert sent("nowhere", "text").start_with?("422 | refused: redirect_to takes a path or a URL")
  SERVER.stop
end

Cybertrain::Test.run!
