# cybertrain-test: bundle storage -- the gen_attached fixture defines User, which other fixtures define too (D143)
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/template"
require "cybertrain/controller"
require_relative "support/schema_tables"

# Image variants (docs/design.md D177): `user.avatar.variant(resize_to_limit:
# [20, 20])` answers Rails' representation path, whose first request makes
# the image with libvips and stores it as Rails does (a variant record and
# its `image` attachment). Needs libvips (libvips42t64 / brew vips): CI
# installs it.
require_relative "fixtures/gen_attached/db/schema"
require_relative "fixtures/gen_attached/gen/models/document"
require_relative "fixtures/gen_attached/gen/models/user"
require_relative "fixtures/gen_attached/app/models/document"
require_relative "fixtures/gen_attached/app/models/user"

STORAGE_ROOT = "tmp/test_storage_variant"
# A 40 x 20 PNG: the left half red, the right half blue.
IMAGE = "\x89\x50\x4E\x47\x0D\x0A\x1A\x0A\x00\x00\x00\x0D\x49\x48\x44\x52\x00\x00\x00\x28\x00\x00\x00\x14\x08\x02\x00" \
        "\x00\x00\x70\x24\xE8\xEC\x00\x00\x00\x27\x49\x44\x41\x54\x78\xDA\x63\xF8\xCF\xC0\x40\x36\xA2\x40\xEB\x7F\x86" \
        "\x51\x8B\x47\x2D\x1E\xB5\x78\xD4\xE2\x51\x8B\x47\x2D\x1E\xB5\x78\xD4\xE2\x91\x63\x31\x00\x60\xED\x1D\x0E\xD5" \
        "\xD6\x4E\xD7\x00\x00\x00\x00\x49\x45\x4E\x44\xAE\x42\x60\x82".b

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.config.storage_root = STORAGE_ROOT
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def count_of(table) = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM #{table}") }[0]["n"].to_i

def serve(path, headers = {})
  sent = { "host" => "example.test" }
  headers.each { |k, v| sent[k] = v }
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", path, sent, ""))
  Cybertrain::Storage::Endpoint.new(nil).call(ctx)
  ctx.response
end

def be32(data, at)
  (data.getbyte(at) << 24) | (data.getbyte(at + 1) << 16) | (data.getbyte(at + 2) << 8) | data.getbyte(at + 3)
end

# A PNG's width x height, from its IHDR.
def png_size(data) = "#{be32(data, 16)}x#{be32(data, 20)}"

def user_with_image(name)
  user = User.create!(name: name)
  user.avatar.attach(io: IMAGE, filename: "me.png", content_type: "image/png")
  user
end

def render_with(user, src)
  env = {}
  env["__template_dir"] = "d"
  env["user"] = user
  template = Cybertrain::Template::Template.parse(src, "d/page")
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

test "a variation's key carries it in the clear with an HMAC, and a changed key does not verify" do
  v = Cybertrain::Storage::Variation.build([20, 20], [], [], "")
  assert_equal "limit-20x20", v.spec
  assert v.key.start_with?("limit-20x20--")
  back = Cybertrain::Storage::Variation.from_key(v.key)
  assert back.valid?
  assert_equal "limit-20x20", back.spec
  forged = v.key.sub("limit-20x20", "limit-2000x2000")
  assert !Cybertrain::Storage::Variation.from_key(forged).valid?
  assert !Cybertrain::Storage::Variation.from_key("limit-20x20").valid?
  fill = Cybertrain::Storage::Variation.build([], [], [8, 8], "jpeg")
  assert_equal "fill-8x8.jpg", fill.spec
  assert_equal "fit-80x0", Cybertrain::Storage::Variation.build([], [80, 0], [], "").spec
end

test "a variation refuses two resizes, sizes out of range and other formats" do
  two = assert_raises("ArgumentError") { Cybertrain::Storage::Variation.build([20, 20], [10, 10], [], "") }
  assert_includes two, "one of resize_to_limit"
  big = assert_raises("ArgumentError") { Cybertrain::Storage::Variation.build([20000, 20], [], [], "") }
  assert_includes big, "from 1 to 10000"
  assert_raises("ArgumentError") { Cybertrain::Storage::Variation.build([20], [], [], "") }
  assert_raises("ArgumentError") { Cybertrain::Storage::Variation.build([], [], [8, 0], "") }
  bmp = assert_raises("ArgumentError") { Cybertrain::Storage::Variation.build([], [], [], "bmp") }
  assert_includes bmp, "png, jpg, webp and gif"
  assert_raises("ArgumentError") { Cybertrain::Storage::Variation.build([], [], [], "") }
end

test "variant answers Rails' representation path; the first request makes and stores the image" do
  user = user_with_image("ana")
  assert user.avatar.variable?
  # Analyzed when stored (D183), as Rails' analyzer reports it.
  assert_equal 40, user.avatar.width
  assert_equal 20, user.avatar.height
  assert_equal "{\"identified\":true,\"width\":40,\"height\":20,\"analyzed\":true}", user.avatar.blob.metadata
  variant = user.avatar.variant(resize_to_limit: [20, 20])
  url = variant.url
  assert_equal "/rails/active_storage/representations/redirect/#{user.avatar.signed_id}/#{variant.key}/me.png", url
  assert !variant.processed?
  blobs = count_of("active_storage_blobs")
  response = serve(url)
  assert_equal 200, response.status
  assert_equal "image/png", response.header("Content-Type")
  assert_equal "20x10", png_size(response.body)
  assert_equal blobs + 1, count_of("active_storage_blobs")
  assert variant.processed?
  assert_equal 20, variant.image.width
  assert_equal 10, User.find(user.id).avatar.variant(resize_to_limit: [20, 20]).image.height
  row = Cybertrain::DB.with { |c| c.execute("SELECT blob_id, variation_digest FROM active_storage_variant_records") }[0]
  assert_equal user.avatar.blob.id, row["blob_id"].to_i
  assert_equal "limit-20x20", row["variation_digest"].to_s
  image = Cybertrain::DB.with do |c|
    c.execute("SELECT name FROM active_storage_attachments WHERE record_type = 'ActiveStorage::VariantRecord'")
  end
  assert_equal "image", image[0]["name"].to_s
  again = serve(url.sub("/redirect/", "/proxy/"))
  assert_equal 200, again.status
  assert_equal response.body, again.body
  # A variant has validators and ranges of its own, as a blob is served (D193).
  tag = again.header("ETag").to_s
  assert_equal response.header("ETag"), tag
  refute serve(user.avatar.url).header("ETag").to_s == tag
  assert_equal 304, serve(url, { "if-none-match" => tag }).status
  part = serve(url, { "range" => "bytes=-4" })
  assert_equal 206, part.status
  assert_equal "image/png", part.header("Content-Type")
  assert_equal response.body.byteslice(response.body.bytesize - 4, 4), part.body
  assert_equal blobs + 1, count_of("active_storage_blobs")
end

test "resize_to_fit enlarges, resize_to_limit does not, resize_to_fill crops" do
  user = user_with_image("ben")
  assert_equal "40x20", png_size(user.avatar.variant(resize_to_limit: [80, 80]).download)
  assert_equal "80x40", png_size(user.avatar.variant(resize_to_fit: [80, 0]).download)
  assert_equal "8x8", png_size(user.avatar.variant(resize_to_fill: [8, 8]).download)
  assert_equal "10x5", png_size(user.avatar.variant(resize_to_limit: [0, 5]).processed.download)
end

test "format: writes another format, and the filename follows it" do
  user = user_with_image("cy")
  webp = user.avatar.variant(resize_to_limit: [20, 20], format: "webp")
  assert_equal "me.webp", webp.filename
  assert webp.url.end_with?("/me.webp")
  response = serve(webp.url)
  assert_equal "image/webp", response.header("Content-Type")
  assert_equal "image/jpeg", Cybertrain::UploadedFile.sniff(user.avatar.variant(format: "jpg").download)
  assert_equal "image/gif", Cybertrain::UploadedFile.sniff(user.avatar.variant(resize_to_fill: [4, 4], format: "gif").download)
  # The analysis reads each format libvips writes.
  assert_equal [20, 10], Cybertrain::Storage.image_size(webp.download)
  assert_equal [40, 20], Cybertrain::Storage.image_size(user.avatar.variant(format: "jpg").download)
  assert_equal [4, 4], Cybertrain::Storage.image_size(user.avatar.variant(resize_to_fill: [4, 4], format: "gif").download)
  assert_equal 4, user.avatar.variant(resize_to_fill: [4, 4], format: "gif").image.width
end

test "a forged key, an unknown blob or a file that is not an image is a 404" do
  user = user_with_image("dee")
  variant = user.avatar.variant(resize_to_limit: [20, 20])
  assert_equal 404, serve(variant.url.sub("limit-20x20--", "limit-30x30--")).status
  other = Cybertrain::Storage::Variation.build([20, 20], [], [], "").key
  assert_equal 404, serve("/rails/active_storage/representations/redirect/999--x/#{other}/a.png").status
  doc = User.create!(name: "txt")
  doc.avatar.attach(io: "plain text", filename: "a.txt", content_type: "text/plain")
  assert !doc.avatar.variable?
  assert_equal 404, serve("/rails/active_storage/representations/redirect/#{doc.avatar.signed_id}/#{other}/a.txt").status
  refused = assert_raises("Cybertrain::Storage::Error") { doc.avatar.variant(resize_to_limit: [20, 20]) }
  assert_includes refused, "not an image a variant is made from"
end

test "an original with more pixels than variant_max_pixels is refused before decoding" do
  user = user_with_image("eve")
  Cybertrain::Storage.variant_max_pixels = 100
  big = assert_raises("Cybertrain::Storage::Error") { user.avatar.variant(resize_to_limit: [10, 10]).processed }
  assert_includes big, "more than 100 pixels"
  Cybertrain::Storage.variant_max_pixels = 40_000_000
end

test "a template: image_tag of a variant, nil for no bound, and variant on a record that is no attachment" do
  user = user_with_image("fay")
  url = user.avatar.variant(resize_to_limit: [20, 20]).url
  assert_equal "<img src=\"#{url}\" alt=\"me\">",
               render_with(user, "<%= image_tag user.avatar.variant(resize_to_limit: [20, 20]), alt: \"me\" %>")
  assert_equal user.avatar.variant(resize_to_limit: [20, 0]).url,
               render_with(user, "<%= url_for(user.avatar.variant(resize_to_limit: [20, nil])) %>")
  assert_equal "me.webp", render_with(user, "<%= user.avatar.variant(format: \"webp\").filename %>")
  wrong = assert_raises("Cybertrain::Template::RuntimeError") { render_with(user, "<%= user.variant(format: \"png\") %>") }
  assert_includes wrong, "attached file"
  odd = assert_raises("Cybertrain::Template::RuntimeError") { render_with(user, "<%= user.avatar.variant(rotate: 90) %>") }
  assert_includes odd, "does not take rotate"
end

test "a variant's image is held by its record: purge_unattached leaves it (D186)" do
  user = user_with_image("vu")
  user.avatar.variant(resize_to_limit: [20, 20]).processed
  assert_equal 0, Cybertrain::Storage::Blob.unattached.size
  assert_equal 0, Cybertrain::Storage.purge_unattached(older_than: 0)
  assert_equal "20x10", png_size(user.avatar.variant(resize_to_limit: [20, 20]).download)
end

test "purging the original purges its variants" do
  user = user_with_image("gus")
  user.avatar.variant(resize_to_limit: [20, 20]).processed
  user.avatar.variant(resize_to_fill: [8, 8]).processed
  records = count_of("active_storage_variant_records")
  blobs = count_of("active_storage_blobs")
  user.avatar.purge
  assert_equal records - 2, count_of("active_storage_variant_records")
  assert_equal blobs - 3, count_of("active_storage_blobs")
end

test "with a files origin a variant's redirect goes to a signed URL there" do
  user = user_with_image("origin")
  url = user.avatar.variant(resize_to_limit: [10, 10]).url
  Cybertrain.config.files_origin = "https://files.example-usercontent.com"
  res = serve(url)
  Cybertrain.config.files_origin = ""
  assert_equal 302, res.status
  location = res.header("Location").to_s
  assert location.start_with?("https://files.example-usercontent.com/rails/active_storage/disk/")
  assert location.end_with?("/me.png")
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/", {}, ""))
  Cybertrain::FileUrl.answer_file(ctx, location[location.index("/disk/") + 6, location.size])
  assert_equal 200, ctx.response.status
  assert_equal "10x5", png_size(ctx.response.body)
end

Cybertrain::Test.run!
