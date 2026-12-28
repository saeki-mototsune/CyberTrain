# cybertrain-test: bundle storage -- the gen_attached fixture defines User, which other fixtures define too (D143)
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/template"
require "cybertrain/controller"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# has_one_attached / has_many_attached (docs/design.md D166) on the
# checked-in gen/models files of test/fixtures/gen_attached: a User has an
# avatar and photos, a Document a file kept after a destroy. The blobs and
# attachments are Rails' tables, the files Rails' disk layout under
# Config#storage_root.
require_relative "fixtures/gen_attached/db/schema"
require_relative "fixtures/gen_attached/gen/models/document"
require_relative "fixtures/gen_attached/gen/models/user"
require_relative "fixtures/gen_attached/app/models/document"
require_relative "fixtures/gen_attached/app/models/user"

ATTACHED_FIXTURE = "test/fixtures/gen_attached"
STORAGE_ROOT = "tmp/test_storage_attached"
PNG = "\x89PNG\r\n\x1A\n0000IHDR".b

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.config.storage_root = STORAGE_ROOT
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def blob_count = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM active_storage_blobs") }[0]["n"].to_i
def attachment_count = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM active_storage_attachments") }[0]["n"].to_i

def serve(path, headers = {}, method = "GET")
  sent = { "host" => "example.test" }
  headers.each { |k, v| sent[k] = v }
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(method, path, sent, ""))
  Cybertrain::Storage::Endpoint.new(nil).call(ctx)
  ctx.response
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(ATTACHED_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{ATTACHED_FIXTURE}/#{path}"), source }
  # No model for Rails' own tables.
  assert_equal 2, outputs.size
end

test "a record without an attachment answers an empty one" do
  user = User.create!(name: "ann")
  refute user.avatar.attached?
  assert_equal "", user.avatar.filename
  assert_equal "", user.avatar.url
  refute user.photos.attached?
  assert_equal 0, user.photos.count
end

test "attach stores a blob as Rails does: key, checksum, disk layout" do
  user = User.create!(name: "bob")
  user.avatar.attach(io: PNG, filename: "me.png", content_type: "image/png")
  avatar = user.avatar
  assert avatar.attached?
  assert_equal "me.png", avatar.filename
  assert_equal "image/png", avatar.content_type
  assert_equal PNG.bytesize, avatar.byte_size
  assert_equal 28, avatar.key.size
  assert_equal Base64.strict_encode64(OpenSSL::Digest::MD5.digest(PNG)), avatar.checksum
  assert File.file?("#{STORAGE_ROOT}/#{avatar.key[0, 2]}/#{avatar.key[2, 2]}/#{avatar.key}")
  assert_equal PNG, avatar.download
  assert avatar.image?
  # Analyzed (D183); a header cut short has no size.
  assert avatar.analyzed?
  assert_equal 0, avatar.width
  text = User.create!(name: "bo")
  text.avatar.attach(io: "words", filename: "a.txt", content_type: "text/plain")
  assert_equal "{\"identified\":true,\"analyzed\":true}", text.avatar.metadata
end

test "attaching again replaces the file and purges the old blob" do
  user = User.create!(name: "cy")
  user.avatar.attach(io: "one", filename: "a.txt", content_type: "text/plain")
  old_key = user.avatar.key
  user.avatar.attach(io: "two", filename: "b.txt", content_type: "text/plain")
  assert_equal "b.txt", user.avatar.filename
  assert_equal "two", user.avatar.download
  refute File.exist?("#{STORAGE_ROOT}/#{old_key[0, 2]}/#{old_key[2, 2]}/#{old_key}")
  assert_equal 1, Cybertrain::Storage.attachments_of("User", user.id, "avatar").size
end

test "an assigned file is attached at the save, for a new record too" do
  user = User.new(name: "di")
  user.avatar = Cybertrain::UploadedFile.new("up.png", "image/png", PNG)
  refute user.avatar.attached?
  user.save!
  assert_equal "up.png", user.avatar.filename
  user.avatar = nil
  user.save!
  refute user.avatar.attached?
end

test "has_many_attached keeps every file, and assignment replaces them" do
  user = User.create!(name: "ed")
  user.photos.attach(io: "p1", filename: "1.txt")
  user.photos.attach(io: "p2", filename: "2.txt")
  assert_equal ["1.txt", "2.txt"], user.photos.to_a.map { |a| a.filename }
  assert_equal 2, user.photos.count
  user.photos = [Cybertrain::UploadedFile.new("3.txt", "text/plain", "p3".b)]
  user.save!
  assert_equal ["3.txt"], user.photos.to_a.map { |a| a.filename }
end

test "destroy purges the record's files; dependent: false keeps them" do
  blobs = blob_count
  user = User.create!(name: "fay")
  user.avatar.attach(io: "x", filename: "x.txt")
  user.photos.attach(io: "y", filename: "y.txt")
  assert_equal blobs + 2, blob_count
  user.destroy
  assert_equal blobs, blob_count
  doc = Document.create!(title: "kept")
  doc.file.attach(io: "z", filename: "z.txt")
  attachments = attachment_count
  doc.destroy
  assert_equal blobs + 1, blob_count
  assert_equal attachments, attachment_count
end

test "detach keeps the blob, purge removes it" do
  user = User.create!(name: "gus")
  user.avatar.attach(io: "d", filename: "d.txt")
  blobs = blob_count
  user.avatar.detach
  refute user.avatar.attached?
  assert_equal blobs, blob_count
  user.avatar.attach(io: "e", filename: "e.txt")
  user.avatar.purge
  assert_equal blobs, blob_count
end

test "the URL is Rails' redirect path with a signed id, and serves the file" do
  user = User.create!(name: "hal")
  user.avatar.attach(io: PNG, filename: "my photo.png", content_type: "image/png")
  url = user.avatar.url
  assert url.start_with?("/rails/active_storage/blobs/redirect/")
  assert url.end_with?("/my%20photo.png")
  response = serve(url)
  assert_equal 200, response.status
  assert_equal "image/png", response.header("Content-Type")
  assert response.header("Content-Disposition").start_with?("inline")
  assert_equal "nosniff", response.header("X-Content-Type-Options")
  assert_equal PNG, response.body
  download = serve(user.avatar.url("attachment"))
  assert download.header("Content-Disposition").start_with?("attachment")
end

test "a forged or unknown signed id is a 404; HTML is never served inline" do
  user = User.create!(name: "ivy")
  user.avatar.attach(io: "<script>alert(1)</script>", filename: "x.html", content_type: "text/html")
  signed = user.avatar.signed_id
  forged = signed[0, signed.size - 1] + (signed.end_with?("0") ? "1" : "0")
  assert_equal 404, serve("/rails/active_storage/blobs/redirect/#{forged}/x.html").status
  assert_equal 404, serve("/rails/active_storage/blobs/redirect/999--#{"0" * 64}/x").status
  response = serve(user.avatar.url)
  assert_equal 200, response.status
  assert_equal "application/octet-stream", response.header("Content-Type")
  assert response.header("Content-Disposition").start_with?("attachment")
end

test "a template reads the attachment as a record" do
  user = User.create!(name: "jo")
  user.avatar.attach(io: "t", filename: "t.txt")
  assert_equal true, user.call_view_method(:avatar).call_view_method(:attached?)
  assert_equal "t.txt", user.call_view_method(:avatar).call_view_method(:filename)
  assert user.attribute_or_method?(:photos)
  assert_equal user.avatar.url, user.avatar.blob_path__storage("")
end

test "has_one_attached is refused on a name the model already has" do
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/user.rb", "class User < ApplicationRecord\n  has_one_attached :name\nend\n")
  message = assert_raises("Cybertrain::Gen::ModelScan::Error") do
    Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, [info])
  end
  assert_includes message, "has_one_attached :name: name is already a column"
  bad = assert_raises("Cybertrain::Gen::ModelScan::Error") do
    Cybertrain::Gen::ModelScan.scan_source("app/models/user.rb", "class User < ApplicationRecord\n  has_one_attached :avatar, service: :s3\nend\n")
  end
  assert_includes bad, "takes only dependent:"
end

def render_with(user, src)
  env = {}
  env["__template_dir"] = "d"
  env["user"] = user
  template = Cybertrain::Template::Template.parse(src, "d/page")
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

test "a template: attached?, url_for, image_tag, rails_blob_path and the photos" do
  user = User.create!(name: "kim")
  assert_equal "none", render_with(user, "<% if user.avatar.attached? %>yes<% else %>none<% end %>")
  user.avatar.attach(io: PNG, filename: "k.png", content_type: "image/png")
  user.photos.attach(io: "a", filename: "a.txt")
  user.photos.attach(io: "b", filename: "b.txt")
  url = user.avatar.url
  assert_equal url, render_with(user, "<%= url_for(user.avatar) %>")
  assert_equal "<img src=\"#{url}\" alt=\"me\">", render_with(user, "<%= image_tag user.avatar, alt: \"me\" %>")
  assert_equal "#{url}?disposition=attachment", render_with(user, "<%= rails_blob_path(user.avatar, disposition: \"attachment\") %>")
  assert_equal "a.txt,b.txt,", render_with(user, "<% user.photos.each do |p| %><%= p.filename %>,<% end %>")
  assert_equal "2", render_with(user, "<%= user.photos.size %>")
end

def statements = Cybertrain::DB.with { |c| c.statements_run }

test "with_attached_* preloads every record's attachments in one statement per name (D184)" do
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM active_storage_attachments; DELETE FROM users;") }
  ann = User.create!(name: "pa")
  ann.avatar.attach(io: "a", filename: "a.txt")
  ann.photos.attach(io: "p1", filename: "1.txt")
  ann.photos.attach(io: "p2", filename: "2.txt")
  User.create!(name: "pb")
  before = statements
  users = User.with_attached_avatar.with_attached_photos.order(id: :asc).to_a
  assert_equal 3, statements - before
  before = statements
  assert_equal ["a.txt", ""], users.map { |u| u.avatar.filename }
  assert_equal [true, false], users.map { |u| u.avatar.attached? }
  assert_equal [2, 0], users.map { |u| u.photos.count }
  assert_equal ["1.txt", "2.txt"], users[0].photos.to_a.map { |p| p.filename }
  assert_equal "p2", users[0].photos.blobs[1].download
  assert_equal 0, statements - before
  # A where on the relation keeps the preload.
  found = User.where(name: "pa").with_attached_avatar.first
  assert_equal 2, statements - before
  assert_equal 1, found.avatar.byte_size
  assert_equal 2, statements - before
  # It is Rails' includes, not its preload.
  User.create!(name: "pa")
  assert_equal [3, 2], [User.count(:name), User.with_attached_avatar.count(:name)]
  assert_includes assert_raises("ArgumentError") { User.with_attached_photos.pluck(:name) }, "pluck after includes(:photos_attachments)"
end

# What a with_attached_* could change of the relation it is called on.
def loads_of(rel)
  [rel.includes_names.map { |name| name.to_s }.join(","), rel.counts_once__calc?(true).to_s, rel.records_preloaded?.to_s, rel.to_sql].join(" | ")
end

test "with_attached_* leaves the relation it is called on as it was" do
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM users;") }
  3.times { User.create!(name: "pd") }
  users = User.where(name: "pd")
  before = loads_of(users)
  avatars = users.with_attached_avatar
  photos = users.with_attached_photos
  both = avatars.with_attached_photos
  assert_equal [before, "avatar_attachment", "photos_attachments", "avatar_attachment,photos_attachments"],
               [loads_of(users)] + [avatars, photos, both].map { |rel| rel.includes_names.map { |name| name.to_s }.join(",") }
  assert_equal [3, 1], [users.count(:name), avatars.count(:name)]
  assert_equal %w[pd pd pd], users.pluck(:name)
  documents = Document.where(id: 1)
  before = loads_of(documents)
  documents.with_attached_file
  assert_equal before, loads_of(documents)
end

test "a preloaded record sees what is attached, assigned or purged after the preload" do
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM active_storage_attachments; DELETE FROM users;") }
  User.create!(name: "pc")
  user = User.with_attached_avatar.with_attached_photos.to_a[0]
  refute user.avatar.attached?
  user.avatar.attach(io: "new", filename: "n.txt")
  assert_equal "n.txt", user.avatar.filename
  user.photos.attach(io: "x", filename: "x.txt")
  assert_equal 1, user.photos.count
  user.photos.purge
  assert_equal 0, user.photos.count
  user.avatar = Cybertrain::UploadedFile.new("up.txt", "text/plain", "up")
  user.save!
  assert_equal "up.txt", user.avatar.filename
  user.avatar.purge
  refute user.avatar.attached?
  # reload reads the rows again.
  other = User.with_attached_avatar.where(id: user.id).to_a[0]
  user.avatar.attach(io: "again", filename: "g.txt")
  refute other.avatar.attached?
  assert_equal "g.txt", other.reload.avatar.filename
end

test "new, create, update and assign_attributes assign attachments, kept until the save (D185)" do
  user = User.new(name: "na", avatar: Cybertrain::UploadedFile.new("n.txt", "text/plain", "nn"))
  refute user.avatar.attached?
  user.save!
  assert_equal "n.txt", user.avatar.filename
  made = User.create!(name: "nb", photos: [Cybertrain::UploadedFile.new("1.txt", "", "1"),
                                           Cybertrain::UploadedFile.new("2.txt", "", "2")])
  assert_equal ["1.txt", "2.txt"], made.photos.to_a.map { |p| p.filename }
  assert made.update(photos: [""])
  assert_equal 0, made.photos.count
  assert user.update(avatar: nil)
  refute user.avatar.attached?
  # A blob's signed id, as a direct upload's form sends it.
  other = User.create!(name: "nc", avatar: Cybertrain::UploadedFile.new("o.txt", "", "o"))
  assert user.update(avatar: other.avatar.signed_id)
  assert_equal "o.txt", user.avatar.filename
  user.assign_attributes(avatar: Cybertrain::UploadedFile.new("as.txt", "", "a"))
  user.save!
  assert_equal "as.txt", user.avatar.filename
  msg = assert_raises("ArgumentError") { User.new(avatar: 3) }
  assert msg.include?("uploaded file or a signed blob id")
end

test "a permitted params Hash carries the files: User.create(params.require(:user).permit(...))" do
  params = Cybertrain::Params.new
  params.set_path(["user", "name"], "pp")
  params.set_upload_path(["user", "avatar"], Cybertrain::UploadedFile.new("me.png", "image/png", PNG))
  params.set_upload_path(["user", "photos", ""], Cybertrain::UploadedFile.new("p.txt", "text/plain", "p"))
  user = User.create!(params.require(:user).permit(:name, :avatar, photos: []))
  assert_equal "pp", user.name
  assert_equal "me.png", user.avatar.filename
  assert_equal ["p.txt"], user.photos.to_a.map { |p| p.filename }
end

test "purge_unattached purges the blobs no record holds, older than the age given (D186)" do
  Cybertrain::Storage.purge_unattached(older_than: 0)
  user = User.create!(name: "pu")
  user.avatar.attach(io: "kept", filename: "k.txt")
  user.photos.attach(io: "loose", filename: "l.txt")
  loose = user.photos.to_a[0].blob
  user.photos.to_a[0].detach
  assert_equal [loose.id], Cybertrain::Storage::Blob.unattached.map { |b| b.id }
  assert_equal 0, Cybertrain::Storage.purge_unattached
  assert_equal 1, Cybertrain::Storage::Blob.unattached.size
  assert_equal 1, Cybertrain::Storage.purge_unattached(older_than: 0)
  assert_equal 0, Cybertrain::Storage::Blob.unattached.size
  refute File.exist?("#{STORAGE_ROOT}/#{loose.key[0, 2]}/#{loose.key[2, 2]}/#{loose.key}")
  assert_equal "kept", User.find(user.id).avatar.download
end

def assert_blob_headers(response)
  assert_equal "nosniff", response.header("X-Content-Type-Options")
  assert_equal "default-src 'none'; sandbox", response.header("Content-Security-Policy")
  assert response.header("Cache-Control").start_with?("private, ")
  assert_equal "bytes", response.header("Accept-Ranges")
end

test "a blob is served in ranges: 206, 416, or whole when the Range is ignored (D193)" do
  bytes = PNG + "\x00\xFF\x00tail".b
  size = bytes.bytesize
  user = User.create!(name: "ra")
  user.avatar.attach(io: bytes, filename: "r.png", content_type: "image/png")
  url = user.avatar.url
  { "bytes=0-0" => [0, 0], "bytes=#{size - 1}-" => [size - 1, size - 1], "bytes=16-20" => [16, 20],
    "bytes=-7" => [size - 7, size - 1], "bytes=2-999" => [2, size - 1], "bytes=-999" => [0, size - 1],
    "bytes=1-#{"9" * 30}" => [1, size - 1] }.each do |range, want|
    [url, url.sub("/redirect/", "/proxy/")].each do |path|
      response = serve(path, { "range" => range })
      assert_equal 206, response.status
      assert_equal "bytes #{want[0]}-#{want[1]}/#{size}", response.header("Content-Range")
      assert_equal bytes.byteslice(want[0], want[1] - want[0] + 1), response.body
      # The type is the whole file's, whatever the slice starts with.
      assert_equal "image/png", response.header("Content-Type")
      assert response.header("Content-Disposition").start_with?("inline")
      assert_blob_headers response
    end
  end
  ["bytes=#{size}-", "bytes=-0", "bytes=#{"9" * 30}-"].each do |range|
    response = serve(url, { "range" => range })
    assert_equal 416, response.status
    assert_equal "bytes */#{size}", response.header("Content-Range")
    assert_equal "", response.body
    assert_blob_headers response
  end
  ["bytes=4-1", "bytes=0-0,2-2", "lines=0-1", "bytes=x-"].each do |range|
    response = serve(url, { "range" => range })
    assert_equal 200, response.status
    assert_equal bytes, response.body
    assert_blob_headers response
  end
  head = serve(url, { "range" => "bytes=0-0" }, "HEAD")
  assert_equal 200, head.status
  assert_equal size, head.body.bytesize
end

test "a slice that starts like an image is not shown as one (D193)" do
  user = User.create!(name: "rb")
  user.avatar.attach(io: "<b>".b + PNG, filename: "x.html", content_type: "text/html")
  response = serve(user.avatar.url, { "range" => "bytes=3-" })
  assert_equal 206, response.status
  assert_equal PNG, response.body
  assert_equal "application/octet-stream", response.header("Content-Type")
  assert response.header("Content-Disposition").start_with?("attachment")
  user.avatar.attach(io: "", filename: "empty.txt", content_type: "text/plain")
  assert_equal 200, serve(user.avatar.url).status
  empty = serve(user.avatar.url, { "range" => "bytes=0-0" })
  assert_equal 416, empty.status
  assert_equal "bytes */0", empty.header("Content-Range")
end

test "a blob's ETag answers If-None-Match without the file, and If-Range (D193)" do
  user = User.create!(name: "rc")
  user.avatar.attach(io: PNG, filename: "c.png", content_type: "image/png")
  url = user.avatar.url
  tag = serve(url).header("ETag").to_s
  assert tag.start_with?("\"")
  assert_equal 34, tag.bytesize
  refute tag.include?(user.avatar.key)
  [tag, "W/#{tag}", "\"x\", #{tag}", "*"].each do |listed|
    response = serve(url, { "if-none-match" => listed, "range" => "bytes=0-0" })
    assert_equal 304, response.status
    assert_equal "", response.body
    assert_equal tag, response.header("ETag")
    assert_equal "private, max-age=3600", response.header("Cache-Control")
    assert_blob_headers response
  end
  assert_equal 304, serve(url, { "if-none-match" => tag }, "HEAD").status
  assert_equal 200, serve(url, { "if-none-match" => "\"x\"" }).status
  assert_equal 206, serve(url, { "range" => "bytes=0-0", "if-range" => tag }).status
  ["\"x\"", "W/#{tag}", "Tue, 22 Dec 2026 00:00:00 GMT"].each do |condition|
    response = serve(url, { "range" => "bytes=0-0", "if-range" => condition })
    assert_equal 200, response.status
    assert_equal PNG, response.body
  end
  # The same bytes stored again are another blob.
  other = User.create!(name: "rd")
  other.avatar.attach(io: PNG, filename: "c.png", content_type: "image/png")
  refute serve(other.avatar.url).header("ETag").to_s == tag
  # The file is gone: the client's copy is still good, anything else is a 404.
  Cybertrain::Storage.delete_file(user.avatar.key)
  assert_equal 304, serve(url, { "if-none-match" => tag }).status
  assert_equal 404, serve(url).status
  assert_equal 404, serve(url, { "range" => "bytes=0-0" }).status
  assert_equal 404, serve(url, { "if-none-match" => "*" }).status
  assert_equal 404, serve("/rails/active_storage/blobs/redirect/999--x/c.png", { "if-none-match" => "*" }).status
end

Cybertrain::Test.run!
