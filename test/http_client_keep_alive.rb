# Cybertrain::HttpClient with `keep_alive: true` (docs/design.md D105)
# against a server on 127.0.0.1 that counts the connections it accepts and
# the requests it reads, so a test can say that the second request went on
# the first connection. The server is scripted per test: how many requests
# it answers on one connection, the one request it reads and drops (closing
# the connection without an answer), and the one it holds unanswered.
# Every wait the server makes is bounded; ports and timings are never
# printed. Nothing here needs TLS: the TLS stream's idle check is compiled
# in test/http_client.rb's program.
require "socket"
require "cybertrain/http_client"
require "cybertrain/test"

# A server that answers each request with `response` (its head alone for a
# HEAD) and closes a connection after `per_connection` requests (0: when the
# client does). One thread, one connection at a time: the client under test
# makes one request at a time. Request `drop_at` (counted from 1 over all
# connections; 0: none) is read and its connection closed unanswered;
# request `hold_at` is read and left unanswered until the client closes.
class KeepServer
  attr_reader :keep_port, :accepted, :closed

  def initialize(response, per_connection)
    @listener = TCPServer.new("127.0.0.1", 0)
    @keep_port = @listener.addr[1]
    @response = response
    head_end = response.index("\r\n\r\n")
    @response_head = head_end.nil? ? response : response.byteslice(0, head_end + 4)
    @per_connection = per_connection
    @accepted = 0
    @closed = 0
    @heads = Array.new(0) { "" }
    @drop_at = 0
    @hold_at = 0
    @delay = 0.0
    @running = true
  end

  def drop_request(n)
    @drop_at = n
    self
  end

  def hold_request(n)
    @hold_at = n
    self
  end

  # Every answer waits `seconds` first.
  def delay(seconds)
    @delay = seconds
    self
  end

  def start
    listener = @listener
    @thread = Thread.new { serve(listener) }
    self
  end

  def url(path)
    "http://127.0.0.1:#{@keep_port}#{path}"
  end

  # The request heads read so far, in order.
  def heads
    @heads
  end

  def serve(listener)
    waited = 0
    while @running && waited < 100
      if listener.wait_readable(0.1).nil?
        waited += 1
        next
      end
      waited = 0
      sock = listener.accept
      @accepted += 1
      serve_connection(sock)
      sock.close unless sock.closed?
      @closed += 1
    end
    listener.close
    nil
  rescue IOError, SystemCallError
    nil
  end

  # Requests on one connection until the client closes it, or the script
  # says to close it.
  def serve_connection(sock)
    buf = String.new
    served = 0
    while @running
      head_end = buf.index("\r\n\r\n")
      if head_end.nil?
        return nil unless KeepServer.read_more(sock, buf)

        next
      end
      head = buf.byteslice(0, head_end + 4)
      length = KeepServer.content_length(head)
      while buf.bytesize < head_end + 4 + length
        return nil unless KeepServer.read_more(sock, buf)
      end
      rest = buf.byteslice(head_end + 4 + length, buf.bytesize - head_end - 4 - length)
      buf = String.new
      buf << rest
      @heads << head
      number = @heads.size
      return nil if number == @drop_at
      if number == @hold_at
        KeepServer.read_more(sock, buf) # until the client gives up and closes
        return nil
      end

      sleep(@delay) if @delay > 0.0
      sock.write(head.start_with?("HEAD ") ? @response_head : @response)
      served += 1
      return nil if @per_connection > 0 && served >= @per_connection
    end
    nil
  rescue IOError, SystemCallError
    nil
  end

  # Appends what the client sent next; false at end of stream or after
  # five seconds of silence.
  def self.read_more(sock, buf)
    return false if sock.wait_readable(5).nil?

    buf << sock.readpartial(16_384)
    true
  rescue IOError, SystemCallError
    false
  end

  def self.content_length(head)
    lines = head.split("\r\n")
    i = 0
    while i < lines.size
      line = lines[i]
      return line.byteslice(15, line.bytesize - 15).strip.to_i if line.downcase.start_with?("content-length:")

      i += 1
    end
    0
  end

  def finish
    @running = false
    @thread.join(5)
    nil
  end
end

# What a request ended with: "ok <status>" or the error's kind, and the
# message (rescue in a method taking the block as a Proc: NOTES rules 32,
# 47).
class HttpClientKeepAliveOutcome
  attr_reader :kind, :text

  def initialize(kind, text)
    @kind = kind
    @text = text
  end
end

def outcome(&action)
  begin
    res = action.call
    return HttpClientKeepAliveOutcome.new("ok #{res.status}", res.body)
  rescue Cybertrain::HttpClient::TimeoutError => e
    return HttpClientKeepAliveOutcome.new("timeout", e.message)
  rescue Cybertrain::HttpClient::RefusedError => e
    return HttpClientKeepAliveOutcome.new("refused", e.message)
  rescue Cybertrain::HttpClient::TooLargeError => e
    return HttpClientKeepAliveOutcome.new("too large", e.message)
  rescue Cybertrain::HttpClient::BadResponseError => e
    return HttpClientKeepAliveOutcome.new("bad response", e.message)
  rescue ArgumentError => e
    return HttpClientKeepAliveOutcome.new("argument", e.message)
  end
  HttpClientKeepAliveOutcome.new("none", "")
end

def keep_client(timeout = 2, deadline = 5, max_body = 1_048_576)
  Cybertrain::HttpClient.new(timeout: timeout, deadline: deadline, max_body: max_body, allow_private: true,
                             keep_alive: true)
end

# Waits (at most 5 s) until the server has closed `count` connections, so
# its FIN has reached the client's socket.
def wait_closed(srv, count)
  tries = 0
  while srv.closed < count && tries < 500
    sleep(0.01)
    tries += 1
  end
  nil
end

OK_2 = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\n\r\nok"

test "the defaults keep nothing and say Connection: close" do
  client = Cybertrain::HttpClient.new(allow_private: true)
  refute client.keep_alive
  assert_equal 1, client.pool_size
  srv = KeepServer.new(OK_2, 0).start
  first = client.get(srv.url("/a"))
  second = client.get(srv.url("/b"))
  wait_closed(srv, 2)
  srv.finish
  assert_equal "ok", first.body
  assert_equal "ok", second.body
  assert_equal 2, srv.accepted
  assert_equal 2, srv.heads.size
  assert_includes srv.heads[0], "Connection: close\r\n"
  assert_equal 0, client.idle_count
end

test "a second request to the same origin goes on the first connection" do
  client = keep_client
  assert client.keep_alive
  srv = KeepServer.new(OK_2, 0).start
  first = client.post(srv.url("/orders"), "{\"n\":1}", content_type: "application/json")
  assert_equal 1, client.idle_count
  second = client.post(srv.url("/orders"), "{\"n\":2}", content_type: "application/json")
  pieces = Array.new(0) { "" }
  third = client.get(srv.url("/stream")) { |chunk| pieces << chunk }
  assert_equal 1, srv.accepted
  assert_equal 3, srv.heads.size
  assert_equal "ok", first.body
  assert_equal "ok", second.body
  assert_equal "", third.body
  assert_equal "ok", pieces.join
  assert_nil srv.heads[0].index("Connection:")
  assert_includes srv.heads[1], "POST /orders HTTP/1.1\r\n"
  assert_includes srv.heads[1], "Content-Length: 7\r\n"
  assert_equal 1, client.idle_count
  # close closes the kept connection: the server sees the end of it.
  client.close
  assert_equal 0, client.idle_count
  wait_closed(srv, 1)
  assert_equal 1, srv.closed
  # The client stays usable after close, on a new connection.
  again = client.get(srv.url("/again"))
  assert_equal "ok", again.body
  assert_equal 2, srv.accepted
  client.close
  srv.finish
end

test "a chunked body and a HEAD keep the connection" do
  client = keep_client
  srv = KeepServer.new("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nhi\r\n0\r\n\r\n", 0).start
  first = client.get(srv.url("/"))
  head = client.request("HEAD", srv.url("/"))
  second = client.get(srv.url("/"))
  assert_equal "hi", first.body
  assert_equal 200, head.status
  assert_equal "", head.body
  assert_equal "hi", second.body
  assert_equal 1, srv.accepted
  client.close
  srv.finish
end

test "a connection is not kept after Connection: close, HTTP/1.0 or a body read to the end" do
  closing = KeepServer.new("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 2\r\n\r\nok", 0).start
  old = KeepServer.new("HTTP/1.0 200 OK\r\nContent-Length: 2\r\n\r\nok", 0).start
  unframed = KeepServer.new("HTTP/1.1 200 OK\r\n\r\nto the end", 1).start
  client = keep_client
  client.get(closing.url("/"))
  client.get(closing.url("/"))
  client.get(old.url("/"))
  client.get(old.url("/"))
  body = client.get(unframed.url("/")).body
  client.get(unframed.url("/"))
  assert_equal 0, client.idle_count
  assert_equal "to the end", body
  closing.finish
  old.finish
  unframed.finish
  assert_equal 2, closing.accepted
  assert_equal 2, old.accepted
  assert_equal 2, unframed.accepted
end

test "one connection is kept per origin" do
  a = KeepServer.new(OK_2, 0).start
  b = KeepServer.new(OK_2, 0).start
  client = keep_client
  client.get(a.url("/"))
  client.get(b.url("/"))
  client.get(a.url("/"))
  client.get(b.url("/"))
  assert_equal 2, client.idle_count
  assert_equal 1, a.accepted
  assert_equal 1, b.accepted
  client.close
  a.finish
  b.finish
end

test "a kept connection the server has closed is replaced before sending" do
  # The server closes each connection after one answer, without saying so
  # (an idle timeout): the client notices before it writes, so even a POST
  # goes, once, on a new connection.
  srv = KeepServer.new(OK_2, 1).start
  client = keep_client
  first = client.post(srv.url("/orders"), "1", content_type: "text/plain")
  wait_closed(srv, 1)
  second = outcome { client.post(srv.url("/orders"), "2", content_type: "text/plain") }
  assert_equal "ok", first.body
  assert_equal "ok 200", second.kind
  assert_equal 2, srv.accepted
  assert_equal 2, srv.heads.size
  client.close
  srv.finish
end

test "a POST whose kept connection closes before the answer is not sent again" do
  srv = KeepServer.new(OK_2, 0).drop_request(2).start
  client = keep_client
  client.post(srv.url("/orders"), "1", content_type: "text/plain")
  dropped = outcome { client.post(srv.url("/orders"), "2", content_type: "text/plain") }
  assert_equal "refused", dropped.kind
  assert_includes dropped.text, "a POST is not sent again"
  assert_includes dropped.text, "127.0.0.1:#{srv.keep_port}"
  assert_nil dropped.text.index("/orders")
  assert_equal 0, client.idle_count
  assert_equal 1, srv.accepted
  assert_equal 2, srv.heads.size
  srv.finish
end

test "a GET whose kept connection closes before the answer goes once more on a new one" do
  srv = KeepServer.new(OK_2, 0).drop_request(2).start
  client = keep_client
  client.get(srv.url("/a"))
  again = outcome { client.get(srv.url("/b")) }
  assert_equal "ok 200", again.kind
  assert_equal 2, srv.accepted
  assert_equal 3, srv.heads.size
  assert_includes srv.heads[1], "GET /b HTTP/1.1\r\n"
  assert_includes srv.heads[2], "GET /b HTTP/1.1\r\n"
  client.close
  srv.finish
end

test "timeout and max_body mean the same on a kept connection, and close it" do
  srv = KeepServer.new(OK_2, 0).hold_request(2).start
  client = keep_client(0.3, 5)
  client.get(srv.url("/"))
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  held = outcome { client.get(srv.url("/")) }
  waited = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  assert_equal "timeout", held.kind
  assert_includes held.text, "reading timed out after 0.3s"
  assert waited < 2.0
  assert_equal 0, client.idle_count
  srv.finish
  assert_equal 1, srv.accepted

  big = KeepServer.new("HTTP/1.1 200 OK\r\nContent-Length: 3000\r\n\r\n#{"x" * 3000}", 0).start
  small = keep_client(2, 5, 1000)
  large = outcome { small.get(big.url("/")) }
  assert_equal "too large", large.kind
  assert_equal 0, small.idle_count
  big.finish
end

test "timeout: and deadline: of a call apply on a kept connection, to that call only" do
  # A timeout closes its connection, so each of the two that time out has a
  # request before it that opens the connection they share: the 2nd request
  # goes on the 1st's connection, the 4th on the 3rd's.
  srv = KeepServer.new(OK_2, 0).hold_request(2).start
  client = keep_client(4, 5)
  first = client.get(srv.url("/"), deadline: 3)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  short = outcome { client.post(srv.url("/"), "{}", deadline: 0.3) }
  short_waited = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  assert_equal "ok", first.body
  assert_equal "timeout", short.kind
  assert_includes short.text, "the 0.3s deadline passed"
  assert short_waited >= 0.25
  assert short_waited < 2.0
  assert_equal 1, srv.accepted

  srv.hold_request(4)
  client.get(srv.url("/"))
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  long = outcome { client.post(srv.url("/"), "{}", deadline: 0.9) }
  long_waited = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  assert_equal "timeout", long.kind
  assert_includes long.text, "the 0.9s deadline passed"
  assert long_waited >= 0.85
  assert long_waited < 3.0
  assert_equal 2, srv.accepted

  srv.hold_request(6)
  client.get(srv.url("/"))
  waiting = outcome { client.get(srv.url("/"), timeout: 0.2) }
  assert_equal "timeout", waiting.kind
  assert_includes waiting.text, "reading timed out after 0.2s"
  assert_equal 3, srv.accepted

  # The client's own values are what they were.
  assert_equal 4.0, client.timeout
  assert_equal 5.0, client.deadline
  srv.finish
end

# One request with limits of its own, on a thread: the main thread reads
# what it ended with after the join.
class LimitedCall
  attr_reader :call_text, :call_seconds

  def initialize(client, url, per_wait, whole)
    @call_client = client
    @call_url = url
    @call_timeout = per_wait
    @call_deadline = whole
    @call_text = ""
    @call_seconds = 0.0
  end

  def call_start
    @call_thread = Thread.new { call_run }
    self
  end

  def call_run
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @call_text = call_message
    @call_seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    nil
  end

  # The TimeoutError's message (not `outcome`: a class of a bundled test
  # cannot call the file's top-level methods).
  def call_message
    @call_client.get(@call_url, timeout: @call_timeout, deadline: @call_deadline)
    "answered"
  rescue Cybertrain::HttpClient::TimeoutError => e
    e.message
  end

  def call_join
    @call_thread.join(5)
    nil
  end
end

# Two threads on one client. The long call is redirected after 0.5 s to a
# server that never answers, so it reads its limits again while the short
# one, started at 0.1 s, is waiting: limits kept on the client would be the
# short call's by then. Both end on a kept connection. Answers the two
# calls, long first.
def limits_at_once(long_wait, long_whole, short_wait, short_whole)
  a = KeepServer.new(OK_2, 0).hold_request(2).start
  b = KeepServer.new(OK_2, 0).hold_request(2).start
  hop = KeepServer.new("HTTP/1.1 302 Found\r\nLocation: #{a.url("/")}\r\nContent-Length: 0\r\n\r\n", 0).delay(0.5).start
  client = Cybertrain::HttpClient.new(timeout: 4, deadline: 5, allow_private: true, keep_alive: true, redirects: 1)
  client.get(a.url("/"))
  client.get(b.url("/"))
  long = LimitedCall.new(client, hop.url("/"), long_wait, long_whole).call_start
  sleep(0.1)
  short = LimitedCall.new(client, b.url("/"), short_wait, short_whole).call_start
  short.call_join
  long.call_join
  a.finish
  b.finish
  hop.finish
  assert_equal 1, a.accepted
  assert_equal 1, b.accepted
  [long, short]
end

test "threads sharing a client each have the limits of their own call" do
  waits = limits_at_once(1.5, 4.0, 1.0, 4.0)
  assert_includes waits[0].call_text, "timed out after 1.5s"
  assert_includes waits[1].call_text, "timed out after 1s"
  assert waits[0].call_seconds >= 1.95
  assert waits[1].call_seconds >= 0.95

  deadlines = limits_at_once(3.0, 1.5, 3.0, 1.0)
  assert_includes deadlines[0].call_text, "the 1.5s deadline passed"
  assert_includes deadlines[1].call_text, "the 1s deadline passed"
  assert deadlines[0].call_seconds >= 1.45
  assert deadlines[1].call_seconds >= 0.95
end

test "pool_size must be at least 1" do
  bad = outcome { Cybertrain::HttpClient.new(keep_alive: true, pool_size: 0).get("http://127.0.0.1:1/") }
  assert_equal "argument", bad.kind
  assert_equal "pool_size must be at least 1", bad.text
  assert_equal 3, Cybertrain::HttpClient.new(keep_alive: true, pool_size: 3).pool_size
end

Cybertrain::Test.run!
