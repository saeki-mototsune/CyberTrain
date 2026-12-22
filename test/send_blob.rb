require "digest"
require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/middleware/error_pages"

# Controller#send_blob through a real controller action, a Router and
# Test::Client: the headers an untrusted upload is served with, and the body
# bytes arriving intact. cybertrain/controller pulls in the SQLite FFI
# bindings, so take the snapshot from the compiled binary
# (script/regen-snapshot), not from CRuby (spikes/NOTES.md rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

# Every byte value once, then a PNG signature in front: NUL, CR, LF and the
# bytes above 0x7F are what would break a text-minded response writer.
def all_bytes
  out = +"\x89PNG\r\n\x1a\n".b
  i = 0
  while i < 256
    out << i.chr.b
    i += 1
  end
  out
end

BLOB = all_bytes

# The body of a serialized response: everything after the blank line.
def body_of(raw)
  cut = raw.index("\r\n\r\n")
  raw.byteslice(cut + 4, raw.bytesize - cut - 4)
end

def head_of(raw)
  cut = raw.index("\r\n\r\n")
  raw.byteslice(0, cut)
end

class FilesController < Cybertrain::Controller
  def png
    send_blob(BLOB, filename: "photo.png", content_type: "image/png")
  end

  def svg
    send_blob("<svg xmlns='http://www.w3.org/2000/svg' onload='alert(1)'></svg>", filename: "logo.svg", content_type: "image/svg+xml")
  end

  def html
    send_blob("<script>alert(1)</script>", filename: "page.html", content_type: "text/html")
  end

  def claimed
    send_blob(BLOB, filename: "x.png", content_type: "image/png; charset=utf-8")
  end

  # A tampered stored name: quotes, CRLF header injection, a path, non-ASCII.
  def hostile
    send_blob(BLOB, filename: "..\\evil/a\"b\r\nSet-Cookie: x=1\r\n\r\ncafé‮.png", content_type: "image/png")
  end

  def accented
    send_blob(BLOB, filename: "café 日本.png", content_type: "image/png")
  end

  def empty_name
    send_blob("", filename: "", content_type: "application/pdf")
  end

  # An action with a validator of its own (D193).
  def tagged
    return unless stale?(etag: "v1")

    send_blob(BLOB, filename: "photo.png", content_type: "image/png")
  end
end

router = Cybertrain::Router.new
router.get("/png", "png") { |ctx| FilesController.new(ctx).process(:png) { |c| c.png } }
router.get("/svg", "svg") { |ctx| FilesController.new(ctx).process(:svg) { |c| c.svg } }
router.get("/html", "html") { |ctx| FilesController.new(ctx).process(:html) { |c| c.html } }
router.get("/claimed", "claimed") { |ctx| FilesController.new(ctx).process(:claimed) { |c| c.claimed } }
router.get("/hostile", "hostile") { |ctx| FilesController.new(ctx).process(:hostile) { |c| c.hostile } }
router.get("/accented", "accented") { |ctx| FilesController.new(ctx).process(:accented) { |c| c.accented } }
router.get("/empty", "empty") { |ctx| FilesController.new(ctx).process(:empty_name) { |c| c.empty_name } }
router.get("/tagged", "tagged") { |ctx| FilesController.new(ctx).process(:tagged) { |c| c.tagged } }
router.post("/png", "post_png") { |ctx| FilesController.new(ctx).process(:png) { |c| c.png } }

CLIENT_ROUTER = router
CLIENT = Cybertrain::Test::Client.new(router)

def show_headers(res)
  puts "status #{res.status}"
  puts "type #{res.header("Content-Type")}"
  puts "disposition #{res.header("Content-Disposition")}"
  puts "nosniff #{res.header("X-Content-Type-Options")}"
  puts "csp #{res.header("Content-Security-Policy")}"
  puts "cache #{res.header("Cache-Control")}"
end

test "a PNG is served inline with the lock-down headers" do
  res = CLIENT.get("/png")
  show_headers(res)
  assert_equal 200, res.status
  assert_equal "image/png", res.header("Content-Type")
  assert_equal "inline; filename=\"photo.png\"; filename*=UTF-8''photo.png", res.header("Content-Disposition")
  assert_equal "nosniff", res.header("X-Content-Type-Options")
  assert_equal "default-src 'none'; sandbox", res.header("Content-Security-Policy")
  assert_equal "private, max-age=3600", res.header("Cache-Control")
  assert res.performed?
end

test "an SVG is forced to an attachment of unknown type" do
  res = CLIENT.get("/svg")
  show_headers(res)
  assert_equal "application/octet-stream", res.header("Content-Type")
  assert_equal "attachment; filename=\"logo.svg\"; filename*=UTF-8''logo.svg", res.header("Content-Disposition")
  assert_equal "nosniff", res.header("X-Content-Type-Options")
  assert_equal "default-src 'none'; sandbox", res.header("Content-Security-Policy")
end

test "an HTML blob is forced to an attachment of unknown type" do
  res = CLIENT.get("/html")
  show_headers(res)
  assert_equal "application/octet-stream", res.header("Content-Type")
  assert_equal "attachment; filename=\"page.html\"; filename*=UTF-8''page.html", res.header("Content-Disposition")
  assert_equal "<script>alert(1)</script>", res.body
end

test "a type with parameters is not on the inline list" do
  res = CLIENT.get("/claimed")
  show_headers(res)
  assert_equal "application/octet-stream", res.header("Content-Type")
  assert res.header("Content-Disposition").start_with?("attachment;")
end

test "a hostile stored filename makes a safe ASCII header" do
  res = CLIENT.get("/hostile")
  disposition = res.header("Content-Disposition")
  puts "disposition #{disposition}"
  assert disposition.ascii_only?
  refute disposition.include?("\r")
  refute disposition.include?("\n")
  assert_nil res.header("Set-Cookie")
  assert_equal 0, res.cookies.length
  assert_equal 0, res.to_http.scan("\r\nSet-Cookie:").length
  head = head_of(res.to_http)
  assert head.ascii_only?
  # the status line, the seven headers send_blob sets, the X-Frame-Options
  # and Permissions-Policy defaults and Content-Length: nothing injected
  puts "header lines #{head.split("\r\n").length}"
end

test "a non-ASCII filename gets an ASCII fallback and a percent-encoded name" do
  res = CLIENT.get("/accented")
  puts "disposition #{res.header("Content-Disposition")}"
  assert res.header("Content-Disposition").ascii_only?
  assert_includes res.header("Content-Disposition"), "filename*=UTF-8''caf%C3%A9%20%E6%97%A5%E6%9C%AC.png"
end

test "an empty filename falls back to upload" do
  res = CLIENT.get("/empty")
  puts "disposition #{res.header("Content-Disposition")}"
  assert_equal "application/octet-stream", res.header("Content-Type")
  assert_includes res.header("Content-Disposition"), "filename=\"upload\""
  assert_equal "", res.body
end

test "binary body bytes survive to_http intact" do
  res = CLIENT.get("/png")
  assert_equal 264, BLOB.bytesize
  assert_equal 264, res.body.bytesize
  want = Digest::SHA256.hexdigest(BLOB)
  puts "blob sha256 #{want}"
  raw = res.to_http
  tail = body_of(raw)
  puts "wire body bytes #{tail.bytesize}"
  puts "wire body sha256 #{Digest::SHA256.hexdigest(tail)}"
  assert_equal 264, tail.bytesize
  assert_equal want, Digest::SHA256.hexdigest(tail)
  assert_includes head_of(raw), "Content-Length: 264"
  assert head_of(raw).ascii_only?
  assert_equal want, Digest::SHA256.hexdigest(res.body)
end

test "HEAD answers the same headers and Content-Length without the body" do
  res = CLIENT.request("HEAD", "/png")
  assert_equal 200, res.status
  assert_equal "image/png", res.header("Content-Type")
  raw = res.to_http(true)
  puts "head only bytes after blank line #{body_of(raw).bytesize}"
  assert_equal 0, body_of(raw).bytesize
  assert_includes raw, "Content-Length: 264\r\n"
  assert_includes raw, "X-Content-Type-Options: nosniff\r\n"
  assert_includes raw, "Content-Disposition: inline; filename=\"photo.png\""
end

test "send_blob sends exactly one nosniff next to the global defaults" do
  ["/png", "/svg", "/html", "/empty"].each do |path|
    raw = CLIENT.get(path).to_http
    assert_equal 1, raw.scan(/^x-content-type-options:/i).length
    assert_equal 1, raw.scan(/^x-frame-options:/i).length
    assert_includes raw, "X-Content-Type-Options: nosniff\r\n"
    assert_includes raw, "X-Frame-Options: SAMEORIGIN\r\n"
    # send_blob adds the CSP on top of the defaults
    assert_includes raw, "Content-Security-Policy: default-src 'none'; sandbox\r\n"
  end
  puts "nosniff lines #{CLIENT.get("/png").to_http.scan(/^x-content-type-options:/i).length}"
end

# --- ranges and validators (docs/design.md D193) ---------------------------

def ranged(path, range, extra = {})
  headers = { "Range" => range }
  extra.each { |k, v| headers[k] = v }
  CLIENT.get(path, headers)
end

# The bytes [first, last] of BLOB, wrapped in the headers of a 206.
def assert_part(first, last, res)
  assert_equal 206, res.status
  assert_equal "bytes #{first}-#{last}/264", res.header("Content-Range")
  assert_equal Digest::SHA256.hexdigest(BLOB.byteslice(first, last - first + 1)), Digest::SHA256.hexdigest(res.body)
  assert_equal last - first + 1, res.body.bytesize
  assert_includes head_of(res.to_http), "Content-Length: #{last - first + 1}"
  assert_locked_down res
end

def assert_locked_down(res)
  assert_equal "nosniff", res.header("X-Content-Type-Options")
  assert_equal "default-src 'none'; sandbox", res.header("Content-Security-Policy")
  assert res.header("Cache-Control").start_with?("private, ")
  assert_equal "bytes", res.header("Accept-Ranges")
end

def assert_whole(res)
  assert_equal 200, res.status
  assert_nil res.header("Content-Range")
  assert_equal 264, res.body.bytesize
  assert_locked_down res
end

def assert_unsatisfiable(size, res)
  assert_equal 416, res.status
  assert_equal "bytes */#{size}", res.header("Content-Range")
  assert_equal "", res.body
  assert_equal "private, no-store", res.header("Cache-Control")
  assert_nil res.header("Content-Disposition")
  assert_nil res.header("ETag")
  assert_locked_down res
end

test "one byte range is answered 206 with exactly those bytes" do
  assert_part 0, 0, ranged("/png", "bytes=0-0")
  assert_part 263, 263, ranged("/png", "bytes=263-263")
  # From the last signature byte over NUL, CR and LF.
  assert_part 7, 40, ranged("/png", "bytes=7-40")
  assert_part 200, 263, ranged("/png", "bytes=200-")
  assert_part 0, 263, ranged("/png", "bytes=0-")
  assert_part 254, 263, ranged("/png", "bytes=-10")
  # An end past the size, a suffix longer than the file.
  assert_part 260, 263, ranged("/png", "bytes=260-9999")
  assert_part 0, 263, ranged("/png", "bytes=-9999")
  assert_part 1, 2, ranged("/png", "Bytes=0001-0002")
  res = ranged("/png", "bytes=100-109")
  assert_equal "image/png", res.header("Content-Type")
  assert_equal "inline; filename=\"photo.png\"; filename*=UTF-8''photo.png", res.header("Content-Disposition")
  puts head_of(res.to_http)
end

test "a slice of a file that is not an image stays an attachment" do
  res = ranged("/html", "bytes=0-7")
  assert_equal 206, res.status
  assert_equal "<script>", res.body
  assert_equal "application/octet-stream", res.header("Content-Type")
  assert res.header("Content-Disposition").start_with?("attachment;")
end

test "a range past the end is answered 416 with the size and no bytes" do
  assert_unsatisfiable 264, ranged("/png", "bytes=264-")
  assert_unsatisfiable 264, ranged("/png", "bytes=264-300")
  assert_unsatisfiable 264, ranged("/png", "bytes=-0")
  assert_unsatisfiable 0, ranged("/empty", "bytes=0-0")
  assert_unsatisfiable 0, ranged("/empty", "bytes=0-")
  assert_unsatisfiable 0, ranged("/empty", "bytes=-1")
  puts head_of(ranged("/png", "bytes=264-").to_http)
end

test "positions past 2**63-1 do not raise" do
  huge = "9" * 40
  assert_part 5, 263, ranged("/png", "bytes=5-#{huge}")
  assert_part 0, 263, ranged("/png", "bytes=-#{huge}")
  assert_part 3, 4, ranged("/png", "bytes=#{"0" * 40}3-#{"0" * 40}4")
  assert_unsatisfiable 264, ranged("/png", "bytes=#{huge}-")
  assert_unsatisfiable 264, ranged("/png", "bytes=#{huge}-#{huge}")
  assert_whole ranged("/png", "bytes=#{huge}-5")
end

test "a malformed range, another unit and several ranges get the whole file" do
  ["bytes=5-4", "bytes=-", "bytes=", "bytes", "bytes=5", "bytes=a-b", "bytes=1-b", "bytes=+1-2", "bytes=1--2",
   "bytes= 1-2", "bytes=1 - 2", "items=0-1", "bytes=0-1,5-6", "bytes=0-1, -1", "bytes=-1,-2", ""].each do |range|
    assert_whole ranged("/png", range)
  end
  assert_equal 200, ranged("/empty", "bytes=x").status
end

test "Range is for GET alone" do
  head = CLIENT.request("HEAD", "/png", "", { "Range" => "bytes=0-0" })
  assert_whole head
  assert_includes head.to_http(true), "Content-Length: 264\r\n"
  assert_equal 200, CLIENT.request("HEAD", "/png", "", { "Range" => "bytes=999-" }).status
  assert_whole CLIENT.post("/png", {}, { "Range" => "bytes=0-0" })
end

test "the ETag is strong and changes with the bytes, the type and the name" do
  tag = CLIENT.get("/png").header("ETag").to_s
  puts "etag #{tag}"
  assert_equal 34, tag.bytesize
  assert tag.start_with?("\"")
  assert_equal tag, CLIENT.get("/png").header("ETag")
  assert_equal tag, ranged("/png", "bytes=0-0").header("ETag")
  tags = ["/png", "/svg", "/html", "/claimed", "/accented", "/empty"].map { |path| CLIENT.get(path).header("ETag").to_s }
  assert_equal 6, tags.uniq.size
end

test "If-None-Match is answered 304 without a body, before Range is looked at" do
  tag = CLIENT.get("/png").header("ETag").to_s
  [tag, "W/#{tag}", "\"x\", #{tag}", "*"].each do |listed|
    res = CLIENT.get("/png", { "If-None-Match" => listed })
    assert_equal 304, res.status
    assert_equal "", res.body
    assert_equal tag, res.header("ETag")
    assert_equal "private, max-age=3600", res.header("Cache-Control")
    assert_locked_down res
  end
  assert_equal 304, CLIENT.request("HEAD", "/png", "", { "If-None-Match" => tag }).status
  assert_equal 304, ranged("/png", "bytes=0-0", { "If-None-Match" => tag }).status
  assert_equal 304, ranged("/png", "bytes=999-", { "If-None-Match" => tag }).status
  puts head_of(CLIENT.get("/png", { "If-None-Match" => tag }).to_http)
  assert_whole CLIENT.get("/png", { "If-None-Match" => "\"x\"" })
  # An asterisk inside a quoted tag is part of that tag.
  assert_whole CLIENT.get("/png", { "If-None-Match" => "\"a,*,b\"" })
  assert_part 0, 0, ranged("/png", "bytes=0-0", { "If-None-Match" => "\"x\"" })
  assert_whole CLIENT.post("/png", {}, { "If-None-Match" => tag })
end

test "If-Range keeps the range only for the same strong ETag" do
  tag = CLIENT.get("/png").header("ETag").to_s
  assert_part 1, 3, ranged("/png", "bytes=1-3", { "If-Range" => tag })
  ["\"x\"", "W/#{tag}", "Tue, 22 Dec 2026 00:00:00 GMT", tag.delete("\"")].each do |condition|
    assert_whole ranged("/png", "bytes=1-3", { "If-Range" => condition })
  end
  # The whole file, not a 416, when the file changed.
  assert_whole ranged("/png", "bytes=999-", { "If-Range" => "\"x\"" })
  assert_whole CLIENT.get("/png", { "If-Range" => tag })
end

test "an ETag the action set with stale? is kept" do
  res = CLIENT.get("/tagged")
  tag = res.header("ETag").to_s
  assert_whole res
  assert tag.start_with?("W/")
  assert_equal 304, CLIENT.get("/tagged", { "If-None-Match" => tag }).status
  assert_part 0, 1, ranged("/tagged", "bytes=0-1")
  # A weak tag proves nothing about the bytes.
  assert_whole ranged("/tagged", "bytes=0-1", { "If-Range" => tag })
end

test "the error pages leave 206, 304 and a 416 without a page alone" do
  client = Cybertrain::Test::Client.new(Cybertrain::ErrorPages.new(CLIENT_ROUTER, "test/fixtures/no_such_public"))
  tag = client.get("/png").header("ETag").to_s
  assert_part 0, 9, client.get("/png", { "Range" => "bytes=0-9" })
  assert_equal 304, client.get("/png", { "If-None-Match" => tag }).status
  assert_unsatisfiable 264, client.get("/png", { "Range" => "bytes=264-" })
end

Cybertrain::Test.run!
