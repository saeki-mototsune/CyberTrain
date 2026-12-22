# Config#files_origin (docs/design.md D195): uploaded files on a second
# hostname of the same application. The boot checks, the signed URL's token
# (round trip, tampering, expiry, apart from other tokens),
# Controller#redirect_to_blob with and without an origin, and the
# FilesOrigin middleware: the files host answers signed files and the
# health path only, with no cookie; the application's hosts are unchanged.
# Loads nothing of cybertrain/storage: BlobStore alone needs none of it
# (test/storage_files_origin.rb has the attached files).
#
# It links SQLite through FFI: its snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
require "stringio"
require "cybertrain"
require "cybertrain/application"
require "cybertrain/test"
require "cybertrain/test/client"
require_relative "support/log_capture"

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
%w[CYBERTRAIN_HOSTS CYBERTRAIN_ALLOWED_HOSTS CYBERTRAIN_FORCE_SSL CYBERTRAIN_FILES_ORIGIN].each { |n| ENV.delete(n) }

ORIGIN = "https://files.example-usercontent.com"
FILES_HOST = "files.example-usercontent.com"
DISK = "/rails/active_storage/disk/"
PNG = "\x89PNG\r\n\x1A\n0000IHDR".b
UPLOADS = "tmp/test_files_origin"

def files_config(origin, hosts)
  ENV["CYBERTRAIN_FILES_ORIGIN"] = origin
  ENV["CYBERTRAIN_HOSTS"] = hosts
  c = Cybertrain::Config.new
  ENV.delete("CYBERTRAIN_FILES_ORIGIN")
  ENV.delete("CYBERTRAIN_HOSTS")
  c.env = "test"
  c.database_path = ":memory:"
  c.pool_size = 1
  c.secret_key_base = "s" * 64
  c.upload_root = UPLOADS
  c
end

class FilesOriginPagesController < Cybertrain::Controller
  def controller_path = "pages"

  def index
    session[:seen] = "1"
    render plain: "home"
  end

  def file
    redirect_to_blob params[:key].to_s, filename: params[:name].to_s, content_type: params[:type].to_s
  end
end

ROUTER = Cybertrain::Router.new
ROUTER.get("/", "root") { |ctx| FilesOriginPagesController.new(ctx).process(:index) { |c| c.index } }
ROUTER.post("/", "root_post") { |ctx| FilesOriginPagesController.new(ctx).process(:index) { |c| c.index } }
ROUTER.get("/file", "file") { |ctx| FilesOriginPagesController.new(ctx).process(:file) { |c| c.file } }

# Boots an application on `config`, which is Cybertrain.config too (what a
# controller reads), and yields its client.
def with_app(config)
  saved = Cybertrain.config
  Cybertrain.config = config
  app = Cybertrain::Application.new(router: ROUTER, url_resolver: ->(name, args, options) { "/" }, config: config)
  app.boot
  begin
    yield Cybertrain::Test::Client.new(app)
  ensure
    app.shutdown
    Cybertrain::Runtime.reset!
    Cybertrain.config = saved
  end
end

def on_files(client, method, path, more = {})
  headers = { "host" => FILES_HOST, "cookie" => "_cybertrain_session=x" }
  more.each { |k, v| headers[k] = v }
  client.request(method, path, "", headers)
end

def store(data)
  root = Cybertrain::BlobStore.root
  Cybertrain::BlobStore.root = UPLOADS
  key = Cybertrain::BlobStore.new_key
  Cybertrain::BlobStore.write(key, data)
  Cybertrain::BlobStore.root = root
  key
end

def path_of(url) = url[ORIGIN.size, url.size - ORIGIN.size].to_s

def problem_of(origin)
  c = Cybertrain::Config.new
  c.files_origin = origin
  c.validation_error
end

test "no origin by default; CYBERTRAIN_FILES_ORIGIN sets one and its host is accepted" do
  c = Cybertrain::Config.new
  assert_equal "", c.files_origin
  assert_equal "", c.files_host
  assert_equal "", c.files_origin_error
  assert_equal "localhost 127.0.0.1 [::1]", c.checked_hosts.join(" ")
  c = files_config("https://Files.Example-UserContent.com:8443", "app.example.com")
  assert_equal FILES_HOST, c.files_host
  assert_equal "", c.validation_error
  assert_equal "localhost 127.0.0.1 [::1] app.example.com #{FILES_HOST}", c.checked_hosts.join(" ")
end

test "an origin that is not http(s)://host[:port] stops the boot" do
  [ORIGIN, "http://127.0.0.1:3000", "https://[2001:db8::1]", "https://[::1]:3000", "https://f.example:65535"].each do |ok|
    assert_equal "", problem_of(ok)
  end
  ["files.example.com", "//files.example.com", "ftp://files.example.com", "https://", "https://f.example/",
   "https://f.example/files", "https://f.example?x=1", "https://f.example#x", "https://u:p@f.example", "https://u@f.example",
   "https://f.example:", "https://f.example:0", "https://f.example:65536", "https://f.example:-1", "https://f.example:8a",
   "https://*.example", "https://[::1", "https://[::1]x", "https://f.example ", "https://f.example\r\nX: y"].each do |bad|
    assert_includes problem_of(bad), "files_origin (CYBERTRAIN_FILES_ORIGIN) must be http(s)://host"
  end
end

test "an origin on a host of the application, or http under force_ssl, stops the boot" do
  c = files_config("https://App.example.com", "app.example.com")
  assert_includes c.validation_error, "must not be a host of the application: \"app.example.com\""
  c = files_config(ORIGIN, "")
  c.allowed_hosts << FILES_HOST
  assert_includes c.validation_error, "must not be a host of the application"
  c = files_config("http://#{FILES_HOST}", "")
  c.force_ssl = true
  assert_includes c.validation_error, "must be https with force_ssl"
  c.files_origin = ORIGIN
  assert_equal "", c.validation_error
end

test "a token round-trips, and a changed or expired one does not verify" do
  Cybertrain.config.secret_key_base = "s" * 64
  now = Cybertrain::Clock.now.to_i
  # A name whose Base64 has every kind of character.
  name = "caf\u00e9 ???>>>~~~ \u65e5\u672c.png"
  token = Cybertrain::FileUrl.file_token("blob_store", "k1", "inline", name, now + 10)
  fields = Cybertrain::FileUrl.file_token_fields(token, now)
  assert_equal 5, fields.size
  assert_equal "blob_store", fields[0]
  assert_equal "k1", fields[1]
  assert_equal "inline", fields[2]
  assert_equal name.b, fields[4].b
  assert_equal 5, Cybertrain::FileUrl.file_token_fields(token, now + 10).size
  assert_equal 0, Cybertrain::FileUrl.file_token_fields(token, now + 11).size
  other = Cybertrain::FileUrl.file_token("blob_store", "k2", "inline", name, now + 10)
  mixed = other[0, other.size - 64] + token[token.size - 64, 64]
  last = token.end_with?("0") ? "1" : "0"
  [mixed, token[0, token.size - 1] + last, token[0, token.size - 1], token + "0", "", "--", "x--y", "-" * 66].each do |bad|
    assert_equal 0, Cybertrain::FileUrl.file_token_fields(bad, now).size
  end
end

test "redirect_to_blob without an origin sends the file, as send_blob" do
  key = store(PNG)
  with_app(files_config("", "")) do |client|
    res = client.get("/file?key=#{key}&name=a.png&type=image/png")
    assert_equal 200, res.status
    assert_equal PNG, res.body
    assert_equal "image/png", res.header("Content-Type")
    assert_equal "default-src 'none'; sandbox", res.header("Content-Security-Policy")
    assert_equal 404, client.get("/file?key=#{"0" * 32}&name=a.png&type=image/png").status
    assert_equal 404, client.get("/file?key=../x&name=a.png&type=image/png").status
    # The signed path is nobody's, whatever the Host.
    token = Cybertrain::FileUrl.file_token("blob_store", key, "inline", "a.png", Cybertrain::Clock.now.to_i + 60)
    assert_equal 404, client.get("#{DISK}#{token}/a.png").status
    assert_equal 404, on_files(client, "GET", "#{DISK}#{token}/a.png").status
    assert_equal "home", on_files(client, "GET", "/").body
  end
end

test "redirect_to_blob with an origin answers a signed URL there, good for five minutes" do
  key = store(PNG)
  with_app(files_config(ORIGIN, "")) do |client|
    res = client.get("/file?key=#{key}&name=my%20cat.png&type=image/png")
    assert_equal 302, res.status
    assert_equal "", res.body
    assert_equal "private, max-age=60", res.header("Cache-Control")
    url = res.header("Location").to_s
    assert url.start_with?("#{ORIGIN}#{DISK}")
    assert url.end_with?("/my%20cat.png")

    file = on_files(client, "GET", path_of(url))
    assert_equal 200, file.status
    assert_equal PNG, file.body
    assert_equal "image/png", file.header("Content-Type")
    assert_equal "inline; filename=\"my cat.png\"; filename*=UTF-8''my%20cat.png", file.header("Content-Disposition")
    assert_equal "nosniff", file.header("X-Content-Type-Options")
    assert_equal "default-src 'none'; sandbox", file.header("Content-Security-Policy")
    assert_equal "private, max-age=3600", file.header("Cache-Control")
    assert_nil file.header("Access-Control-Allow-Origin")
    assert_nil file.header("Cross-Origin-Resource-Policy")
    assert file.cookies.empty?
    assert_equal 200, on_files(client, "HEAD", path_of(url)).status
    # The name after the token is not what the file is sent as.
    assert_equal file.header("Content-Disposition"),
                 on_files(client, "GET", path_of(url).sub("my%20cat.png", "x.html")).header("Content-Disposition")

    # Only on the files host, and only while the token is good.
    assert_equal 404, client.get(path_of(url)).status
    assert_equal 404, on_files(client, "GET", path_of(url).sub("/disk/", "/disk/A")).status
    Cybertrain::Clock.travel_to(Cybertrain::Clock.now + 299)
    assert_equal 200, on_files(client, "GET", path_of(url)).status
    Cybertrain::Clock.travel_to(Cybertrain::Clock.now + 2)
    assert_equal 404, on_files(client, "GET", path_of(url)).status
    Cybertrain::Clock.travel_back

    # A file deleted meanwhile, and a key that never had one.
    fresh = client.get("/file?key=#{key}&name=a.png&type=image/png").header("Location").to_s
    Cybertrain::BlobStore.delete(key)
    assert_equal 404, on_files(client, "GET", path_of(fresh)).status
    assert_equal 404, client.get("/file?key=#{key}&name=a.png&type=image/png").status
  end
end

test "the bytes decide the type: a page stored as an image is a download" do
  key = store("<script>alert(1)</script>")
  image = store(PNG)
  with_app(files_config(ORIGIN, "")) do |client|
    url = client.get("/file?key=#{key}&name=a.png&type=image/png").header("Location").to_s
    file = on_files(client, "GET", path_of(url))
    assert_equal "application/octet-stream", file.header("Content-Type")
    assert file.header("Content-Disposition").to_s.start_with?("attachment")
    # And a type that is not shown inline stays a download.
    url = client.get("/file?key=#{image}&name=a.svg&type=image/svg%2Bxml").header("Location").to_s
    file = on_files(client, "GET", path_of(url))
    assert_equal "application/octet-stream", file.header("Content-Type")
    assert file.header("Content-Disposition").to_s.start_with?("attachment")
  end
end

test "a file there has an ETag and byte ranges, as send_blob's (D193)" do
  key = store(PNG)
  other = store(PNG)
  with_app(files_config(ORIGIN, "")) do |client|
    path = path_of(client.get("/file?key=#{key}&name=a.png&type=image/png").header("Location").to_s)
    file = on_files(client, "GET", path)
    tag = file.header("ETag").to_s
    assert tag.start_with?("\"")
    assert_equal "bytes", file.header("Accept-Ranges")
    other_path = path_of(client.get("/file?key=#{other}&name=a.png&type=image/png").header("Location").to_s)
    refute on_files(client, "GET", other_path).header("ETag").to_s == tag

    fresh = on_files(client, "GET", path, { "if-none-match" => tag })
    assert_equal 304, fresh.status
    assert_equal "", fresh.body
    assert_equal tag, fresh.header("ETag")
    assert_equal "default-src 'none'; sandbox", fresh.header("Content-Security-Policy")

    part = on_files(client, "GET", path, { "range" => "bytes=8-11", "if-range" => tag })
    assert_equal 206, part.status
    assert_equal "0000", part.body
    assert_equal "bytes 8-11/#{PNG.bytesize}", part.header("Content-Range")
    # The type is the whole file's, not the slice's.
    assert_equal "image/png", part.header("Content-Type")
    assert part.cookies.empty?
    past = on_files(client, "GET", path, { "range" => "bytes=99-" })
    assert_equal 416, past.status
    assert_equal "bytes */#{PNG.bytesize}", past.header("Content-Range")

    # The tag opens nothing: a bad token and a file that is gone stay a 404.
    assert_equal 404, on_files(client, "GET", path.sub("/disk/", "/disk/A"), { "if-none-match" => tag }).status
    File.delete("#{UPLOADS}/#{key[0, 2]}/#{key}")
    assert_equal 404, on_files(client, "GET", path, { "if-none-match" => tag }).status
  end
end

test "the files host answers nothing of the application, and never a cookie" do
  with_app(files_config(ORIGIN, "")) do |client|
    home = client.get("/")
    assert_equal "home", home.body
    refute home.cookies.empty?
    ["/", "/file", "/404.html", DISK, "#{DISK}x", "/stream"].each do |path|
      %w[GET HEAD POST PUT DELETE OPTIONS].each do |method|
        res = on_files(client, method, path)
        assert_equal 404, res.status
        assert res.cookies.empty?
      end
    end
    # With a port, in capitals or fully qualified it is the same host.
    ["#{FILES_HOST}:8443", FILES_HOST.upcase, "#{FILES_HOST}."].each do |host|
      assert_equal 404, client.get("/", { "host" => host }).status
    end
    # X-Forwarded-Host is the client's to write.
    assert_equal "home", client.get("/", { "host" => "app.example.com", "x-forwarded-host" => FILES_HOST }).body
    assert_equal 200, on_files(client, "GET", "/up").status
    assert_equal 404, on_files(client, "POST", "/up").status
  end
end

test "the host check accepts the files host, and force_ssl redirects it to https" do
  key = store(PNG)
  c = files_config(ORIGIN, "app.example.com")
  c.force_ssl = true
  with_app(c) do |client|
    https = { "host" => "app.example.com", "x-forwarded-proto" => "https" }
    url = client.get("/file?key=#{key}&name=a.png&type=image/png", https).header("Location").to_s
    res = on_files(client, "GET", path_of(url))
    assert_equal 301, res.status
    assert_equal url, res.header("Location").to_s
    file = client.get(path_of(url), { "host" => FILES_HOST, "x-forwarded-proto" => "https" })
    assert_equal 200, file.status
    assert_equal PNG, file.body
    assert_equal 403, client.get("/", { "host" => "other.example" }).status
  end
end

test "a token does not reach the request log" do
  key = store(PNG)
  text = LogCapture.during do
    with_app(files_config(ORIGIN, "")) do |client|
      url = client.get("/file?key=#{key}&name=a.png&type=image/png").header("Location").to_s
      on_files(client, "GET", path_of(url))
    end
  end
  assert_includes text, "#{DISK}[FILTERED]/a.png"
end

Cybertrain::Test.run!
