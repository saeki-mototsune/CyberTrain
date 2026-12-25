# cybertrain-test: bundle storage -- the gen_attached fixture defines User, which other fixtures define too (D143)
require "stringio"
require "cybertrain"
require "cybertrain/application"
require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/storage/s3"
require_relative "support/schema_tables"

# Attached files with Config#files_origin (docs/design.md D195): the disk
# service's blob URLs answer a 302 to a signed URL on the files host, which
# the FilesOrigin middleware serves; without an origin, and at /proxy/, the
# application sends the bytes as before. A direct upload's PUT stays on the
# application's origin, and its token is not a download's nor the reverse.
require_relative "fixtures/gen_attached/db/schema"
require_relative "fixtures/gen_attached/gen/models/document"
require_relative "fixtures/gen_attached/gen/models/user"
require_relative "fixtures/gen_attached/app/models/document"
require_relative "fixtures/gen_attached/app/models/user"

ORIGIN = "https://files.example-usercontent.com"
FILES_HOST = "files.example-usercontent.com"
DISK = "/rails/active_storage/disk/"
PNG = "\x89PNG\r\n\x1A\n0000IHDR".b

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
CONFIG = Cybertrain.config
CONFIG.env = "test"
CONFIG.secret_key_base = "s" * 64
CONFIG.storage_root = "tmp/test_storage_files_origin"
CONFIG.files_origin = ORIGIN
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
Cybertrain::Storage.direct_uploads = true

APP = Cybertrain::Application.new(router: Cybertrain::Router.new, url_resolver: ->(name, args, options) { "/" },
                                  config: CONFIG)
APP.boot
CLIENT = Cybertrain::Test::Client.new(APP)

def on_files(method, path)
  CLIENT.request(method, path, "", { "host" => FILES_HOST })
end

def path_of(url) = url[ORIGIN.size, url.size - ORIGIN.size].to_s

def user_with(data, filename, type)
  user = User.create!(name: "ann")
  user.avatar.attach(io: data, filename: filename, content_type: type)
  user
end

test "a blob's URL redirects to a signed URL on the files host" do
  user = user_with(PNG, "me \u00e9.png", "image/png")
  path = Cybertrain::Storage.blob_path(user.avatar.blob)
  # The page's URL is the application's, as before.
  assert path.start_with?("/rails/active_storage/blobs/redirect/")
  res = CLIENT.get(path)
  assert_equal 302, res.status
  assert_equal "private, max-age=60", res.header("Cache-Control")
  url = res.header("Location").to_s
  assert url.start_with?("#{ORIGIN}#{DISK}")
  assert url.end_with?("/me%20%C3%A9.png")
  file = on_files("GET", path_of(url))
  assert_equal 200, file.status
  assert_equal PNG, file.body
  assert_equal "image/png", file.header("Content-Type")
  assert file.header("Content-Disposition").to_s.start_with?("inline; ")
  assert_equal "nosniff", file.header("X-Content-Type-Options")
  assert_equal "default-src 'none'; sandbox", file.header("Content-Security-Policy")
  assert file.cookies.empty?
  # The signed URL is the files host's alone, the blob URL the application's.
  assert_equal 404, CLIENT.get(path_of(url)).status
  assert_equal 404, on_files("GET", path).status
  assert_equal 404, on_files("GET", path.sub("/redirect/", "/proxy/")).status
  # Purged meanwhile.
  user.avatar.purge
  assert_equal 404, on_files("GET", path_of(url)).status
end

test "a download is asked for with ?disposition=attachment, and is one for anything but an image" do
  user = user_with(PNG, "me.png", "image/png")
  url = CLIENT.get(Cybertrain::Storage.blob_path(user.avatar.blob, "attachment")).header("Location").to_s
  file = on_files("GET", path_of(url))
  assert_equal "application/octet-stream", file.header("Content-Type")
  assert file.header("Content-Disposition").to_s.start_with?("attachment; ")
  page = user_with("<script>alert(1)</script>", "a.html", "text/html")
  url = CLIENT.get(Cybertrain::Storage.blob_path(page.avatar.blob)).header("Location").to_s
  file = on_files("GET", path_of(url))
  assert_equal "application/octet-stream", file.header("Content-Type")
  assert file.header("Content-Disposition").to_s.start_with?("attachment; ")
end

test "a file URL expires after five minutes" do
  user = user_with(PNG, "me.png", "image/png")
  url = CLIENT.get(Cybertrain::Storage.blob_path(user.avatar.blob)).header("Location").to_s
  Cybertrain::Clock.travel_to(Cybertrain::Clock.now + 299)
  assert_equal 200, on_files("GET", path_of(url)).status
  Cybertrain::Clock.travel_to(Cybertrain::Clock.now + 2)
  assert_equal 404, on_files("GET", path_of(url)).status
  Cybertrain::Clock.travel_back
end

test "the proxy path, and every path without an origin, sends the bytes from the application" do
  user = user_with(PNG, "me.png", "image/png")
  path = Cybertrain::Storage.blob_path(user.avatar.blob)
  proxied = CLIENT.get(path.sub("/redirect/", "/proxy/"))
  assert_equal 200, proxied.status
  assert_equal PNG, proxied.body
  CONFIG.files_origin = ""
  same = CLIENT.get(path)
  CONFIG.files_origin = ORIGIN
  assert_equal 200, same.status
  assert_equal PNG, same.body
  assert_equal "image/png", same.header("Content-Type")
end

test "an upload token opens no file, and a file token takes no upload" do
  user = user_with(PNG, "me.png", "image/png")
  blob = user.avatar.blob
  expires = Cybertrain::Clock.now.to_i + 60
  put_path = "#{DISK}#{Cybertrain::Storage.disk_token(blob, expires)}"
  file_path = "#{DISK}#{Cybertrain::FileUrl.file_token("storage", blob.key, "inline", "me.png", expires)}"
  assert_equal 404, on_files("GET", put_path).status
  assert_equal 200, on_files("GET", file_path).status
  assert_equal 0, Cybertrain::Storage.disk_token_fields(file_path[DISK.size, file_path.size - DISK.size],
                                                       expires - 60).size
  type = { "content-type" => "image/png" }
  assert_equal 404, CLIENT.request("PUT", file_path, PNG, type).status
  assert_equal 204, CLIENT.request("PUT", put_path, PNG, type).status
  # The upload is the application's: its page needs no CORS for it.
  assert_equal 404, CLIENT.request("PUT", put_path, PNG, { "content-type" => "image/png", "host" => FILES_HOST }).status
  assert_equal DISK, Cybertrain::Storage.service.direct_upload_url(blob)[0, DISK.size]
end

test "a token of an unknown store or a key that cannot be one is a 404" do
  expires = Cybertrain::Clock.now.to_i + 60
  [["storage", "../../etc/passwd"], ["storage", "nokey"], ["cache", "x"], ["", ""], ["blob_store", "../x"]].each do |pair|
    token = Cybertrain::FileUrl.file_token(pair[0], pair[1], "inline", "a.png", expires)
    assert_equal 404, on_files("GET", "#{DISK}#{token}/a.png").status
  end
end

test "S3 keeps its own URLs" do
  disk = Cybertrain::Storage.service
  user = user_with(PNG, "me.png", "image/png")
  path = Cybertrain::Storage.blob_path(user.avatar.blob)
  Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
    bucket: "b", region: "us-east-1", access_key_id: "k", secret_access_key: "s", endpoint: "https://s3.example"
  )
  location = CLIENT.get(path).header("Location").to_s
  Cybertrain::Storage.service = disk
  assert location.start_with?("https://s3.example/")
end

Cybertrain::Test.run!
