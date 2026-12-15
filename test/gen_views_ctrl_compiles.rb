require "cybertrain/test"
require_relative "fixtures/embed_ctrl/gen/views"

# gen/views.rb escapes control bytes (ESC, DEL, NUL) as \u00XX in its
# string literals; the compiled literal reads back to the original bytes.
# Also runs under CRuby.
#
# The template is spelled out as bytes here, not kept as an .erb fixture:
# a NUL byte in a committed .erb file is a parse error to CodeQL's Ruby
# extractor. test/gen_views.rb checks that gen/views.rb is what the
# generator emits for these bytes.

CTRL_BYTES = [101, 115, 99, 27, 124, 100, 101, 108, 127, 124,
              230, 151, 165, 0, 230, 156, 172, 10,
              110, 111, 114, 109, 97, 108, 32, 108, 105, 110, 101, 10]

test "a template with control bytes round-trips byte for byte" do
  assert_equal CTRL_BYTES, Gen::Views::SOURCES["pages/ctrl.html.erb"].bytes
  assert_equal 1, Gen::Views::SOURCES.size
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the embed_ctrl fixture's generated Gen::Views, which embed_app defines differently (D143)
