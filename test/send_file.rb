require "fileutils"
require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/rails_names"

# Controller#send_file, and what send_data takes beside test/send_data.rb
# (docs/design.md D271): the type and the disposition, a missing file, a path
# or a filename from the client, conditional requests and ranges, and a file
# that is read while it is sent. cybertrain/controller links SQLite through
# FFI, so the snapshot comes from the compiled binary (spikes/NOTES.md
# rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

ROOT = "/tmp/cybertrain-send-file-#{Process.pid}"
FileUtils.mkdir_p("#{ROOT}/dir.txt")
File.binwrite("#{ROOT}/notes.txt", "0123456789")
File.binwrite("#{ROOT}/page.html", "<b>x</b>")
File.binwrite("#{ROOT}/empty.csv", "")
File.binwrite("#{ROOT}/bytes.bin", "a\0b\xFF".b)
File.binwrite("#{ROOT}/no_extension", "raw")
BIG = 300_000
File.binwrite("#{ROOT}/big.bin", "0123456789" * (BIG / 10))

# What has a path without being a String.
class HeldFile
  def initialize(path) = @path = path

  def to_path = @path
end

class SentFilesController < Cybertrain::Controller
  def controller_path = "files"

  rescue_from ActionController::MissingFile, with: :missing
  after_action :late, only: :show

  def show
    path = "#{ROOT}/notes.txt"
    case params[:form].to_s
    when "plain" then send_file path
    when "named" then send_file path, filename: "résumé \"1\".txt", type: "text/plain; charset=utf-8", disposition: :inline
    when "inline text" then send_file path, disposition: "inline"
    when "inline page" then send_file "#{ROOT}/page.html", disposition: :inline
    when "page typed" then send_file "#{ROOT}/page.html", disposition: :inline, type: :html
    when "page none" then send_file "#{ROOT}/page.html", disposition: nil
    when "said" then send_file path, disposition: params[:disposition].to_s
    when "page" then send_file "#{ROOT}/page.html"
    when "content type" then send_file path, content_type: "image/webp", disposition: :inline
    when "symbol" then send_file path, type: :csv
    when "url" then send_file path, url_based_filename: true
    when "no disposition" then send_file path, disposition: nil
    when "status" then send_file path, status: :created
    when "held" then send_file HeldFile.new(path)
    when "empty" then send_file "#{ROOT}/empty.csv"
    when "bytes" then send_file "#{ROOT}/bytes.bin"
    when "no extension" then send_file "#{ROOT}/no_extension"
    when "big" then send_file "#{ROOT}/big.bin", type: "application/zip"
    when "cached"
      expires_in 60, public: true
      send_file path
    when "etag"
      send_file path if stale?(strong_etag: "mine")
    when "nil type" then send_file path, type: nil
    when "twice"
      send_file path
      send_file path
    when "missing" then send_file "#{ROOT}/none.txt"
    when "directory" then send_file "#{ROOT}/dir.txt"
    when "asked" then send_file "#{ROOT}/#{params[:path]}", filename: params[:name].to_s
    when "asked raw" then send_file params[:path]
    end
  end

  def data
    case params[:form].to_s
    when "csv" then send_data "a,b", type: "text/csv; charset=iso-8859-1; header=present", filename: "a.csv"
    when "inline" then send_data "a,b", filename: "a.csv", disposition: :inline
    when "guessed" then send_data "x", filename: "a.png"
    when "inline page" then send_data "<script>1</script>", filename: params[:name].to_s, disposition: :inline
    when "nil type" then send_data "x", type: nil
    when "none" then send_data "<b>x</b>", filename: params[:name].to_s, disposition: nil
    when "shouted" then send_data "<b>x</b>", filename: params[:name].to_s, disposition: "INLINE"
    when "with a name" then send_data "<b>x</b>", filename: params[:name].to_s, disposition: "inline; size=8"
    when "typed none" then send_data "<b>x</b>", type: :html, disposition: nil
    when "said" then send_data "x", disposition: params[:disposition].to_s
    when "said named" then send_data "x", filename: "mine.txt", disposition: params[:disposition].to_s
    when "type split" then send_data "x", type: params[:type].to_s
    when "disposition split" then send_data "x", disposition: params[:disposition].to_s
    end
  end

  # What gen writes for a controller.
  def run_callback(name)
    case name
    when :missing then missing(rescued_exception)
    when :late then late
    else super
    end
  end

  private

  def late
    raise Cybertrain::RecordNotFound, "late" if params[:late] == "404"

    params.require(:nothing) if params[:late] == "400"
  end

  def missing(error) = render(plain: "missing: #{error.message.gsub(ROOT, "ROOT")}", status: :not_found)
end

ACTIONS = Cybertrain::Router.new
ACTIONS.get("/show", "show") { |ctx| SentFilesController.new(ctx).process(:show) { |c| c.show } }
ACTIONS.get("/data", "data") { |ctx| SentFilesController.new(ctx).process(:data) { |c| c.data } }

def ask(method, action, form, headers = {}, more = "")
  client = Cybertrain::Test::Client.new(ACTIONS)
  client.request(method, "/#{action}?form=#{form.gsub(" ", "%20")}#{more}", "", headers)
end

def file(form, headers = {}, more = "") = ask("GET", "show", form, headers, more)
def data(form, more = "") = ask("GET", "data", form, {}, more)

test "send_file sends the file as a download with a type from its name" do
  res = file("plain")
  assert_equal 200, res.status
  assert_equal "0123456789", res.body
  assert_equal "text/plain", res.header("Content-Type")
  assert_equal "attachment; filename=\"notes.txt\"; filename*=UTF-8''notes.txt", res.header("Content-Disposition")
  assert_equal "bytes", res.header("Accept-Ranges")
  assert_equal "max-age=0, private, must-revalidate", res.header("Cache-Control")
  assert_equal "a\0b\xFF".b, file("bytes").body.b
  assert_equal "", file("empty").body
  assert_equal "text/csv", file("empty").header("Content-Type")
  assert_equal "application/octet-stream", file("no extension").header("Content-Type")
  assert_equal "0123456789", file("held").body
end

test "filename:, type:, disposition:, status: and url_based_filename:" do
  ["named", "inline text", "content type", "symbol", "url", "no disposition", "status", "page"].each do |form|
    res = file(form)
    puts "#{form}: #{res.status} #{res.header("Content-Type")} | #{res.header("Content-Disposition")}"
  end
  assert_nil file("no disposition").header("Content-Disposition")
  assert_equal 201, file("status").status
end

test "a page shown inline needs its type written" do
  assert_equal "application/octet-stream", file("inline page").header("Content-Type")
  assert_equal "text/html", file("page typed").header("Content-Type")
  assert_equal "application/octet-stream", data("inline page", "&name=x.html").header("Content-Type")
  assert_equal "application/octet-stream", data("inline page", "&name=x.svg").header("Content-Type")
  assert_equal "application/octet-stream", data("inline page", "&name=x.js").header("Content-Type")
end

test "a name gives no type of a page to what a browser shows" do
  ["x.html", "x.svg"].each do |name|
    ["none", "inline page", "shouted", "with a name"].each do |form|
      assert_equal "application/octet-stream", data(form, "&name=#{name}").header("Content-Type")
    end
  end
  assert_nil data("none", "&name=x.html").header("Content-Disposition")
  assert_equal "text/csv", data("none", "&name=x.csv").header("Content-Type")
  assert_equal "text/html", data("typed none").header("Content-Type")
  assert_equal "application/octet-stream", file("page none").header("Content-Type")
  assert_equal "text/html", file("page").header("Content-Type")
end

test "a disposition with parameters" do
  said = ["attachment; filename=report.csv", "inline; filename=\"r;1.pdf\"", "INLINE", "attachment; size=3",
          "attachment; size=3; filename=\"a\"; filename*=UTF-8''b", "form-data; name=x"]
  said.each do |text|
    asked = "&disposition=#{Cybertrain::Query.encode([["disposition", text]]).delete_prefix("disposition=")}"
    puts "#{text}: #{data("said", asked).header("Content-Disposition")}"
    puts "  named: #{data("said named", asked).header("Content-Disposition")}"
    puts "  file: #{file("said", {}, asked).header("Content-Disposition")}"
  end
  ["attachment; a=1%0D%0AX-Evil: 1", "attachment; filename=%22a", "attachment; filename=%22a%00%22"].each do |text|
    asked = "&disposition=#{text.gsub(" ", "%20")}"
    assert_raises("ArgumentError") { data("said", asked) }
    assert_raises("ArgumentError") { file("said", {}, asked) }
  end
end

test "a file that is not there is a MissingFile, a directory and a NUL too" do
  assert_equal "missing: Cannot read file ROOT/none.txt", file("missing").body
  assert_equal 404, file("missing").status
  assert_equal 404, file("directory").status
  assert_equal 404, file("asked", {}, "&path=notes.txt%00.png").status
  assert_equal 404, file("asked", {}, "&path=").status
end

test "send_file sends the path it is given" do
  # As in Rails: the action checks what a client names.
  assert_equal "0123456789", file("asked", {}, "&path=dir.txt/../notes.txt").body
  ["", "&path%5B%5D=a", "&path%5Ba%5D=b"].each do |more|
    msg = assert_raises("ArgumentError") { file("asked raw", {}, more) }
    assert_includes msg, "send_file takes the path of a file"
  end
end

test "a filename cannot add a header" do
  res = file("asked", {}, "&path=notes.txt&name=a%0D%0AX-Evil:%201.txt%22;x=")
  assert_nil res.header("X-Evil")
  refute res.to_http.include?("\r\nX-Evil")
  puts "disposition #{res.header("Content-Disposition")}"
  assert_raises("ArgumentError") { data("type split", "&type=text/plain%0D%0AX-Evil:%201").to_http }
  assert_equal "attachment", data("disposition split", "&disposition=inline%0D%0AX-Evil:%201").header("Content-Disposition")
end

test "a second answer raises" do
  assert_raises("Cybertrain::DoubleRenderError") { file("twice") }
end

test "type: nil is refused as in Rails" do
  assert_includes assert_raises("ArgumentError") { file("nil type") }, ":type option required"
  assert_includes assert_raises("ArgumentError") { data("nil type") }, ":type option required"
end

test "send_data's type and disposition" do
  assert_equal "text/csv; charset=iso-8859-1; header=present", data("csv").header("Content-Type")
  assert_equal "inline; filename=\"a.csv\"; filename*=UTF-8''a.csv", data("inline").header("Content-Disposition")
  assert_equal "text/csv", data("inline").header("Content-Type")
  assert_equal "image/png", data("guessed").header("Content-Type")
end

test "a conditional request" do
  first = file("plain")
  tag = first.header("ETag").to_s
  assert tag.start_with?("\""), tag
  again = file("plain", { "If-None-Match" => tag })
  assert_equal 304, again.status
  assert_equal "", again.body
  assert_nil again.header("Content-Disposition")
  assert_equal tag, again.header("ETag")
  modified = first.header("Last-Modified").to_s
  assert_equal 304, file("plain", { "If-Modified-Since" => modified }).status
  assert_equal 200, file("plain", { "If-None-Match" => "\"x\"", "If-Modified-Since" => modified }).status
  # Another type of the same file is another answer.
  refute tag == file("symbol").header("ETag")
  mine = file("etag").header("ETag").to_s
  assert_equal 304, file("etag", { "If-None-Match" => mine }).status
  assert_equal "max-age=60, public", file("cached").header("Cache-Control")
end

test "a range" do
  part = file("plain", { "Range" => "bytes=2-4" })
  assert_equal 206, part.status
  assert_equal "234", part.body
  assert_equal "bytes 2-4/10", part.header("Content-Range")
  assert_equal "89", file("plain", { "Range" => "bytes=-2" }).body
  assert_equal "789", file("plain", { "Range" => "bytes=7-" }).body
  assert_equal 200, file("plain", { "Range" => "bytes=1-2,4-5" }).status
  past = file("plain", { "Range" => "bytes=10-" })
  assert_equal 416, past.status
  assert_equal "bytes */10", past.header("Content-Range")
  assert_equal "", past.body
  tag = file("plain").header("ETag").to_s
  assert_equal 206, file("plain", { "Range" => "bytes=0-1", "If-Range" => tag }).status
  assert_equal 200, file("plain", { "Range" => "bytes=0-1", "If-Range" => "\"old\"" }).status
  assert_equal 201, file("status", { "Range" => "bytes=0-1" }).status
  assert_equal 416, file("empty", { "Range" => "bytes=0-1" }).status
end

test "a large file is read while it is sent, with its length" do
  assert_equal BIG, file("big").body.bytesize
  # Over HTTP/1.1 the server asks for a chunked head.
  res = ask("HEAD", "show", "big", {})
  refute res.body_writer.nil?
  head = res.to_http_head(true)
  assert_includes head, "Content-Length: #{BIG}\r\n"
  refute head.include?("Transfer-Encoding")
  part = file("big", { "Range" => "bytes=5-280004" })
  assert_equal 206, part.status
  assert_equal 280_000, part.body.bytesize
  assert_equal "567890", part.body.byteslice(0, 6)
  assert_equal "0123456789", file("big", { "Range" => "bytes=299990-" }).body
end

test "an error after the file has none of the file's headers" do
  [[404, "Not Found"], [400, "nothing"]].each do |status, text|
    ["plain", "big"].each do |form|
      answer = file(form, { "Range" => "bytes=2-4" }, "&late=#{status}")
      assert_equal status, answer.status
      assert_includes answer.body, text
      assert_equal "text/plain; charset=utf-8", answer.header("Content-Type")
      %w[ETag Last-Modified Accept-Ranges Content-Range Content-Disposition].each { |name| assert_nil answer.header(name) }
    end
  end
end

test "HEAD has the headers and no byte" do
  small = ask("HEAD", "show", "plain", {})
  assert_equal 200, small.status
  assert_includes small.to_http(true), "Content-Length: 10\r\n"
  big = ask("HEAD", "show", "big", {})
  assert_equal "", big.body
  assert_includes big.to_http_head(false), "Content-Length: #{BIG}\r\n"
  assert_equal 200, ask("HEAD", "show", "plain", { "Range" => "bytes=0-1" }).status
  tag = big.header("ETag").to_s
  assert_equal 304, ask("HEAD", "show", "big", { "If-None-Match" => tag }).status
end

Cybertrain::Test.run!
FileUtils.rm_r(ROOT)
