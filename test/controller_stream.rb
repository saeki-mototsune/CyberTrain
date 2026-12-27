require "stringio"
require "cybertrain"
require "cybertrain/test"
require "cybertrain/test/client"

# Controller#stream read through Test::Client#get_stream, and what the
# framework holds for the stream endpoint of the package
# cybertrain-hotwire: the stream_* settings and the request log, which
# writes the tokens of stream_path as [FILTERED]. test/response_stream.rb
# has the framing on a socket. It requires `cybertrain`, which brings
# Cybertrain::SSE without a line of its own. It links SQLite through FFI, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

class ControllerStreamController < Cybertrain::Controller
  def live
    stream do |out|
      out.write(Cybertrain::SSE.event("hi"))
      out.write(Cybertrain::SSE.event("bye"))
    end
  end
end

class ControllerStreamApp < Cybertrain::Middleware
  def call(ctx)
    if ctx.request.path == "/live"
      ControllerStreamController.new(ctx).process(:live) { |c| c.live }
      return nil
    end
    ctx.response.status = 404
    ctx.response.body = "nope"
    nil
  end
end

test "Test::Client#get_stream runs Controller#stream's writer in memory" do
  res = Cybertrain::Test::Client.new(ControllerStreamApp.new).get_stream("/live", events: 5)
  assert_equal 200, res.status
  assert_equal "text/event-stream", res.header("Content-Type").to_s
  assert_equal "no-store", res.header("Cache-Control").to_s
  assert_equal "data: hi\n\ndata: bye\n\n", res.body
end

test "the request log writes the tokens of stream_path as [FILTERED]" do
  io = StringIO.new
  logged = Cybertrain::RequestLogger.new(ControllerStreamApp.new, Cybertrain::Logger.new(io), "/cybertrain/stream")
  Cybertrain::Test::Client.new(logged).get("/cybertrain/stream?s=tok-1&mode=raw&s=tok-1")
  Cybertrain::Test::Client.new(logged).get("/elsewhere?s=kept")
  assert_includes io.string, "\"/cybertrain/stream?s=[FILTERED]&mode=raw&s=[FILTERED]\""
  assert_includes io.string, "\"/elsewhere?s=kept\""
  assert_nil io.string.index("tok-1")
end

test "a stream token under a percent-encoded name is filtered too" do
  assert_equal "%73=[FILTERED]&%53=[FILTERED]&sort=a&ss=b&%73s=c&s",
               Cybertrain::RequestLogger.filter_tokens("%73=t1&%53=t2&sort=a&ss=b&%73s=c&s")
end

test "the stream_* settings: their defaults, and stream_error checks the keys" do
  c = Cybertrain::Config.new
  assert_equal "/cybertrain/stream", c.stream_path
  assert_equal 100, c.stream_poll_ms
  assert_equal 60, c.stream_retention
  assert_equal 15, c.stream_ping_interval
  assert_equal 1000, c.stream_max_connections
  assert_equal 65536, c.stream_max_message
  assert_equal 1000, c.stream_max_backlog
  assert_equal "", c.stream_error
  c.stream_path = ""
  assert_equal "", c.stream_error
  c.stream_path = "stream"
  assert_includes c.stream_error, "stream_path must start with"
  c.stream_path = "/up"
  assert_includes c.stream_error, "must differ from health_path"
  c.stream_path = "/cybertrain/stream"
  c.stream_poll_ms = 5
  assert_includes c.stream_error, "stream_poll_ms must be at least 10"
end

Cybertrain::Test.run!
