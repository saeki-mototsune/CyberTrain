require "cybertrain/test"
require "cybertrain/render_json"
require "set"

# `render json:` of a Set (docs/design.md D270), apart from
# test/render_json.rb: that program with a Set in it takes Spinel more than
# ten minutes.

test "a Set is a list, wherever it stands" do
  assert_equal "[1,\"b\"]", Cybertrain::RenderJson.json_text(Set.new([1, "b"]), nil)
  value = { "tags" => Set.new(["x", :y]), "none" => Set.new, "in" => [Set.new([Set.new([2])])] }
  assert_equal %({"tags":["x","y"],"none":[],"in":[[[2]]]}), Cybertrain::RenderJson.json_text(value, nil)
end

Cybertrain::Test.run!
