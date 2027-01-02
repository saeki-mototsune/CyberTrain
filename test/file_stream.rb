# A file above FileResponse::HELD_IN_MEMORY sent over a socket (docs/design.md
# D271, docs/http-contract.md): a real Server on an ephemeral port, read by raw
# TCPSockets. cybertrain/file_writer.rb reopens spinel-http's Response, Sink and
# BodyWriter for it, so this is what a new spinel-http has to pass: the length
# and the framing over HTTP/1.0, 1.1 and HTTP/2, HEAD, a range, a file that
# becomes shorter, other streams left as they were, and non-ASCII text in the
# headers and the body beside bytes that are no text. The headers and the
# conditions are test/send_file.rb's.
require "fileutils"
require "socket"
require "stringio"
require "cybertrain/file_response"
require "cybertrain/http/server"
require "cybertrain/test"
require "spinel-http/http2"
require_relative "support/log_capture"

DIR = "/tmp/cybertrain-file-stream-#{Process.pid}"
FileUtils.mkdir_p(DIR)
# Longer than the socket's buffers and one HTTP/2 window; no piece is like
# another.
WHOLE = (0...150_000).map { |i| (i + 100_000).to_s }.join.b
File.binwrite("#{DIR}/large.bin", WHOLE)
# Small enough to be held in the memory, and no UTF-8.
BYTES = "\x89PNG\xff\xfe\x00".b
File.binwrite("#{DIR}/small.bin", BYTES)
NAMED = "attachment; filename=\"報告.zip\""
PAGE = "<p>こんにちは</p>"
# What is left of a file that becomes shorter.
LEFT = 500_000

class TwoChunks < Cybertrain::BodyWriter
  def write_body(sink)
    sink.write("one")
    sink.write("two")
    nil
  end
end

class FileStreamHandler < Cybertrain::HttpHandler
  def call(request)
    response = Cybertrain::Response.new
    case request.path
    when "/large" then answer(request, response, "large.bin")
    when "/large-named" then answer(request, response, "large.bin", NAMED)
    when "/small-named" then answer(request, response, "small.bin", NAMED)
    when "/page"
      response.set_header("X-Title", "題名")
      response.body = PAGE
    when "/shorter"
      # Between the head, which has the length, and the bytes.
      File.binwrite("#{DIR}/shorter.bin", WHOLE)
      answer(request, response, "shorter.bin")
      File.truncate("#{DIR}/shorter.bin", LEFT)
    when "/stream" then response.body_writer = TwoChunks.new
    else response.body = "plain"
    end
    response
  end

  def answer(request, response, name, disposition = "attachment")
    Cybertrain::FileResponse.send_path(request, response, "#{DIR}/#{name}", "application/zip", disposition, 200)
  end
end

LOG = StringIO.new
SERVER = Cybertrain::Server.new(FileStreamHandler.new, port: 0, read_timeout: 2, stream_write_timeout: 5,
                                logger: Cybertrain::Logger.new(LOG, :info))
SERVER.start

def read_some(sock)
  sock.readpartial(65_536)
rescue EOFError, Errno::ECONNRESET
  ""
end

# Everything the server sends until it closes (bounded waits, rule 20).
def exchange(raw)
  sock = TCPSocket.new("127.0.0.1", SERVER.port)
  sock.write(raw)
  out = "".b
  while true
    break if sock.wait_readable(5).nil?

    chunk = read_some(sock)
    break if chunk.empty?

    out << chunk
  end
  sock.close
  out
end

def get(path, more = "") = exchange("GET #{path} HTTP/1.1\r\nHost: t\r\n#{more}\r\n")

def head_lines(raw) = raw.byteslice(0, raw.byteindex("\r\n\r\n").to_i).to_s.split("\r\n")

def body_of(raw)
  from = raw.byteindex("\r\n\r\n").to_i + 4
  raw.byteslice(from, raw.bytesize - from).to_s
end

def named(lines, name) = lines.count { |line| line.downcase.start_with?("#{name}:") }

test "the whole file goes out unframed, with its length" do
  ["1.1", "1.0"].each do |version|
    raw = exchange("GET /large HTTP/#{version}\r\nHost: t\r\n\r\n")
    lines = head_lines(raw)
    assert_equal "HTTP/1.1 200 OK", lines[0]
    assert_includes lines, "Content-Length: #{WHOLE.bytesize}"
    assert_equal 1, named(lines, "content-length")
    assert_equal 0, named(lines, "transfer-encoding")
    assert_includes lines, "Connection: close"
    assert_equal WHOLE.bytesize, body_of(raw).bytesize
    assert body_of(raw) == WHOLE
  end
end

test "HEAD has the length and no byte" do
  raw = exchange("HEAD /large HTTP/1.1\r\nHost: t\r\n\r\n")
  assert_includes head_lines(raw), "Content-Length: #{WHOLE.bytesize}"
  assert_equal "", body_of(raw)
end

test "a range is its bytes and their length" do
  raw = get("/large", "Range: bytes=100001-500000\r\n")
  lines = head_lines(raw)
  assert_equal "HTTP/1.1 206 Partial Content", lines[0]
  assert_includes lines, "Content-Range: bytes 100001-500000/#{WHOLE.bytesize}"
  assert_includes lines, "Content-Length: 400000"
  assert body_of(raw) == WHOLE.byteslice(100_001, 400_000)
end

test "a file that becomes shorter ends the connection early and is logged" do
  raw = get("/shorter")
  assert_includes head_lines(raw), "Content-Length: #{WHOLE.bytesize}"
  assert_equal LEFT, body_of(raw).bytesize
  assert_logged LOG.string, "ERROR", "stream error: IOError: send_file: #{DIR}/shorter.bin has become shorter while it was sent"
  assert_equal "plain", body_of(get("/plain", "Connection: close\r\n"))
end

test "a stream without a length is chunked as before" do
  raw = get("/stream")
  assert_includes head_lines(raw), "Transfer-Encoding: chunked"
  assert_equal 0, named(head_lines(raw), "content-length")
  assert_equal "3\r\none\r\n3\r\ntwo\r\n0\r\n\r\n", body_of(raw)
end

test "non-ASCII text in a header, beside a UTF-8 page and a file's bytes" do
  page = get("/page", "Connection: close\r\n")
  assert_includes head_lines(page), "X-Title: 題名".b
  assert body_of(page) == PAGE.b
  small = get("/small-named", "Connection: close\r\n")
  assert_includes head_lines(small), "Content-Disposition: #{NAMED}".b
  assert body_of(small) == BYTES
  large = get("/large-named")
  assert_includes head_lines(large), "Content-Disposition: #{NAMED}".b
  assert_includes head_lines(large), "Content-Length: #{WHOLE.bytesize}"
  assert body_of(large) == WHOLE
end

# What stream 1 got over HTTP/2 with prior knowledge.
class H2Answer
  attr_reader :fields, :data, :ending

  def initialize(fields, data, ending)
    @fields = fields
    @data = data
    @ending = ending
  end
end

def h2_length(buf) = (buf.getbyte(0).to_i << 16) | (buf.getbyte(1).to_i << 8) | buf.getbyte(2).to_i

# `ending` is "end", "reset", or "closed" when nothing ended the stream. The
# windows are opened wide at once, so no WINDOW_UPDATE follows.
def h2_ask(method, path)
  h2 = SpinelHttp::Http2Session
  sock = TCPSocket.new("127.0.0.1", SERVER.port)
  block = SpinelHttp::HpackEncoder.new.hpack_encode([":method", method, ":scheme", "http", ":path", path, ":authority", "t"])
  sock.write(h2::PREFACE + h2.frame(h2::SETTINGS, 0, 0, "\x00\x04\x00\x7f\xff\xff".b) +
             h2.frame(h2::WINDOW_UPDATE, 0, 0, "\x00\x7f\xff\xff".b) + h2.frame(h2::HEADERS, 5, 1, block))
  decoder = SpinelHttp::HpackDecoder.new(4096)
  fields = +""
  data = "".b
  buf = "".b
  ending = ""
  while ending.empty?
    if buf.bytesize < 9 || buf.bytesize < 9 + h2_length(buf)
      chunk = sock.wait_readable(5).nil? ? "" : read_some(sock)
      ending = "closed" if chunk.empty?
      buf << chunk
      next
    end
    len = h2_length(buf)
    type = buf.getbyte(3).to_i
    flags = buf.getbyte(4).to_i
    stream = h2.u31(buf, 5)
    payload = buf.byteslice(9, len).to_s
    buf = buf.byteslice(9 + len, buf.bytesize - 9 - len).to_s
    if stream == 0
      sock.write(h2.frame(h2::SETTINGS, 1, 0, "")) if type == h2::SETTINGS && (flags & 1) == 0
      next
    end
    if type == h2::HEADERS
      list = decoder.hpack_decode(payload, 1_000_000)
      i = 0
      while i < list.size
        fields << "#{list[i]}: #{list[i + 1]}\n"
        i += 2
      end
    elsif type == h2::DATA
      data << payload
    end
    ending = "reset" if type == h2::RST_STREAM
    ending = "end" if ending.empty? && (flags & 1) != 0
  end
  sock.close
  H2Answer.new(fields, data, ending)
end

test "over HTTP/2: the length and the bytes, HEAD, and a stream reset for a file that becomes shorter" do
  whole = h2_ask("GET", "/large")
  assert_equal "end", whole.ending
  assert_includes whole.fields, "content-length: #{WHOLE.bytesize}\n"
  assert whole.data == WHOLE
  head = h2_ask("HEAD", "/large")
  assert_equal "end", head.ending
  assert_includes head.fields, "content-length: #{WHOLE.bytesize}\n"
  assert_equal 0, head.data.bytesize
  short = h2_ask("GET", "/shorter")
  assert_equal "reset", short.ending
  assert_equal LEFT, short.data.bytesize
  stream = h2_ask("GET", "/stream")
  refute stream.fields.include?("content-length"), stream.fields
  assert_equal "onetwo", stream.data
end

test "over HTTP/2: non-ASCII text in a header, beside a UTF-8 page and a file's bytes" do
  page = h2_ask("GET", "/page")
  assert_equal "end", page.ending
  assert_includes page.fields.b, "x-title: 題名\n".b
  assert page.data == PAGE.b
  small = h2_ask("GET", "/small-named")
  assert_equal "end", small.ending
  assert_includes small.fields.b, "content-disposition: #{NAMED}\n".b
  assert small.data == BYTES
  large = h2_ask("GET", "/large-named")
  assert_equal "end", large.ending
  assert_includes large.fields.b, "content-disposition: #{NAMED}\n".b
  assert large.data == WHOLE
end

test "the connection count returns to zero" do
  tries = 0
  while SERVER.open_connections > 0 && tries < 100
    sleep 0.05
    tries += 1
  end
  assert_equal 0, SERVER.open_connections
  SERVER.stop
end

Cybertrain::Test.run!
FileUtils.rm_r(DIR)
