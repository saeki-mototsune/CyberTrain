# cybertrain-test: bundle storage -- the gen_attached fixture defines User, which other fixtures define too (D143)
require "socket"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/storage/s3"
require_relative "support/schema_tables"

# Storage::S3Service (docs/design.md D167): Signature Version 4 against
# AWS's published examples, then has_one_attached through a fake S3 on
# 127.0.0.1 that checks every request's signature, payload hash and
# Content-MD5 the way S3 does.
require_relative "fixtures/gen_attached/db/schema"
require_relative "fixtures/gen_attached/gen/models/document"
require_relative "fixtures/gen_attached/gen/models/user"
require_relative "fixtures/gen_attached/app/models/document"
require_relative "fixtures/gen_attached/app/models/user"

PNG = "\x89PNG\r\n\x1A\n0000IHDR".b
EXAMPLE_KEY = "AKIAIOSFODNN7EXAMPLE"
EXAMPLE_SECRET = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
SigV4 = Cybertrain::Storage::SigV4

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# A bucket in memory behind path-style URLs (/<bucket>/<key>). A request
# whose signature, x-amz-content-sha256 or Content-MD5 does not match is a
# 403 / 400, as S3 answers.
class FakeS3
  attr_reader :fake_port, :objects, :log

  def initialize
    @listener = TCPServer.new("127.0.0.1", 0)
    @fake_port = @listener.addr[1]
    @objects = { "" => "" }
    @objects.delete("")
    @log = Array.new(0) { "" }
  end

  def start
    listener = @listener
    Thread.new { serve(listener) }
    self
  end

  def serve(listener)
    loop do
      sock = listener.accept
      handle(sock)
      sock.close
    end
  rescue IOError, SystemCallError
    nil
  end

  def handle(sock)
    data = +""
    while data.index("\r\n\r\n").nil?
      break if sock.wait_readable(5).nil?

      data << sock.readpartial(16_384)
    end
    split = data.index("\r\n\r\n").to_i
    lines = data[0, split].split("\r\n")
    body = data[split + 4, data.length - split - 4].b
    first = lines[0].split(" ")
    verb = first[0]
    path = first[1]
    headers = { "" => "" }
    headers.delete("")
    i = 1
    while i < lines.size
      colon = lines[i].index(":").to_i
      headers[lines[i][0, colon].downcase] = lines[i][colon + 1, lines[i].length - colon - 1].strip
      i += 1
    end
    length = headers.fetch("content-length", "0").to_i
    while body.bytesize < length
      break if sock.wait_readable(5).nil?

      body << sock.readpartial(16_384).b
    end
    status = answer(verb, path, headers, body)
    @log << "#{verb} #{path} #{status[0]}"
    sock.write("HTTP/1.1 #{status[0]} X\r\nContent-Length: #{status[1].bytesize}\r\nConnection: close\r\n\r\n")
    sock.write(status[1])
    nil
  end

  def answer(verb, path, headers, body)
    signed = Array.new(0) { Array.new(0) { "" } }
    names = ["host", "x-amz-content-sha256", "x-amz-date"]
    names << "content-md5" if verb == "PUT"
    names.each { |n| signed << [n, headers.fetch(n, "")] }
    expected = SigV4.authorization(EXAMPLE_KEY, EXAMPLE_SECRET, "us-east-1", verb, path,
                                   Array.new(0) { Array.new(0) { "" } }, signed,
                                   headers.fetch("x-amz-content-sha256", ""), headers.fetch("x-amz-date", ""))
    return [403, "<Error><Code>SignatureDoesNotMatch</Code></Error>"] if headers.fetch("authorization", "") != expected
    return [400, "<Error><Code>XAmzContentSHA256Mismatch</Code></Error>"] if headers["x-amz-content-sha256"] != Digest::SHA256.hexdigest(body)

    if verb == "PUT"
      return [400, "<Error><Code>BadDigest</Code></Error>"] if headers["content-md5"] != Cybertrain::Storage.checksum(body)

      @objects[path] = body
      return [200, ""]
    end
    return [404, "<Error><Code>NoSuchKey</Code></Error>"] unless @objects.key?(path)

    if verb == "DELETE"
      @objects.delete(path)
      return [204, ""]
    end
    [200, @objects[path]]
  end
end

S3 = FakeS3.new.start

def service(secret = EXAMPLE_SECRET)
  Cybertrain::Storage::S3Service.new(bucket: "photos", endpoint: "http://127.0.0.1:#{S3.fake_port}",
                                     access_key_id: EXAMPLE_KEY, secret_access_key: secret, allow_private: true)
end

def serve(path)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", path, { "host" => "example.test" }, ""))
  Cybertrain::Storage::Endpoint.new(nil).call(ctx)
  ctx.response
end

test "the signature of AWS's GET Object example" do
  headers = [["host", "examplebucket.s3.amazonaws.com"], ["range", "bytes=0-9"],
             ["x-amz-content-sha256", SigV4::EMPTY_SHA256], ["x-amz-date", "20130524T000000Z"]]
  auth = SigV4.authorization(EXAMPLE_KEY, EXAMPLE_SECRET, "us-east-1", "GET", "/test.txt",
                             Array.new(0) { Array.new(0) { "" } }, headers, SigV4::EMPTY_SHA256, "20130524T000000Z")
  assert_equal "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request," \
               "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date," \
               "Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41", auth
end

test "the presigned URL of AWS's example" do
  query = SigV4.presigned_query(EXAMPLE_KEY, EXAMPLE_SECRET, "us-east-1", "examplebucket.s3.amazonaws.com",
                                "/test.txt", Array.new(0) { Array.new(0) { "" } }, "20130524T000000Z", 86_400, "")
  assert_equal "X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3" \
               "%2Faws4_request&X-Amz-Date=20130524T000000Z&X-Amz-Expires=86400&X-Amz-SignedHeaders=host" \
               "&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404", query
end

test "the URLs: AWS virtual-hosted, an endpoint path style; a bad endpoint is refused" do
  aws = Cybertrain::Storage::S3Service.new(bucket: "b", region: "eu-west-1", access_key_id: "k", secret_access_key: "s")
  assert_equal "https://b.s3.eu-west-1.amazonaws.com/abc", aws.object_url("abc")
  r2 = Cybertrain::Storage::S3Service.new(bucket: "b", region: "auto", endpoint: "https://acct.r2.cloudflarestorage.com/",
                                          access_key_id: "k", secret_access_key: "s")
  assert_equal "https://acct.r2.cloudflarestorage.com/b/abc", r2.object_url("abc")
  assert_equal "acct.r2.cloudflarestorage.com", r2.host
  assert_equal "127.0.0.1:9000", Cybertrain::Storage::S3Service.host_of("http://127.0.0.1:9000")
  assert_equal "example.com", Cybertrain::Storage::S3Service.host_of("https://example.com:443")
  assert_raises(ArgumentError) { Cybertrain::Storage::S3Service.new(bucket: "b", endpoint: "ftp://x") }
  assert_raises(ArgumentError) { Cybertrain::Storage::S3Service.new(bucket: "b", endpoint: "https://x/path") }
  assert_raises(ArgumentError) { Cybertrain::Storage::S3Service.new(bucket: "") }
end

test "attach uploads to the bucket, signed, with the blob's service name" do
  Cybertrain::Storage.service = service
  user = User.create!(name: "ann")
  user.avatar.attach(io: PNG, filename: "me.png", content_type: "image/png")
  key = user.avatar.key
  assert_equal PNG, S3.objects["/photos/#{key}"]
  row = Cybertrain::DB.with { |c| c.execute("SELECT service_name FROM active_storage_blobs") }[0]
  assert_equal "amazon", row["service_name"]
  assert_equal PNG, user.avatar.download
  refute File.exist?("tmp/test_storage/#{key[0, 2]}")
end

test "the blob endpoint redirects to a presigned GET; the proxy path sends the bytes" do
  Cybertrain::Storage.service = service
  user = User.create!(name: "bob")
  user.avatar.attach(io: PNG, filename: "b.png", content_type: "image/png")
  response = serve(user.avatar.url)
  assert_equal 302, response.status
  location = response.header("Location")
  assert location.start_with?("http://127.0.0.1:#{S3.fake_port}/photos/#{user.avatar.key}?")
  assert_includes location, "response-content-disposition=inline%3B%20filename%3D%22b.png%22"
  assert_includes location, "response-content-type=image%2Fpng"
  assert_includes location, "X-Amz-Expires=300"
  download = serve(user.avatar.url("attachment")).header("Location")
  assert_includes download, "response-content-disposition=attachment"
  assert_includes download, "response-content-type=application%2Foctet-stream"
  proxy = serve(user.avatar.url.sub("/redirect/", "/proxy/"))
  assert_equal 200, proxy.status
  assert_equal PNG, proxy.body
end

test "purge deletes the object; a missing object downloads as nothing" do
  Cybertrain::Storage.service = service
  user = User.create!(name: "cy")
  user.avatar.attach(io: PNG, filename: "c.png", content_type: "image/png")
  key = user.avatar.key
  user.avatar.purge
  refute S3.objects.key?("/photos/#{key}")
  assert_equal "", Cybertrain::Storage.service.download_bytes(key)
  refute Cybertrain::Storage.service.delete_bytes(key)
end

test "a refused request raises Storage::Error with S3's code, no URL" do
  Cybertrain::Storage.service = service("wrong")
  user = User.create!(name: "dee")
  message = assert_raises(Cybertrain::Storage::Error) do
    user.avatar.attach(io: PNG, filename: "d.png", content_type: "image/png")
  end
  assert_equal "S3 PUT answered 403 (SignatureDoesNotMatch)", message
  refute user.avatar.attached?
  Cybertrain::Storage.service = Cybertrain::Storage::DiskService.new
end
Cybertrain::Test.run!
