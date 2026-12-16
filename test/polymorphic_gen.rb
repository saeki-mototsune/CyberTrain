require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/models_emitter"

# The checked-in gen/models files of test/fixtures/gen_poly are what the
# model generator writes (docs/design.md D94): test/polymorphic.rb drives
# them. Apart from it because, with the generator and those models in one
# program, Spinel's analysis does not finish (docs/spinel-feedback.md BC).
require_relative "fixtures/gen_poly/db/schema"

POLY_GEN_FIXTURE = "test/fixtures/gen_poly"

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(POLY_GEN_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  assert_equal ["gen/models/comment.rb", "gen/models/note.rb", "gen/models/photo.rb", "gen/models/post.rb"],
               outputs.keys
  outputs.each do |path, source|
    Cybertrain::Test.count_assertion
    flunk("fixture stale: #{path}") unless File.read(POLY_GEN_FIXTURE + "/" + path) == source
  end
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- the gen model scan sees other tests' model classes, whose associations name columns its fixture lacks (D143)
