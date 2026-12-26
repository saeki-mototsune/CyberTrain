# cybertrain-test: bundle storage -- the gen_attached fixture defines User, which other fixtures define too (D143)
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/controller"
require_relative "support/schema_tables"

# Image variants without libvips (docs/design.md D177): the program builds
# and runs, variant URLs are made, and only processing raises, naming the
# library. Storage.libvips points at a file that is not there, so this
# holds whether or not the machine has libvips.
require_relative "fixtures/gen_attached/db/schema"
require_relative "fixtures/gen_attached/gen/models/document"
require_relative "fixtures/gen_attached/gen/models/user"
require_relative "fixtures/gen_attached/app/models/document"
require_relative "fixtures/gen_attached/app/models/user"

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.config.storage_root = "tmp/test_storage_variant_missing"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
Cybertrain::Storage.libvips = "/nonexistent/libvips.so.42"

test "without libvips a variant's URL is made, and processing it raises naming the library" do
  user = User.create!(name: "ana")
  user.avatar.attach(io: "\x89PNG\r\n\x1A\n0000IHDR".b, filename: "me.png", content_type: "image/png")
  variant = user.avatar.variant(resize_to_limit: [20, 20])
  assert variant.url.start_with?("/rails/active_storage/representations/redirect/")
  assert !Cybertrain::Storage::Vips.available?
  missing = assert_raises("Cybertrain::Storage::Error") { variant.processed }
  assert_includes missing, "image variants need libvips"
  assert_includes missing, "/nonexistent/libvips.so.42"
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", variant.url, { "host" => "example.test" }, ""))
  assert_raises("Cybertrain::Storage::Error") { Cybertrain::Storage::Endpoint.new(nil).call(ctx) }
  assert_equal 0, Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM active_storage_variant_records") }[0]["n"].to_i
end

test "in a static binary for Linux the message names the build, not a package to install" do
  static = Cybertrain::Storage::Vips.missing_message(false, "Dynamic loading not supported")
  assert_equal "image variants need libvips, which a static binary for Linux cannot open: " \
               "make this application's with a plain `cybertrain build`", static
end

Cybertrain::Test.run!
