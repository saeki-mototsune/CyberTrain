# HttpClient::Error#stage and #sent?, and WebSocket::Error's (docs/design.md
# D106): where a request was when it failed, and whether any of it may have
# reached the server. Against 127.0.0.1 only: a closed port, a listener
# never accepted (the kernel completes the handshake and buffers what is
# written), canned servers, and the framework's WebSocketReceiver. Nothing
# here may hang: every wait the clients make is bounded by their timeout,
# and every wait the canned servers make by wait_readable(5). Ports and
# timings are never printed.
#
# The TLS layer is in the program (cybertrain/net/tls requires Spinel's
# openssl package), so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
require "socket"
require "cybertrain/http_client"
require "cybertrain/net/tls"
require "cybertrain/websocket/client"
require "cybertrain/test/websocket_receiver"
require "cybertrain/test"

# "<class> <stage> <sent?>" for the error an action raised, "ok" when it
# raised none. The rescue lives in a method that receives the block as a
# Proc (spikes/NOTES.md rule 32) and rescues the base class, as an
# application does.
def http_stage(&action)
  begin
    action.call
    return "ok"
  rescue Cybertrain::HttpClient::Error => e
    return "#{short_name(e.class.name.to_s)} #{e.stage} #{e.sent?}"
  end
  "none"
end

def ws_stage(&action)
  begin
    action.call
    return "ok"
  rescue Cybertrain::WebSocket::Error => e
    return "#{short_name(e.class.name.to_s)} #{e.stage} #{e.sent?}"
  end
  "none"
end

# "RefusedError" for "Cybertrain::HttpClient::RefusedError".
def short_name(name)
  at = name.rindex("::")
  at.nil? ? name : name[(at + 2)..]
end

def private_client(timeout = 1, deadline = 5, redirects = 0)
  Cybertrain::HttpClient.new(timeout: timeout, deadline: deadline, allow_private: true, redirects: redirects)
end

# A port nothing listens on.
def closed_port
  gone = TCPServer.new("127.0.0.1", 0)
  port = gone.addr[1]
  gone.close
  port
end

# Accepts one connection, reads the request head (bounded waits; only the
# first bytes unless whole_head, for a TLS ClientHello), writes `answer`
# and closes: an empty answer is a server that drops the connection after
# it has read the request.
class OneShotServer
  attr_reader :shot_port

  def initialize(answer, whole_head = true)
    @listener = TCPServer.new("127.0.0.1", 0)
    @shot_port = @listener.addr[1]
    @answer = answer
    @whole_head = whole_head
  end

  def start
    listener = @listener
    @thread = Thread.new { serve_one(listener) }
    self
  end

  def serve_one(listener)
    sock = listener.accept
    got = +""
    while got.index("\r\n\r\n").nil?
      break if sock.wait_readable(5).nil?

      got << sock.readpartial(16_384)
      break unless @whole_head
    end
    sock.write(@answer) unless @answer.empty?
    sock.close
    listener.close
    nil
  rescue IOError, SystemCallError
    nil
  end

  def finish
    @thread.join(5)
    nil
  end
end

# Accepts one connection and holds it, writing nothing, for at most 5 s or
# until `release`: a TLS client waits for a ServerHello that never comes.
class SilentServer
  attr_reader :silent_port

  def initialize
    @listener = TCPServer.new("127.0.0.1", 0)
    @silent_port = @listener.addr[1]
    @released = false
  end

  def start
    listener = @listener
    @thread = Thread.new { hold_one(listener) }
    self
  end

  def hold_one(listener)
    sock = listener.accept
    waited = 0
    while !@released && waited < 50
      sleep(0.1)
      waited += 1
    end
    sock.close
    listener.close
    nil
  rescue IOError, SystemCallError
    nil
  end

  def release
    @released = true
    @thread.join(5)
    nil
  end
end

# ---- HttpClient: nothing sent ------------------------------------------------

test "a name that does not resolve fails at :resolve, unsent" do
  assert_equal "RefusedError resolve false", http_stage { private_client.get("http://no-such-host.invalid/") }
end

test "a refused connection fails at :connect, unsent" do
  port = closed_port
  assert_equal "RefusedError connect false", http_stage { private_client.post("http://127.0.0.1:#{port}/", "{}") }
end

test "a blocked address fails at :connect, unsent" do
  port = closed_port
  client = Cybertrain::HttpClient.new(timeout: 1, deadline: 2, allow_private: false)
  assert_equal "BlockedAddressError connect false", http_stage { client.post("http://127.0.0.1:#{port}/", "{}") }
end

test "a failed TLS handshake fails at :tls, unsent" do
  # What a plain HTTP server answers a ClientHello with.
  srv = OneShotServer.new("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n", false).start
  got = http_stage { private_client.post("https://127.0.0.1:#{srv.shot_port}/", "{}") }
  srv.finish
  assert_equal "TLSError tls false", got
end

test "a TLS handshake that gets no answer times out at :tls, unsent" do
  srv = SilentServer.new.start
  got = http_stage { private_client(0.3).post("https://127.0.0.1:#{srv.silent_port}/", "{}") }
  srv.release
  assert_equal "TimeoutError tls false", got
end

# ---- HttpClient: sent ----------------------------------------------------------

test "a server that takes the request and never answers times out at :read, sent" do
  silent = TCPServer.new("127.0.0.1", 0) # never accept()ed: the kernel buffers the request
  port = silent.addr[1]
  got = http_stage { private_client(0.3).post("http://127.0.0.1:#{port}/", "{}") }
  silent.close
  assert_equal "TimeoutError read true", got
end

test "a server that drops the connection after the request fails at :read, sent" do
  srv = OneShotServer.new("").start
  got = http_stage { private_client.post("http://127.0.0.1:#{srv.shot_port}/", "{}") }
  srv.finish
  assert_equal "BadResponseError read true", got
end

test "a body the server never reads times out at :write, sent" do
  silent = TCPServer.new("127.0.0.1", 0) # never accept()ed: the socket buffers fill
  port = silent.addr[1]
  got = http_stage { private_client(0.3).post("http://127.0.0.1:#{port}/", "x" * 33_554_432, content_type: "text/plain") }
  silent.close
  assert_equal "TimeoutError write true", got
end

test "after a redirect was followed, a refused hop is still sent" do
  port = closed_port
  srv = OneShotServer.new("HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:#{port}/\r\nContent-Length: 0\r\n\r\n").start
  got = http_stage { private_client(1, 5, 1).post("http://127.0.0.1:#{srv.shot_port}/", "{}") }
  srv.finish
  assert_equal "RefusedError connect true", got
end

test "too many redirects is :read, sent" do
  second = OneShotServer.new("HTTP/1.1 302 Found\r\nLocation: /again\r\nContent-Length: 0\r\n\r\n").start
  first = OneShotServer.new("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:#{second.shot_port}/\r\nContent-Length: 0\r\n\r\n").start
  got = http_stage { private_client(1, 5, 1).get("http://127.0.0.1:#{first.shot_port}/") }
  first.finish
  second.finish
  assert_equal "TooManyRedirectsError read true", got
end

# ---- what an error raised by hand carries ------------------------------------

def raised_by_hand
  raise Cybertrain::HttpClient::TimeoutError, "by hand"
end

def raised_with_stage
  raise Cybertrain::HttpClient::RefusedError.new("by hand", :connect, false)
end

test "an error raised without a stage is :read, sent; the class names are unchanged" do
  assert_equal "TimeoutError read true", http_stage { raised_by_hand }
  assert_equal "RefusedError connect false", http_stage { raised_with_stage }
end

# ---- WebSocket::Client ---------------------------------------------------------

def ws_receiver(steps)
  rx = Cybertrain::Test::WebSocketReceiver.new(max: 1, accept_window: 5.0, read_timeout: 2.0)
  rx.ws_script(steps)
  rx.start
  rx
end

def ws_connect(url, timeout = 1)
  Cybertrain::WebSocket::Client.connect(url, timeout: timeout, allow_private: true)
end

test "WebSocket: a refused connection fails at :connect, unsent" do
  port = closed_port
  assert_equal "RefusedError connect false", ws_stage { ws_connect("ws://127.0.0.1:#{port}/") }
end

test "WebSocket: a blocked address fails at :connect, unsent" do
  port = closed_port
  got = ws_stage { Cybertrain::WebSocket::Client.connect("ws://127.0.0.1:#{port}/", timeout: 1, allow_private: false) }
  assert_equal "BlockedAddressError connect false", got
end

test "WebSocket: a failed TLS handshake fails at :tls, unsent" do
  srv = OneShotServer.new("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n", false).start
  got = ws_stage { ws_connect("wss://127.0.0.1:#{srv.shot_port}/") }
  srv.finish
  assert_equal "TLSError tls false", got
end

test "WebSocket: a refused upgrade and a silent server fail at :read, sent" do
  rx = ws_receiver([Cybertrain::Test::WsStep.new("reply_raw", "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")])
  got = ws_stage { ws_connect(rx.url("/")) }
  rx.stop
  assert_equal "HandshakeError read true", got
  silent = ws_receiver([Cybertrain::Test::WsStep.new("silent", "3")])
  got = ws_stage { ws_connect(silent.url("/"), 0.3) }
  silent.stop
  assert_equal "TimeoutError read true", got
end

test "WebSocket: a send on a closed connection is :connect, unsent" do
  rx = ws_receiver([Cybertrain::Test::WsStep.new("accept", ""), Cybertrain::Test::WsStep.new("echo_until_close", "")])
  ws = ws_connect(rx.url("/"))
  ws.close
  got = ws_stage { ws.send_text("late") }
  rx.stop
  assert_equal "ClosedError connect false", got
end

Cybertrain::Test.run!
