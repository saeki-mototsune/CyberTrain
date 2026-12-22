# Cybertrain::Test::HttpReceiver with `keep_alive: true` (docs/design.md
# D204): several requests on one connection, from Cybertrain::HttpClient's
# keep-alive (D105) and from a raw socket for what that client never sends
# (HTTP/1.0, `Connection: close` beside kept requests, pipelined requests).
# Every wait is bounded; ports and timings are never printed.
require "socket"
require "cybertrain/http_client"
require "cybertrain/test"
require "cybertrain/test/http_receiver"

def keeping_client
  Cybertrain::HttpClient.new(timeout: 3, deadline: 6, allow_private: true, keep_alive: true)
end

def keeping_receiver(max = 1, read_timeout = 5.0)
  Cybertrain::Test::HttpReceiver.new(keep_alive: true, max: max, read_timeout: read_timeout)
end

def kept_now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# "ok", or the class of what the request raised (rules 32 and 47).
def kept_kind(&action)
  begin
    action.call
    return "ok"
  rescue Cybertrain::HttpClient::RefusedError
    return "refused"
  rescue Cybertrain::HttpClient::TimeoutError
    return "timeout"
  rescue Cybertrain::HttpClient::BadResponseError
    return "bad response"
  end
  "none"
end

# What the receiver sent, "" once it has closed or after 5 seconds.
def kept_read(sock)
  return "" if sock.wait_readable(5).nil?

  sock.readpartial(16_384)
rescue EOFError
  ""
end

# Reads until `marker` ends what has arrived (or the receiver closes).
def kept_read_to(sock, marker)
  got = String.new
  until got.end_with?(marker)
    chunk = kept_read(sock)
    break if chunk.empty?

    got << chunk
  end
  got
end

# Everything up to the receiver's close.
def kept_read_all(sock)
  got = String.new
  while true
    chunk = kept_read(sock)
    break if chunk.empty?

    got << chunk
  end
  got
end

def kept_connections(hook, count)
  hook.received_requests(count).map { |r| r.http_connection }
end

test "two requests of a keep-alive client share a connection, and each is recorded" do
  hook = keeping_receiver
  hook.start
  client = keeping_client
  first = client.post(hook.url("/orders"), "{\"n\":1}")
  hook.respond_with(status: 201, headers: { "X-Canned" => "yes" }, body: "made")
  second = client.post(hook.url("/orders?again=1"), "{\"n\":2}")
  reqs = hook.received_requests(2)
  assert_equal 1, client.idle_count
  hook.stop
  client.close
  assert_equal "ok", first.body
  assert_nil first.header("connection")
  assert_equal 201, second.status
  assert_equal "made", second.body
  assert_equal "yes", second.header("x-canned")
  assert_equal ["/orders", "/orders?again=1"], reqs.map { |r| r.http_target }
  assert_equal "{\"n\":2}", reqs[1].http_body
  assert_equal [1, 1], reqs.map { |r| r.http_connection }
end

test "the default is one request a connection, closed" do
  hook = Cybertrain::Test::HttpReceiver.new(max: 2)
  hook.start
  client = keeping_client
  res = client.get(hook.url("/1"))
  client.get(hook.url("/2"))
  assert_equal "close", res.header("connection")
  assert_equal 0, client.idle_count
  assert_equal [1, 2], kept_connections(hook, 2)
  hook.stop
end

test "every framing of the answer leaves the connection usable" do
  hook = keeping_receiver
  hook.start
  client = keeping_client
  hook.respond_with(body: "hello chunked world", chunked: true)
  assert_equal "hello chunked world", client.get(hook.url("/chunked")).body
  hook.respond_with(chunks: ["one", "two"])
  assert_equal "onetwo", client.get(hook.url("/chunks")).body
  assert_equal 200, client.request("HEAD", hook.url("/head-of-chunks")).status
  hook.respond_with(body: "a head has no body")
  assert_equal "18", client.request("HEAD", hook.url("/head")).header("content-length")
  hook.respond_with(status: 204, body: "ignored")
  assert_equal 204, client.post(hook.url("/none"), "x").status
  hook.respond_with(status: 204, chunks: ["ignored"])
  assert_equal 204, client.post(hook.url("/none"), "x").status
  hook.respond_with(status: 304, headers: { "ETag" => "\"a\"" })
  assert_equal 304, client.get(hook.url("/same")).status
  hook.respond_with(body: "")
  assert_equal "", client.get(hook.url("/empty")).body
  # The client has no gzip in this program: the head alone, then one more.
  hook.respond_with(body: "zipped", gzip: true)
  assert_equal "gzip", client.request("HEAD", hook.url("/gzip")).header("content-encoding")
  assert_equal 200, client.request("HEAD", hook.url("/after")).status
  assert_equal Array.new(10) { 1 }, kept_connections(hook, 10)
  hook.stop
  client.close
end

test "a server that closes between requests: the client connects again" do
  hook = keeping_receiver(2, 0.5)
  hook.start
  client = keeping_client
  client.post(hook.url("/1"), "{}")
  # The receiver ends the idle connection after its read_timeout.
  sleep 1.2
  client.post(hook.url("/2"), "{}")
  assert_equal [1, 2], kept_connections(hook, 2)
  hook.stop
  client.close
end

test "Connection: close in the canned headers ends the connection after that answer" do
  hook = keeping_receiver(2)
  hook.start
  client = keeping_client
  client.get(hook.url("/1"))
  hook.respond_with(headers: { "connection" => "close" }, body: "last")
  res = client.get(hook.url("/2"))
  assert_equal "last", res.body
  assert_equal "close", res.header("connection")
  assert_equal 0, client.idle_count
  client.get(hook.url("/3"))
  assert_equal [1, 1, 2], kept_connections(hook, 3)
  hook.stop
end

test "the modes that break off end the connection; :delay keeps it" do
  hook = keeping_receiver(4)
  hook.start
  client = keeping_client
  client.get(hook.url("/1"))
  hook.respond_with(mode: :delay, delay: 0.1, body: "late")
  assert_equal "late", client.post(hook.url("/2"), "{}").body
  # The kept connection closes under a request that was sent: a POST is not
  # sent again (D105), and it did arrive here.
  hook.respond_with(mode: :close_after_request)
  assert_equal "refused", kept_kind { client.post(hook.url("/3"), "{}") }
  assert_equal [1, 1, 1], kept_connections(hook, 3)
  hook.respond_with(body: "x" * 50)
  client.get(hook.url("/4"))
  hook.respond_with(mode: :close_mid_body, body: "x" * 50, after_bytes: 5)
  assert_equal "bad response", kept_kind { client.get(hook.url("/5")) }
  hook.respond_with(mode: :silent)
  short = Cybertrain::HttpClient.new(timeout: 0.2, allow_private: true, keep_alive: true)
  assert_equal "timeout", kept_kind { short.get(hook.url("/6")) }
  hook.respond_with(body: "well again")
  assert_equal "well again", client.get(hook.url("/7")).body
  assert_equal [1, 1, 1, 2, 2, 3, 4], kept_connections(hook, 7)
  hook.stop
  client.close
end

test "a client that asks for close, or speaks HTTP/1.0, is answered and closed" do
  hook = keeping_receiver(3)
  port = hook.start
  sock = TCPSocket.new("127.0.0.1", port)
  sock.write("GET /a HTTP/1.1\r\nHost: x\r\n\r\n")
  assert_nil kept_read_to(sock, "\r\n\r\nok").index("Connection:")
  sock.write("GET /b HTTP/1.1\r\nHost: x\r\nConnection: x-other, Close\r\n\r\n")
  assert_includes kept_read_all(sock), "Connection: close\r\n"
  sock.close
  old = TCPSocket.new("127.0.0.1", port)
  old.write("GET /c HTTP/1.0\r\nConnection: keep-alive\r\n\r\n")
  assert_includes kept_read_all(old), "Connection: close\r\n"
  old.close
  assert_equal [1, 1, 2], kept_connections(hook, 3)
  hook.stop
end

test "requests sent together are answered in order" do
  hook = keeping_receiver
  sock = TCPSocket.new("127.0.0.1", hook.start)
  sock.write("POST /1 HTTP/1.1\r\nContent-Length: 3\r\n\r\nabc" \
             "POST /2 HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n3\r\ndef\r\n0\r\n\r\n" \
             "GET /3 HTTP/1.1\r\nConnection: close\r\n\r\nGET /never HTTP/1.1\r\n\r\n")
  # One response per request, the fourth one never read: three status lines.
  assert_equal 4, kept_read_all(sock).split("HTTP/1.1 200 OK").size
  sock.close
  reqs = hook.received_requests(3)
  hook.stop
  assert_equal 3, hook.received_count
  assert_equal ["/1", "/2", "/3"], reqs.map { |r| r.http_target }
  assert_equal ["abc", "def", ""], reqs.map { |r| r.http_body }
end

test "a request that does not frame ends the connection without an answer" do
  hook = keeping_receiver
  sock = TCPSocket.new("127.0.0.1", hook.start)
  sock.write("GET /1 HTTP/1.1\r\n\r\n")
  assert kept_read_to(sock, "ok").end_with?("\r\n\r\nok")
  sock.write("POST /2 HTTP/1.1\r\nContent-Length: many\r\n\r\n")
  assert_equal "", kept_read(sock)
  sock.close
  hook.stop
  assert_equal 1, hook.received_count
end

test "an idle connection gives way to a waiting client while max allows, not on the last" do
  hook = keeping_receiver(2)
  hook.start
  one = keeping_client
  two = keeping_client
  started = kept_now
  one.get(hook.url("/one"))
  two.get(hook.url("/two"))
  assert kept_now - started < 3.0
  # `two` holds the last connection: a third client does not end it.
  extra = TCPSocket.new("127.0.0.1", hook.port)
  sleep 0.2
  two.get(hook.url("/two/again"))
  assert_equal [1, 2, 2], kept_connections(hook, 3)
  extra.close
  hook.stop
  one.close
  two.close
end

test "stop ends an idle connection at once" do
  hook = keeping_receiver(1, 30.0)
  sock = TCPSocket.new("127.0.0.1", hook.start)
  sock.write("GET /1 HTTP/1.1\r\n\r\n")
  kept_read_to(sock, "ok")
  assert_nil sock.wait_readable(0.2)
  assert hook.serving?
  started = kept_now
  hook.stop
  assert kept_now - started < 2.0
  refute hook.serving?
  assert_equal "", kept_read(sock)
  sock.close
end

Cybertrain::Test.run!
