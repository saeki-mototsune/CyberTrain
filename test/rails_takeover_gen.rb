require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/models_emitter"

# The checked-in gen/models files of test/fixtures/rails_takeover are what
# the model generator writes from the db/schema.rb that `db schema` made of a
# database Rails 8.1 created (docs/design.md D223): test/rails_takeover.rb
# drives them. Apart from it for test/polymorphic_gen.rb's reason
# (docs/spinel-feedback.md BC).
require_relative "fixtures/rails_takeover/db/schema"

TAKEOVER_GEN_FIXTURE = "test/fixtures/rails_takeover"

test "the checked-in gen/models files match the emitter, and the join table has none" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(TAKEOVER_GEN_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  assert_equal ["gen/models/comment.rb", "gen/models/photo.rb", "gen/models/post.rb", "gen/models/shop.rb",
                "gen/models/tag.rb"], outputs.keys
  outputs.each do |path, source|
    Cybertrain::Test.count_assertion
    flunk("fixture stale: #{path}") unless File.read(TAKEOVER_GEN_FIXTURE + "/" + path) == source
  end
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- the gen model scan sees other tests' model classes, whose associations name columns its fixture lacks (D143)
