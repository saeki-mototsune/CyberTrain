# Cybertrain::PublicFiles: the application's public/ files held in the
# binary. The table itself, then what reads it before the disk: Static,
# ErrorPages and Assets.load_kept. The disk's public/ is a scratch one: the
# table stands for the root "public", which is relative, so the program
# changes into the scratch directory.
require "stringio"
require "tmpdir"
require "cybertrain/public_files"
require "cybertrain/assets"
require "cybertrain/logger"
require "cybertrain/middleware/error_pages"
require "cybertrain/middleware/static"
require "cybertrain/router"
require "cybertrain/test"
require_relative "support/file_tree"

HOME_DIR = Dir.pwd
SCRATCH = Dir.mktmpdir("cybertrain-public-files")
FileTree.make_dirs("#{SCRATCH}/public/assets")
FileTree.make_dirs("#{SCRATCH}/public/docs")
FileTree.make_dirs("#{SCRATCH}/other")
File.write("#{SCRATCH}/secret.txt", "top secret")
File.write("#{SCRATCH}/public/robots.txt", "robots on disk")
File.write("#{SCRATCH}/public/disk.txt", "only on disk")
File.write("#{SCRATCH}/public/docs/index.html", "docs on disk")
File.write("#{SCRATCH}/public/404.html", "404 on disk")
File.write("#{SCRATCH}/public/422.html", "422 on disk")
File.write("#{SCRATCH}/public/assets/.manifest", "app.css 0badf00d\n")
File.write("#{SCRATCH}/public/assets/app-0badf00d.css", "/* before the deploy */")
File.write("#{SCRATCH}/public/assets/app-99999999.css", "/* in no manifest */")
File.write("#{SCRATCH}/other/robots.txt", "robots of another root")
File.write("#{SCRATCH}/other/404.html", "404 of another root")
Dir.chdir(SCRATCH)

# Test.run! exits the process, so the scratch tree is removed at exit.
at_exit do
  Dir.chdir(HOME_DIR)
  FileTree.remove(SCRATCH)
end

# 17 bytes: NUL, bytes that are no UTF-8, CRLF, and what a literal escapes.
RAW = "\x00\xFF\x80a\x00\r\n\x1Ff\#{x}\\\"\xC3\xFE".b
RAW_BYTES = [0, 255, 128, 97, 0, 13, 10, 31, 102, 35, 123, 120, 125, 92, 34, 195, 254]

# What gen/public.rb installs, for this public/.
def public_table
  {
    "index.html" => "<h1>home</h1>".b,
    "robots.txt" => "robots in the binary".b,
    "docs/index.html" => "docs in the binary".b,
    "blob.bin" => RAW,
    "empty.txt" => "".b,
    "caf\u00e9.html" => "<p>caf\u00e9</p>".b,
    ".well-known/security.txt" => "Contact: mailto:security@example.com\n".b,
    "404.html" => "404 in the binary".b,
    "500.html" => "500 in the binary".b,
    "assets/.manifest" => "app.css 1a2b3c4d\n".b,
    "assets/app-1a2b3c4d.css" => "/* current */".b,
    "assets/plain.txt" => "undigested".b
  }
end

def install_table
  Cybertrain::PublicFiles.install(public_table)
  Cybertrain::Assets.load_kept("public")
end

def without_table
  Cybertrain::PublicFiles.reset!
  Cybertrain::Assets.load_kept("public")
end

def serve(method, target, root = "public")
  router = Cybertrain::Router.new
  router.get("/posts") { |c| c.response.body = "from router" }
  router.post("/robots.txt") { |c| c.response.body = "posted" }
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(method, target, {}, "", "127.0.0.1"))
  Cybertrain::Static.new(router, root).call(ctx)
  ctx.response
end

LOG = StringIO.new

def error_page(path, root = "public")
  router = Cybertrain::Router.new
  router.get("/boom") { |_c| raise ArgumentError, "kaboom" }
  router.get("/invalid") { |c| c.response.status = 422 }
  router.get("/forbidden") do |c|
    c.response.status = 403
    c.response.content_type = "text/plain; charset=utf-8"
    c.response.body = "no page for this"
  end
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", path, {}, "", "127.0.0.1"))
  Cybertrain::ErrorPages.new(router, root, Cybertrain::Logger.new(LOG, :info)).call(ctx)
  ctx.response
end

test "the table answers its own paths, for the root public only" do
  install_table
  files = Cybertrain::PublicFiles
  assert_equal 12, files.size
  assert files.embedded?("public", "robots.txt")
  assert files.embedded?("public", "empty.txt")
  refute files.embedded?("public", "disk.txt")
  refute files.embedded?("public", "")
  refute files.embedded?("other", "robots.txt")
  refute files.embedded?("#{SCRATCH}/public", "robots.txt")
  assert_equal "robots in the binary", files.read("public", "robots.txt")
  assert_equal "", files.read("public", "disk.txt")
  assert_equal "", files.read("other", "robots.txt")
end

test "reset! empties the table and leaves the Hash it was given" do
  table = public_table
  Cybertrain::PublicFiles.install(table)
  Cybertrain::PublicFiles.reset!
  assert_equal 0, Cybertrain::PublicFiles.size
  refute Cybertrain::PublicFiles.embedded?("public", "robots.txt")
  assert_equal 12, table.size
end

test "Static answers from the disk while the table is empty" do
  without_table
  assert_equal "robots on disk", serve("GET", "/robots.txt").body
  assert_equal "docs on disk", serve("GET", "/docs").body
  assert_equal "Not Found", serve("GET", "/").body
  assert_equal "404 on disk", error_page("/nope").body
end

test "Static serves an embedded file, and the embedded one of two" do
  install_table
  res = serve("GET", "/robots.txt")
  assert_equal 200, res.status
  assert_equal "robots in the binary", res.body
  assert_equal "text/plain; charset=utf-8", res.header("Content-Type").to_s
  assert_equal "public, max-age=3600", res.header("Cache-Control").to_s
  assert_equal "", serve("GET", "/empty.txt").body
  assert_equal 200, serve("GET", "/empty.txt").status
  assert_equal "Contact: mailto:security@example.com\n", serve("GET", "/.well-known/security.txt").body
end

test "a file only on the disk is served from there" do
  install_table
  assert_equal "only on disk", serve("GET", "/disk.txt").body
  assert_equal "from router", serve("GET", "/posts").body
  assert_equal "posted", serve("POST", "/robots.txt").body
  assert_equal 404, serve("GET", "/nope.txt").status
end

test "a directory and / serve their embedded index.html" do
  install_table
  ["/", "//"].each do |target|
    res = serve("GET", target)
    assert_equal "<h1>home</h1>", res.body
    assert_equal "text/html; charset=utf-8", res.header("Content-Type").to_s
  end
  ["/docs", "/docs/", "/docs/index.html"].each do |target|
    res = serve("GET", target)
    assert_equal "docs in the binary", res.body
    assert_equal "text/html; charset=utf-8", res.header("Content-Type").to_s
  end
end

test "a body keeps every byte, and Content-Length counts bytes" do
  install_table
  res = serve("GET", "/blob.bin")
  assert_equal RAW_BYTES.size, res.body.bytesize
  assert_equal RAW_BYTES.join(","), res.body.bytes.join(",")
  assert_equal "application/octet-stream", res.header("Content-Type").to_s
  wire = res.to_http
  assert wire.b.include?("Content-Length: #{RAW_BYTES.size}\r\n".b)
  tail = wire.byteslice(wire.bytesize - RAW_BYTES.size, RAW_BYTES.size).to_s
  assert_equal RAW_BYTES.join(","), tail.bytes.join(",")
end

test "a text body is text, as one read from a file is" do
  install_table
  res = serve("GET", "/caf%C3%A9.html")
  assert_equal "<p>caf\u00e9</p>", res.body
  assert_equal "\u00e9: <p>caf\u00e9</p>", "\u00e9: " + res.body
  assert_equal "UTF-8", res.body.encoding.to_s
  # a header that is not ASCII goes out with it
  res.set_header("X-Name", "\u00e9")
  assert_includes res.to_http, "Content-Length: 12\r\n"
end

test "HEAD keeps Content-Length but sends no body" do
  install_table
  res = serve("HEAD", "/robots.txt")
  assert_equal 200, res.status
  wire = res.to_http(true)
  assert_includes wire, "Content-Length: 20\r\n"
  assert wire.end_with?("\r\n\r\n")
  refute wire.include?("in the binary")
end

REFUSED = ["/assets/.manifest", "/assets/%2emanifest", "/assets%2F.manifest", "/../secret.txt", "/%2e%2e/secret.txt",
           "/docs/../robots.txt", "/docs/%2e%2e/robots.txt", "/docs%2Findex.html", "/./robots.txt", "/%2e/robots.txt",
           "/docs%5Cindex.html", "/robots.txt%00"]

test "what the segment checks refuse is refused, table or not" do
  [true, false].each do |embedded|
    embedded ? install_table : without_table
    REFUSED.each do |target|
      res = serve("GET", target)
      assert_equal "#{target} 404 Not Found", "#{target} #{res.status} #{res.body}"
    end
  end
end

test "a digest of either manifest is immutable" do
  install_table
  year = "public, max-age=31536000, immutable"
  current = serve("GET", "/assets/app-1a2b3c4d.css")
  assert_equal "/* current */", current.body
  assert_equal "text/css; charset=utf-8", current.header("Content-Type").to_s
  assert_equal year, current.header("Cache-Control").to_s
  before = serve("GET", "/assets/app-0badf00d.css")
  assert_equal "/* before the deploy */", before.body
  assert_equal year, before.header("Cache-Control").to_s
  assert_equal 2, Cybertrain::Assets.kept_count
  assert_equal "public, max-age=3600", serve("GET", "/assets/plain.txt").header("Cache-Control").to_s
  assert_equal "public, max-age=3600", serve("GET", "/assets/app-99999999.css").header("Cache-Control").to_s
end

test "the embedded manifest is enough, and is not another root's" do
  Cybertrain::PublicFiles.install(public_table)
  File.rename("public/assets/.manifest", "public/assets/moved")
  Cybertrain::Assets.load_kept("public")
  assert_equal 1, Cybertrain::Assets.kept_count
  assert Cybertrain::Assets.kept_file?("app-1a2b3c4d.css")
  Cybertrain::Assets.load_kept("other")
  assert_equal 0, Cybertrain::Assets.kept_count
  File.rename("public/assets/moved", "public/assets/.manifest")
end

test "another public_root reads its own directory alone" do
  install_table
  assert_equal "robots of another root", serve("GET", "/robots.txt", "other").body
  assert_equal 404, serve("GET", "/blob.bin", "other").status
  assert_equal "404 of another root", error_page("/nope", "other").body
  assert_equal "Internal Server Error", error_page("/boom", "other").body
end

test "ErrorPages serves the embedded page, else the disk's, else the text" do
  install_table
  missing = error_page("/nope")
  assert_equal 404, missing.status
  assert_equal "404 in the binary", missing.body
  assert_equal "text/html; charset=utf-8", missing.header("Content-Type").to_s
  failed = error_page("/boom")
  assert_equal 500, failed.status
  assert_equal "500 in the binary", failed.body
  assert_equal "422 on disk", error_page("/invalid").body
  assert_equal "no page for this", error_page("/forbidden").body
end

test "what a middleware appends to a body stays in that response" do
  install_table
  res = serve("GET", "/robots.txt")
  res.body << " and more"
  assert_equal "robots in the binary and more", res.body
  assert_equal "robots in the binary", serve("GET", "/robots.txt").body
  page = error_page("/nope")
  page.body << " and more"
  assert_equal "404 in the binary", error_page("/nope").body
  Cybertrain::PublicFiles.read("public", "robots.txt") << "!"
  assert_equal "robots in the binary", Cybertrain::PublicFiles.read("public", "robots.txt")
end

Cybertrain::Test.run!
