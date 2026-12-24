# cybertrain-test: standalone -- loads the embed_public fixture's generated Gen::EmbeddedPublic, which gen_app's gen/ defines empty
require "cybertrain/test"
require_relative "support/embedded_public"
require_relative "fixtures/embed_public/gen/public"

# The literals gen/public.rb holds read back, compiled by Spinel, to the
# bytes they were written from, and the file installs its table by itself.
# test/gen_public.rb checks that the generator emits this file.

test "every embedded file reads back byte for byte" do
  EmbeddedPublic::PATHS.each do |path|
    want = EmbeddedPublic.bytes_of(path)
    assert_equal "#{path} #{want.bytes.join(",")}", "#{path} #{Gen::EmbeddedPublic::FILES[path].to_s.bytes.join(",")}"
    assert_equal want.bytes, Cybertrain::PublicFiles.read("public", path).bytes
  end
  assert_equal 512, Gen::EmbeddedPublic::FILES["all.bin"].to_s.bytesize
end

test "loading gen/public.rb installs its table" do
  assert_equal EmbeddedPublic::PATHS.size, Cybertrain::PublicFiles.size
  assert Cybertrain::PublicFiles.embedded?("public", "empty.txt")
end

Cybertrain::Test.run!
