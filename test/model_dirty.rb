require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# Dirty tracking as the model generator writes it (docs/design.md D138):
# the checked-in gen/models file of test/fixtures/gen_dirty, with the
# fixture's app/models file, driven against SQLite. Post has a column of
# each kind the snapshots treat apart (string, integer, boolean,
# datetime, json, enum, decimal) and callbacks that read the changes. SQLite is
# FFI, so the snapshot comes from the compiled binary (spikes/NOTES.md
# rule 23).
require_relative "fixtures/gen_dirty/db/schema"
require_relative "fixtures/gen_dirty/gen/models/post"
require_relative "fixtures/gen_dirty/app/models/post"

DIRTY_FIXTURE = "test/fixtures/gen_dirty"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def reset_posts
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM posts; DELETE FROM sqlite_sequence;") }
  SAVE_LOG.clear
end

def saved_post(title)
  post = Post.new(title: title)
  post.save!
  Post.find(post.id)
end

test "the checked-in gen/models file matches the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(DIRTY_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  assert_equal ["gen/models/post.rb"], outputs.keys
  outputs.each do |path, source|
    Cybertrain::Test.count_assertion
    flunk("fixture stale: #{path}") unless File.read(DIRTY_FIXTURE + "/" + path) == source
  end
end

test "a loaded record has no changes until an attribute is assigned another value" do
  reset_posts
  post = saved_post("first")
  refute post.changed?
  assert_equal [], post.changed
  refute post.title_changed?
  post.title = "first"
  refute post.title_changed?
  post.title = "second"
  assert post.changed?
  assert post.title_changed?
  assert post.will_save_change_to_title?
  assert post.has_changes_to_save?
  assert post.attribute_changed?(:title)
  assert post.attribute_changed?("title")
  refute post.attribute_changed?(:views)
  assert_equal "first", post.title_was
  assert_equal "first", post.title_in_database
  assert_equal ["first", "second"], post.title_change
  assert_equal ["title"], post.changed
  assert_equal ["title"], post.changed_attribute_names_to_save
  post.title = "first"
  refute post.changed?
  assert post.title_change.nil?
end

test "a new record's changes are from the column defaults" do
  post = Post.new(title: "new", views: 3)
  assert post.changed?
  assert_equal ["title", "views"], post.changed
  assert_equal "", post.title_was
  assert_equal 0, post.views_was
  assert_equal [0, 3], post.views_change
  refute post.published_changed?
  assert_equal "draft", post.status_was
  refute post.status_changed?
end

test "each column type compares by value" do
  reset_posts
  post = saved_post("types")
  post.views = 0
  post.published = false
  post.published_at = nil
  refute post.changed?
  post.views = 7
  post.published = true
  post.published_at = Time.utc(2026, 12, 15, 9, 0, 0)
  assert_equal ["views", "published", "published_at"], post.changed
  assert_equal [0, 7], post.views_change
  assert_equal [false, true], post.published_change
  assert post.published_at_was.nil?
  post.save!
  again = Post.find(post.id)
  again.published_at = Time.utc(2026, 12, 15, 9, 0, 0)
  refute again.published_at_changed?
end

test "an enum compares its stored values and answers labels" do
  reset_posts
  post = saved_post("enum")
  post.status = :live
  assert post.status_changed?
  assert_equal "draft", post.status_was
  assert_equal ["draft", "live"], post.status_change
  post.status = "draft"
  refute post.status_changed?
  post.live!
  assert post.saved_change_to_status?
  assert_equal ["draft", "live"], post.saved_change_to_status
end

test "a json column: unread is unchanged, a Hash changed in place is a change" do
  reset_posts
  post = Post.new(title: "json", meta: { "k" => 1 })
  post.save!
  found = Post.find(post.id)
  refute found.meta_changed?
  assert_equal({ "k" => 1 }, found.meta)
  refute found.meta_changed?
  found.meta["k"] = 2
  assert found.meta_changed?
  assert_equal({ "k" => 1 }, found.meta_was)
  found.meta["k"] = 1
  refute found.meta_changed?
  found.meta = { "k" => 3 }
  assert_equal [{ "k" => 1 }, { "k" => 3 }], found.meta_change
  found.save!
  assert found.saved_change_to_meta?
  refute found.meta_changed?
  assert_equal({ "k" => 1 }, found.meta_before_last_save)
end

test "save moves the changes to the saved changes; the callbacks see each side" do
  reset_posts
  post = saved_post("before")
  SAVE_LOG.clear
  post.title = "after"
  post.views = 5
  post.save!
  assert_equal "title was before", post.note
  assert_equal ["after_save changed?=false title=true views=true"], SAVE_LOG
  refute post.changed?
  assert post.saved_changes?
  assert post.saved_change_to_title?
  assert post.title_previously_changed?
  assert post.saved_change_to_attribute?(:views)
  assert post.attribute_previously_changed?("note")
  assert_equal ["before", "after"], post.saved_change_to_title
  assert_equal "before", post.title_before_last_save
  assert_equal "before", post.title_previously_was
  assert_equal "after", post.title_was
  assert_equal ["before", "after"], post.saved_changes["title"]
  assert_equal [0, 5], post.previous_changes["views"]
  assert post.saved_changes.key?("updated_at")
  post.save!
  refute post.saved_change_to_title?
  refute post.saved_change_to_views?
end

test "changes holds typed values, as the readers answer them" do
  reset_posts
  post = saved_post("typed")
  at = Time.utc(2026, 12, 15, 9, 0, 0)
  post.published = true
  post.published_at = at
  post.status = :live
  post.meta = { "a" => [1, 2] }
  changes = post.changes
  assert_equal ["published", "published_at", "meta", "status"], changes.keys
  assert_equal [false, true], changes["published"]
  assert changes["published_at"][0].nil?
  stamp = changes["published_at"][1]
  assert stamp.is_a?(Time)
  assert_equal at, stamp
  assert_equal [nil, { "a" => [1, 2] }], changes["meta"]
  assert_equal ["draft", "live"], changes["status"]
  assert_equal changes, post.changes_to_save
  post.save!
  assert_equal [nil, at], post.saved_changes["published_at"]
  assert_equal [false, true], post.previous_changes["published"]
end

test "restore and clear" do
  reset_posts
  post = saved_post("keep")
  post.title = "lose"
  post.views = 9
  post.restore_title!
  assert_equal "keep", post.title
  assert_equal ["views"], post.changed
  post.title = "lose"
  post.restore_attributes
  assert_equal "keep", post.title
  assert_equal 0, post.views
  refute post.changed?
  post.title = "kept"
  post.clear_changes_information
  refute post.changed?
  assert_equal "kept", post.title_was
  refute post.saved_changes?
end

test "reload and update_columns leave nothing to save" do
  reset_posts
  post = saved_post("reload")
  post.title = "changed"
  post.reload
  refute post.changed?
  assert_equal "reload", post.title
  post.title = "column"
  post.views = 4
  post.update_columns(title: "column")
  assert_equal ["views"], post.changed
  assert_equal "column", post.title_was
end

test "a record loaded through select has no change on the columns left out" do
  reset_posts
  saved_post("partial")
  post = Post.select(:title).first
  refute post.changed?
  post.title = "x"
  assert_equal ["title"], post.changed
end

test "a create is a saved change of the id, from 0" do
  reset_posts
  post = Post.new(title: "id")
  refute post.id_changed?
  post.save!
  assert post.saved_change_to_id?
  assert_equal [0, post.id], post.saved_change_to_id
  assert_equal [0, post.id], post.saved_changes["id"]
  refute Post.find(post.id).id_changed?
end

test "a json column compares objects: another key order is no change" do
  reset_posts
  post = Post.new(title: "order", meta: { "a" => 1, "b" => 2 })
  post.save!
  found = Post.find(post.id)
  found.meta = { "b" => 2, "a" => 1 }
  refute found.meta_changed?
end

test "a decimal's snapshot is the value stored, rounded to the scale" do
  reset_posts
  post = Post.new(title: "price", price: 9.999)
  post.save!
  assert_equal 10.0, post.price_in_database
  post.price = 10.0
  refute post.price_changed?
end

test "update_columns leaves the column out of the last save's changes" do
  reset_posts
  post = Post.new(title: "one")
  post.save!
  post.title = "two"
  post.save!
  assert post.saved_change_to_title?
  post.update_columns(title: "three")
  refute post.saved_change_to_title?
  refute post.title_changed?
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_dirty fixture models (Post), which gen_app defines differently (D143)
