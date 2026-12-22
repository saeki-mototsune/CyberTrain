# Cybertrain::WebSocket::Client and WebSocket.subscribe over wss://, against
# a TLS WebSocket server in this program (docs/design.md D201). The frames,
# the handshake's refusals and the feeds' behaviour are
# test/websocket_client.rb's and test/websocket_subscription.rb's, over
# ws://; here is what the TLS layer under them can change: the certificate
# check, a message longer than one TLS record, several frames in one record
# (the bytes the record layer has read are not visible as readability on the
# socket), a read that ends early, and the end of the stream with and without
# close_notify.
#
# Nothing here may hang: every wait the client makes is bounded by its
# timeout or by the `wait` given to receive, and every wait the server makes
# by WAIT. The steps of the two sides follow each other (the server goes on
# when the client's next frame arrives), so no check depends on how fast
# either is. Ports and timings are never printed.
#
# The TLS layer is in the program (cybertrain/net/tls requires Spinel's
# openssl package), so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23): script/regen-snapshot test/websocket_tls.rb.
#
# The client trusts the test CA through SSL_CERT_FILE, set before openssl
# loads: CRuby's default store reads it then.
require_relative "support/tls_test_ca"
ENV["SSL_CERT_FILE"] = TlsTestCa.write_ca_file("websocket-tls")
require "socket"
require "stringio"
require "cybertrain/db" # the feeds look for a lease in it, when it is connected
require "cybertrain/websocket"
require "cybertrain/net/tls"
require "cybertrain/test"
require_relative "support/log_capture"

# One step of a connection's script:
#   "accept"     the 101 answer
#   "accept_and" the 101 answer and `data`'s bytes, in one TLS record
#   "send"       `data`'s bytes, in one TLS record (16 KiB at most)
#   "read"       reads one frame and records it
#   "echo"       records each frame; sends data back, answers a ping with a
#                pong and a close with a close, then ends
#   "cut"        closes the TCP connection without close_notify
# The end of the script sends close_notify and closes.
class WebsocketTlsStep
  attr_reader :tls_kind, :tls_data

  def initialize(kind, data)
    @tls_kind = kind
    @tls_data = data
  end
end

# A frame the client sent, unmasked.
class WebsocketTlsFrame
  attr_reader :tls_opcode, :tls_payload

  def initialize(opcode, payload)
    @tls_opcode = opcode
    @tls_payload = payload
  end
end

# The server: one thread that serves one connection per script, one after
# the other. What it recorded is read after #finish.
class WebsocketTlsServer
  # Seconds the longest wait takes: for a connection, a handshake step or
  # the client's next bytes.
  WAIT = 10

  attr_reader :tls_port, :tls_requests, :tls_frames, :tls_refused

  def initialize(cert_pem, key_pem, scripts)
    @context = OpenSSL::SSL::SSLContext.new
    @context.add_certificate(OpenSSL::X509::Certificate.new(cert_pem), OpenSSL::PKey.read(key_pem))
    @scripts = scripts
    @listener = TCPServer.new("127.0.0.1", 0)
    @tls_port = @listener.addr[1].to_i
    # The head of each upgrade request.
    @tls_requests = Array.new(0) { "" }
    @tls_frames = Array.new(0) { WebsocketTlsFrame.new(0, "") }
    # Handshakes that failed.
    @tls_refused = 0
    @inbuf = String.new
  end

  def start
    ENV["SPINEL_WORKERS"] = "1" unless ENV["SPINEL_WORKERS"] # NOTES rule 22
    listener = @listener
    @thread = Thread.new { serve_scripts(listener) }
    self
  end

  # Waits until the scripts have been played.
  def finish
    @thread.join(WAIT)
    nil
  end

  def tls_url(host, path)
    "wss://#{host}:#{@tls_port}#{path}"
  end

  def serve_scripts(listener)
    i = 0
    while i < @scripts.size
      break if listener.wait_readable(WAIT).nil?

      serve_socket(listener.accept, @scripts[i])
      i += 1
    end
    listener.close
    nil
  end

  def serve_socket(sock, steps)
    @inbuf = String.new
    ssl = OpenSSL::SSL::SSLSocket.new(sock, @context)
    if handshake(sock, ssl)
      ssl.close if play(sock, ssl, steps)
    else
      @tls_refused += 1
    end
    nil
  rescue OpenSSL::SSL::SSLError, IOError, SystemCallError
    nil
  ensure
    sock.close unless sock.closed?
  end

  def handshake(sock, ssl)
    while true
      step = ssl.accept_nonblock(exception: false)
      if step == :wait_readable
        return false if sock.wait_readable(WAIT).nil?
      elsif step == :wait_writable
        return false if sock.wait_writable(WAIT).nil?
      else
        return true
      end
    end
    false
  rescue OpenSSL::SSL::SSLError, IOError, SystemCallError
    false
  end

  # True when the script ended with the connection open.
  def play(sock, ssl, steps)
    i = 0
    while i < steps.size
      kind = steps[i].tls_kind
      data = steps[i].tls_data
      if kind == "accept" || kind == "accept_and"
        out = String.new
        out << upgrade_answer(sock, ssl) << data
        ssl.syswrite(out)
      elsif kind == "send"
        ssl.syswrite(data)
      elsif kind == "read"
        return true unless read_frame(sock, ssl)
      elsif kind == "echo"
        echo_frames(sock, ssl)
      elsif kind == "cut"
        sock.close
        return false
      end
      i += 1
    end
    true
  end

  # Reads and records the request, and answers the 101 for its key.
  def upgrade_answer(sock, ssl)
    at = @inbuf.byteindex("\r\n\r\n")
    while at.nil?
      raise EOFError, "no request" unless fill(sock, ssl)

      at = @inbuf.byteindex("\r\n\r\n")
    end
    head = take(at + 4)
    @tls_requests << head
    name = "Sec-WebSocket-Key: "
    from = head.byteindex(name).to_i + name.bytesize
    key = head.byteslice(from, 24)
    "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" \
      "Sec-WebSocket-Accept: #{Cybertrain::WebSocket::Frame.accept_key(key)}\r\n\r\n"
  end

  def echo_frames(sock, ssl)
    while read_frame(sock, ssl)
      frame = @tls_frames[@tls_frames.size - 1]
      op = frame.tls_opcode
      op = 10 if op == 9
      out = Cybertrain::WebSocket::Frame.encode(op, frame.tls_payload, "")
      ssl.write(out)
      return nil if op == 8
    end
    nil
  end

  # Reads one frame and records it; false when the connection ends first.
  def read_frame(sock, ssl)
    return false unless buffered?(sock, ssl, 2)

    len7 = @inbuf.getbyte(1) & 0x7f
    size = 6 # a client's frames are masked
    size += 2 if len7 == 126
    size += 8 if len7 == 127
    return false unless buffered?(sock, ssl, size)

    header = Cybertrain::WebSocket::Frame.parse_header(@inbuf.byteslice(0, size))
    length = header.frame_length
    return false unless buffered?(sock, ssl, size + length)

    take(size)
    payload = Cybertrain::WebSocket::Frame.unmask(take(length), header.frame_mask_key)
    @tls_frames << WebsocketTlsFrame.new(header.frame_opcode, payload)
    true
  end

  def buffered?(sock, ssl, count)
    while @inbuf.bytesize < count
      return false unless fill(sock, ssl)
    end
    true
  end

  # The next `count` buffered bytes, consumed.
  def take(count)
    out = @inbuf.byteslice(0, count)
    rest = @inbuf.byteslice(count, @inbuf.bytesize - count)
    @inbuf = String.new
    @inbuf << rest
    out
  end

  # Reads more, the record layer first; false when the client is gone or
  # silent.
  def fill(sock, ssl)
    while true
      got = ssl.read_nonblock(16_384, exception: false)
      if got == :wait_readable
        return false if sock.wait_readable(WAIT).nil?
      elsif got == :wait_writable
        return false if sock.wait_writable(WAIT).nil?
      elsif got.nil?
        return false
      else
        @inbuf << got.to_s
        return true
      end
    end
    false
  end
end

# What an action ended with: the error's kind and message. The rescue ladder
# lives in a method that receives the block as a Proc (NOTES rule 32) and
# tells the classes apart by clause (rule 47).
class WebsocketTlsOutcome
  attr_reader :kind, :text, :code

  def initialize(kind, text, code)
    @kind = kind
    @text = text
    @code = code
  end
end

def wss_outcome(&action)
  begin
    action.call
    return WebsocketTlsOutcome.new("ok", "", 0)
  rescue Cybertrain::WebSocket::TLSError => e
    return WebsocketTlsOutcome.new("tls", e.message, 0)
  rescue Cybertrain::WebSocket::ClosedError => e
    return WebsocketTlsOutcome.new("closed", e.message, e.close_code)
  rescue Cybertrain::WebSocket::Error => e
    return WebsocketTlsOutcome.new("other", e.message, 0)
  end
  WebsocketTlsOutcome.new("none", "", 0)
end

def step(kind, data = "")
  WebsocketTlsStep.new(kind, data)
end

# A server frame's bytes (servers do not mask).
def frame(opcode, payload)
  Cybertrain::WebSocket::Frame.encode(opcode, payload, "")
end

def close_frame(code)
  frame(8, Cybertrain::WebSocket::Frame.close_payload(code, ""))
end

# A started server with the certificate for localhost.
def wss_server(scripts)
  WebsocketTlsServer.new(TlsTestCa::LOCALHOST_CERT_PEM, TlsTestCa::LOCALHOST_KEY_PEM, scripts).start
end

def connect(srv)
  Cybertrain::WebSocket::Client.connect(srv.tls_url("localhost", "/feed?x=1"), timeout: 5, allow_private: true)
end

# "opcode:payload" of every frame the server recorded, a close's payload as
# its code.
def recorded(srv)
  out = Array.new(0) { "" }
  srv.tls_frames.each do |f|
    text = f.tls_payload
    text = Cybertrain::WebSocket::Frame.close_code(text).to_s if f.tls_opcode == 8
    out << "#{f.tls_opcode}:#{text}"
  end
  out
end

# `size` bytes that differ from one place to the next (the line number is in
# them), so a lost, repeated or reordered record is seen.
def numbered(size)
  out = String.new
  i = 0
  while out.bytesize < size
    out << "line " << i.to_s << "\n"
    i += 1
  end
  out.byteslice(0, size)
end

# ---- data -------------------------------------------------------------------

test "connects over wss and exchanges text and binary" do
  srv = wss_server([[step("accept"), step("echo")]])
  ws = connect(srv)
  assert ws.ws_open?
  ws.send_text("héllo")
  text = ws.receive(5)
  ws.send_binary("\x00\x01\xff".b)
  binary = ws.receive(5)
  ws.close
  srv.finish
  assert_equal :text, text.ws_opcode
  assert_equal "héllo".bytes, text.ws_data.bytes
  assert_equal :binary, binary.ws_opcode
  assert_equal [0, 1, 255], binary.ws_data.bytes
  assert_equal 1, srv.tls_requests.size
  assert srv.tls_requests[0].start_with?("GET /feed?x=1 HTTP/1.1\r\nHost: localhost:#{srv.tls_port}\r\n")
  # The client's close, which the server answered.
  refute ws.ws_open?
  assert_equal 3, srv.tls_frames.size
  assert_equal "8:1000", recorded(srv)[2]
end

test "messages larger than one TLS record, both ways" do
  srv = wss_server([[step("accept"), step("echo")]])
  ws = connect(srv)
  medium = numbered(40_000) # three records, a 16-bit frame length
  large = numbered(200_000) # a 64-bit frame length
  ws.send_text(medium)
  first = ws.receive(10)
  ws.send_binary(large)
  second = ws.receive(10)
  ws.close
  srv.finish
  assert_equal 40_000, first.ws_data.bytesize
  assert first.ws_data == medium, "the 40000 bytes came back changed"
  assert_equal :binary, second.ws_opcode
  assert_equal 200_000, second.ws_data.bytesize
  assert second.ws_data == large, "the 200000 bytes came back changed"
end

test "several frames in one TLS record are received without waiting" do
  three = String.new
  three << frame(1, "one") << frame(2, "two") << frame(1, "three")
  srv = wss_server([[step("accept"), step("read"), step("send", three), step("echo")]])
  ws = connect(srv)
  ws.send_text("go")
  one = ws.receive(5)
  # The server sends nothing more, so the socket does not become readable
  # again: a receive that waited for that would answer nil here.
  two = ws.receive(0)
  three_msg = ws.receive(0)
  none = ws.receive(0)
  ws.close
  srv.finish
  assert_equal "one", one.ws_data
  refute two.nil?
  refute three_msg.nil?
  assert_equal "two", two.ws_data
  assert_equal "three", three_msg.ws_data
  assert_nil none
end

test "frames in the record that carries the 101 are not lost" do
  early = String.new
  early << frame(1, "early") << frame(1, "next")
  srv = wss_server([[step("accept_and", early), step("echo")]])
  ws = connect(srv)
  first = ws.receive(5)
  second = ws.receive(0)
  ws.close
  srv.finish
  assert_equal "early", first.ws_data
  refute second.nil?
  assert_equal "next", second.ws_data
end

# A TLS connection to `srv` (on 127.0.0.1), its certificate checked for
# `name`: the layer under the WebSocket client.
def tls_stream(srv, name, timer)
  found = Cybertrain::Net.resolve("127.0.0.1", srv.tls_port, name)
  tcp = Cybertrain::Net::TcpStream.connect_to(found, srv.tls_port, name, timer)
  Cybertrain::Net.tls_connector.tls_wrap(tcp, name, timer)
end

test "the record layer's bytes are read when the socket has none" do
  # Under the Reader, which asks for a whole record at a time: a stream
  # read in smaller pieces than the record, each with no time to wait.
  srv = wss_server([[step("send", "abc"), step("read")]])
  timer = Cybertrain::Net::Timer.new("localhost", 5, 10)
  no_wait = Cybertrain::Net::Timer.new("localhost", 0, 0)
  stream = tls_stream(srv, "localhost", timer)
  got = String.new
  got << stream.stream_read(1, timer)
  got << stream.stream_read(1, no_wait)
  got << stream.stream_read(1, no_wait)
  stream.stream_close
  srv.finish
  assert_equal "abc", got
end

test "a receive that times out goes on where it stopped" do
  whole = frame(1, "whole message")
  srv = wss_server([[step("accept_and", whole.byteslice(0, 6)), step("read"),
                     step("send", whole.byteslice(6, whole.bytesize - 6)), step("echo")]])
  ws = connect(srv)
  early = ws.receive(0.2)
  open_after = ws.ws_open?
  ws.send_text("go on")
  msg = ws.receive(5)
  ws.close
  srv.finish
  assert_nil early
  assert open_after
  assert_equal "whole message", msg.ws_data
  assert_equal ["1:go on", "8:1000"], recorded(srv)
end

# ---- control frames and the end ---------------------------------------------

test "pings are answered both ways" do
  srv = wss_server([[step("accept_and", frame(9, "p1")), step("read"), step("send", frame(1, "after")), step("echo")]])
  ws = connect(srv)
  # The server sends "after" once it has the pong.
  after = ws.receive(5)
  ws.send_ping("p2")
  ws.send_text("last")
  last = ws.receive(5)
  ws.close
  srv.finish
  assert_equal "after", after.ws_data
  assert_equal "last", last.ws_data
  assert_equal 1, ws.ws_pongs
  assert_equal ["10:p1", "9:p2", "1:last", "8:1000"], recorded(srv)
end

test "a close from the server is answered and raises its code" do
  srv = wss_server([[step("accept_and", close_frame(1001)), step("read")]])
  ws = connect(srv)
  got = wss_outcome { ws.receive(5) }
  srv.finish
  assert_equal "closed", got.kind
  assert_equal 1001, got.code
  assert_includes got.text, "localhost:#{srv.tls_port}: closed by the server (1001)"
  refute ws.ws_open?
  assert_equal ["8:1001"], recorded(srv)
end

test "the end without a close frame is 1006, with and without close_notify" do
  scripts = [
    [step("accept")],
    [step("accept"), step("cut")],
    [step("accept_and", frame(1, "half").byteslice(0, 4)), step("cut")]
  ]
  srv = wss_server(scripts)
  codes = Array.new(0) { "" }
  i = 0
  while i < scripts.size
    ws = connect(srv)
    got = wss_outcome { ws.receive(5) }
    codes << "#{got.kind} #{got.code} #{ws.ws_open?}"
    i += 1
  end
  srv.finish
  assert_equal ["closed 1006 false", "closed 1006 false", "closed 1006 false"], codes
end

# ---- certificates -----------------------------------------------------------

# A connect to `srv` that must fail on its certificate. Nothing was sent, and
# the message names neither the path nor the query. (CRuby's openssl also
# says which check failed; the compiled program's message does not.)
def assert_refused(srv, host)
  got = wss_outcome { Cybertrain::WebSocket::Client.connect(srv.tls_url(host, "/secret?token=abc"), timeout: 5, allow_private: true) }
  srv.finish
  assert_equal "tls", got.kind
  assert_includes got.text, "#{host}:#{srv.tls_port}: TLS handshake failed: "
  assert_includes got.text, "certificate verify failed"
  assert_nil got.text.index("secret")
  assert_nil got.text.index("token")
  assert_equal 1, srv.tls_refused
  assert_equal 0, srv.tls_requests.size
end

# A started server for one connection, with a certificate other than
# localhost's.
def server_with(cert_pem, key_pem)
  WebsocketTlsServer.new(cert_pem, key_pem, [[step("accept"), step("echo")]]).start
end

test "a certificate for another name is refused" do
  assert_refused(server_with(TlsTestCa::OTHER_NAME_CERT_PEM, TlsTestCa::OTHER_NAME_KEY_PEM), "localhost")
  # The name is the URL's, not where it leads: localhost's certificate is
  # not 127.0.0.1's.
  assert_refused(wss_server([[step("accept"), step("echo")]]), "127.0.0.1")
end

test "only the name was wrong: the same certificate is taken for its own" do
  srv = server_with(TlsTestCa::OTHER_NAME_CERT_PEM, TlsTestCa::OTHER_NAME_KEY_PEM)
  timer = Cybertrain::Net::Timer.new("other.example", 5, 10)
  stream = tls_stream(srv, "other.example", timer)
  label = stream.stream_label
  stream.stream_close
  srv.finish
  assert_equal "other.example", label
  assert_equal 0, srv.tls_refused
end

test "a certificate from an authority that is not trusted is refused" do
  assert_refused(server_with(TlsTestCa::UNTRUSTED_CERT_PEM, TlsTestCa::UNTRUSTED_KEY_PEM), "localhost")
end

# ---- a subscription ---------------------------------------------------------

# What the feed's blocks received (a constant: NOTES rule 64).
WSS_TICKS = Array.new(0) { "" }

def subscribe_wss(url)
  Cybertrain::WebSocket.subscribe("wss_ticks", url, allow_private: true)
                       .on_open { |conn| conn.send_text("subscribe") }
                       .on_message { |conn, data| WSS_TICKS << data }
end

def await_ticks(count, wait)
  ends_at = Cybertrain::Net::Timer.now + wait
  while Cybertrain::Net::Timer.now < ends_at
    return true if WSS_TICKS.size >= count

    sleep(0.05)
  end
  WSS_TICKS.size >= count
end

test "a wss subscription receives, reconnects and closes" do
  pair = String.new
  pair << frame(1, "1") << frame(1, "2")
  srv = wss_server([
    [step("accept"), step("read"), step("send", pair), step("send", close_frame(1001)), step("read")],
    [step("accept"), step("read"), step("send", frame(1, "3")), step("echo")]
  ])
  subscribe_wss(srv.tls_url("localhost", "/ticks?key=secret"))
  saved = Cybertrain.logger
  sink = StringIO.new
  Cybertrain.logger = Cybertrain::Logger.new(sink, :info)
  Cybertrain::WebSocket.random_source = -> { 0.5 } # a retry delay of 1 s
  started = Cybertrain::WebSocket.start!(Cybertrain::Config.new)
  arrived = await_ticks(3, 15.0)
  status = Cybertrain::WebSocket.feed_status("wss_ticks")
  Cybertrain::WebSocket.stop!
  Cybertrain.logger = saved
  srv.finish
  assert started
  assert arrived, "the third message did not arrive"
  assert_equal ["1", "2", "3"], WSS_TICKS
  assert status.connected?
  assert_equal 1, status.reconnects
  assert_equal ["1:subscribe", "8:1001", "1:subscribe", "8:1000"], recorded(srv)
  assert_logged sink.string, "INFO", "WebSocket started: wss_ticks (wss://localhost:"
  assert_logged sink.string, "WARN", "WebSocket \"wss_ticks\" disconnected: Cybertrain::WebSocket::ClosedError: localhost:"
  refute sink.string.include?("secret")
end

Cybertrain::Test.run!
