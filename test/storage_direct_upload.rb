# cybertrain-test: bundle storage -- the gen_attached fixture defines User, which other fixtures define too (D143)
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/template"
require "cybertrain/controller"
require "cybertrain/storage/s3"
require_relative "support/schema_tables"

# Direct uploads (docs/design.md D176): the endpoints Rails'
# @rails/activestorage JavaScript calls. A POST describes the file and gets
# a blob and an upload URL; for the disk the browser PUTs the bytes to the
# application with a signed token; the form then sends the blob's signed id,
# which Params#attachable turns into an attachment at the save.
require_relative "fixtures/gen_attached/db/schema"
require_relative "fixtures/gen_attached/gen/models/document"
require_relative "fixtures/gen_attached/gen/models/user"
require_relative "fixtures/gen_attached/app/models/document"
require_relative "fixtures/gen_attached/app/models/user"

STORAGE_ROOT = "tmp/test_storage_direct_upload"
PNG = "\x89PNG\r\n\x1A\n0000IHDR".b

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.config.storage_root = STORAGE_ROOT
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# What a request reaches when no endpoint answers it.
class NotFoundApp < Cybertrain::Middleware
  def call(ctx)
    ctx.response.status = 404
    ctx.response.body = "router"
    nil
  end
end

def md5(data) = Base64.strict_encode64(OpenSSL::Digest::MD5.digest(data))

def blob_count = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM active_storage_blobs") }[0]["n"].to_i

def post_blob(body, forgery_failed = false)
  request = Cybertrain::Request.new("POST", "/rails/active_storage/direct_uploads",
                                    { "host" => "example.test", "content-type" => "application/json" }, body)
  ctx = Cybertrain::Context.new(request)
  ctx.forgery_failed = forgery_failed
  Cybertrain::Storage::DirectUploads.new(NotFoundApp.new).call(ctx)
  ctx.response
end

def describe(filename, type, data)
  "{\"blob\":{\"filename\":\"#{filename}\",\"content_type\":\"#{type}\",\"byte_size\":#{data.bytesize}," \
    "\"checksum\":\"#{md5(data)}\",\"metadata\":{}}}"
end

def put_bytes(url, type, data)
  request = Cybertrain::Request.new("PUT", url, { "host" => "example.test", "content-type" => type }, data)
  ctx = Cybertrain::Context.new(request)
  Cybertrain::Storage::Endpoint.new(NotFoundApp.new).call(ctx)
  ctx.response
end

def json_field(body, name)
  JSON.parse(body)[name].to_s
end

def upload_url(body)
  JSON.parse(body)["direct_upload"]["url"].to_s
end

test "the endpoints are off until Storage.direct_uploads is set" do
  Cybertrain::Storage.direct_uploads = false
  response = post_blob(describe("a.png", "image/png", PNG))
  assert_equal 404, response.status
  assert_equal "router", response.body
  assert_equal 404, put_bytes("/rails/active_storage/disk/x--y", "image/png", PNG).status
  Cybertrain::Storage.direct_uploads = true
end

test "a direct upload to the disk: describe, PUT the bytes, attach by signed id" do
  Cybertrain::Storage.direct_uploads = true
  before = blob_count
  response = post_blob(describe("me.png", "image/png", PNG))
  assert_equal 200, response.status
  assert_equal "application/json; charset=utf-8", response.header("Content-Type")
  assert_equal before + 1, blob_count
  doc = JSON.parse(response.body)
  assert_equal "me.png", doc["filename"].to_s
  assert_equal "local", doc["service_name"].to_s
  assert_equal PNG.bytesize, doc["byte_size"].to_i
  assert_equal "image/png", doc["direct_upload"]["headers"]["Content-Type"].to_s
  url = upload_url(response.body)
  assert url.start_with?("/rails/active_storage/disk/")

  stored = put_bytes(url, "image/png", PNG)
  assert_equal 204, stored.status
  pending = Cybertrain::Storage::Blob.find_signed(json_field(response.body, "signed_id"))
  refute pending.analyzed?
  signed = json_field(response.body, "signed_id")
  params = Cybertrain::Params.new
  params.set_value("avatar", signed)
  user = User.create!(name: "amy")
  user.avatar = params.attachable(:avatar)
  user.save!
  assert user.avatar.attached?
  assert_equal "me.png", user.avatar.filename
  assert_equal PNG, user.avatar.download
  # Analyzed when attached (its bytes came after its row).
  assert user.avatar.analyzed?
  assert Cybertrain::Storage::Blob.find(user.avatar.blob.id).analyzed?
  assert_equal before + 1, blob_count

  # Sent back unchanged (an edit form), the same blob stays attached.
  user.avatar = params.attachable(:avatar)
  user.save!
  assert_equal PNG, user.avatar.download
  assert_equal signed, user.avatar.signed_id
  assert_equal user.avatar, user.avatar.attach(params.attachable(:avatar))
  assert_equal before + 1, blob_count
end

test "the stored type is the one the bytes show" do
  response = post_blob(describe("x.txt", "text/plain", PNG))
  assert_equal 204, put_bytes(upload_url(response.body), "text/plain", PNG).status
  blob = Cybertrain::Storage::Blob.find(JSON.parse(response.body)["id"].to_i)
  assert_equal "image/png", blob.content_type
end

test "bytes that do not match the description are refused" do
  response = post_blob(describe("a.txt", "text/plain", "hello"))
  url = upload_url(response.body)
  assert_equal 422, put_bytes(url, "text/plain", "hellO".b).status
  assert_equal 422, put_bytes(url, "text/plain", "hello!".b).status
  assert_equal 422, put_bytes(url, "text/html", "hello".b).status
  assert_equal 204, put_bytes(url, "text/plain", "hello".b).status
end

test "a forged or expired token is a 404" do
  response = post_blob(describe("a.txt", "text/plain", "hello"))
  url = upload_url(response.body)
  forged = url[0, url.size - 1] + (url.end_with?("0") ? "1" : "0")
  assert_equal 404, put_bytes(forged, "text/plain", "hello".b).status
  blob = Cybertrain::Storage::Blob.find(JSON.parse(response.body)["id"].to_i)
  expired = "/rails/active_storage/disk/#{Cybertrain::Storage.disk_token(blob, Cybertrain::Clock.now.to_i - 1)}"
  assert_equal 404, put_bytes(expired, "text/plain", "hello".b).status
end

test "a description that cannot be a file is refused with a reason" do
  before = blob_count
  bad = post_blob("{\"blob\":{\"filename\":\"a\",\"byte_size\":\"x\",\"checksum\":\"#{md5("a")}\"}}")
  assert_equal 422, bad.status
  assert_equal "byte_size must be a whole number", json_field(bad.body, "error")
  assert_equal "checksum must be the file's MD5 in base64",
               json_field(post_blob("{\"blob\":{\"filename\":\"a\",\"byte_size\":1,\"checksum\":\"abc\"}}").body, "error")
  assert_equal "filename is missing",
               json_field(post_blob("{\"blob\":{\"byte_size\":1,\"checksum\":\"#{md5("a")}\"}}").body, "error")
  Cybertrain::Storage.direct_upload_max_bytes = 3
  assert_equal "byte_size is too large", json_field(post_blob(describe("a.txt", "text/plain", "four")).body, "error")
  Cybertrain::Storage.direct_upload_max_bytes = 104_857_600
  assert_equal "the body is not a JSON object", json_field(post_blob("{").body, "error")
  assert_equal before, blob_count
end

test "a signed id that does not verify is refused at the save" do
  params = Cybertrain::Params.new
  params.set_value("avatar", "1--#{"0" * 64}")
  user = User.create!(name: "bo")
  user.avatar = params.attachable(:avatar)
  message = assert_raises("Cybertrain::Storage::Error") { user.save! }
  assert_includes message, "signed blob id"
  assert_nil Cybertrain::Params.new.attachable(:avatar)
end

test "a multiple: true field: attachables reads the files or the signed ids, in order" do
  ids = Array.new(0) { "" }
  ["1.png", "2.png"].each do |name|
    response = post_blob(describe(name, "image/png", PNG))
    assert_equal 204, put_bytes(upload_url(response.body), "image/png", PNG).status
    ids << json_field(response.body, "signed_id")
  end
  # A direct upload sends the hidden "" and then one signed id per file.
  params = Cybertrain::Params.new
  params.add_list_value("photos", "")
  ids.each { |id| params.add_list_value("photos", id) }
  user = User.create!(name: "cy")
  user.photos = params.attachables(:photos)
  user.save!
  assert_equal ["1.png", "2.png"], user.photos.to_a.map { |a| a.filename }
  # Uploaded files (photos[] parts) replace them at the next save.
  uploaded = Cybertrain::Params.new
  uploaded.add_upload("photos", Cybertrain::UploadedFile.new("3.png", "image/png", PNG))
  user.photos = uploaded.attachables(:photos)
  user.save!
  assert_equal ["3.png"], user.photos.to_a.map { |a| a.filename }
  # The hidden "" alone (no file chosen) is an empty list: Rails' assignment
  # then detaches them all.
  empty = Cybertrain::Params.new
  empty.add_list_value("photos", "")
  assert_equal 0, empty.attachables(:photos).size
  user.photos = empty.attachables(:photos)
  user.save!
  assert_equal 0, user.photos.count
end

test "S3: a presigned PUT signing the length, MD5, type and host" do
  service = Cybertrain::Storage::S3Service.new(bucket: "b", region: "us-east-1", access_key_id: "AK",
                                               secret_access_key: "SK")
  blob = Cybertrain::Storage::Blob.new(7, "abc", "a.png", "image/png", 4, md5("abcd"))
  url = service.direct_upload_url(blob)
  assert url.start_with?("https://b.s3.us-east-1.amazonaws.com/abc?X-Amz-Algorithm=AWS4-HMAC-SHA256"), url
  assert_includes url, "X-Amz-SignedHeaders=content-length%3Bcontent-md5%3Bcontent-type%3Bhost"
  assert_includes url, "X-Amz-Expires=300"
  assert_includes url, "&X-Amz-Signature="
  # The signature at a fixed time, as an independent SigV4 implementation
  # computed it (Python's hmac and hashlib, 2026-12-20).
  query = Cybertrain::Storage::SigV4.presigned_put_query("AK", "SK", "us-east-1", "b.s3.us-east-1.amazonaws.com",
                                                         "/abc", "20261220T101156Z", 300, "", "image/png", 4,
                                                         "4vxxTEcn7pOV8yTNLn8zHw==")
  assert query.end_with?("&X-Amz-Signature=89974b128c85b2d2c1a10d43d723beab0b6c8d3cbeee4ec0e0494dc69482c513"), query
  headers = service.direct_upload_headers(blob)
  assert_equal "image/png", headers["Content-Type"]
  assert_equal md5("abcd"), headers["Content-MD5"]
end

def render_form(src)
  env = {}
  env["__template_dir"] = "d"
  env["user"] = User.new(name: "x")
  template = Cybertrain::Template::Template.parse(src, "d/page")
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

test "file_field direct_upload: true carries Rails' data-direct-upload-url" do
  html = render_form("<%= form_with model: user, url: \"/u\" do |f| %><%= f.file_field :avatar, direct_upload: true %><% end %>")
  assert_includes html, "<input type=\"file\" name=\"user[avatar]\" id=\"user_avatar\" data-direct-upload-url=\"/rails/active_storage/direct_uploads\">"
end

test "a failed CSRF token that a controller's skip made CsrfProtection pass on is a 403 here" do
  before = blob_count
  response = post_blob(describe("a.png", "image/png", PNG), true)
  assert_equal 403, response.status
  assert_equal "Invalid authenticity token", response.body
  assert_equal before, blob_count
end

Cybertrain::Test.run!
