require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/active_record"
require "cybertrain/schema"
require_relative "support/schema_tables"

# Every form of a model's declarations that Rails 8 takes and gen reads
# (docs/design.md D267): the checked-in gen/ of
# test/fixtures/gen_model_declarations_rails with its app/models files,
# loaded as gen/app.rb loads them and driven against SQLite. What each test
# expects is what the same models answer under ActiveRecord 8.0.2.
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_model_declarations_rails/db/schema"
require_relative "fixtures/gen_model_declarations_rails/gen/concerns/models/concerns/mr_leveled"
require_relative "fixtures/gen_model_declarations_rails/gen/concerns/models/concerns/mr_ranked"
require_relative "fixtures/gen_model_declarations_rails/gen/lifted/models/application_record"
require_relative "fixtures/gen_model_declarations_rails/app/models/mr_device"
require_relative "fixtures/gen_model_declarations_rails/gen/models/mr_post"
require_relative "fixtures/gen_model_declarations_rails/gen/models/mr_task"
require_relative "fixtures/gen_model_declarations_rails/app/models/mr_post"
require_relative "fixtures/gen_model_declarations_rails/app/models/mr_note"
require_relative "fixtures/gen_model_declarations_rails/gen/lifted/models/mr_task"
require_relative "fixtures/gen_model_declarations_rails/gen/concerns"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def titles(relation) = relation.to_a.map { |post| post.title }

MrPost.create!(title: "one", slug: "a", views: 5)
MrPost.create!(title: "two", views: 50)
MrPost.create!(title: "10%", slug: "c", views: 500)
MrNote.create!(title: "ten", views: 1000)

test "a scope's lambda in every spelling, over several lines, with a default" do
  assert_equal ["10%", "ten"], titles(MrPost.popular)
  assert_equal ["two", "10%", "ten"], titles(MrPost.popular(50))
  assert_equal ["one", "two"], titles(MrPost.in_words)
  assert_equal ["one", "two"], titles(MrPost.small_pages)
  assert_equal 4, MrPost.everything.count
end

test "a scope whose body answers nil is the relation it is called on" do
  assert_equal ["ten", "10%", "two", "one"], titles(MrPost.sorted_by("views"))
  assert_equal ["10%", "one", "ten", "two"], titles(MrPost.sorted_by("title"))
  assert_equal ["one", "two"], titles(MrPost.where("views < 100").sorted_by("size"))
  assert_equal ["two"], titles(MrPost.titled("two"))
  assert_equal ["one"], titles(MrPost.where(views: 5).titled(nil))
  assert_equal ["one"], titles(MrPost.mine?(5))
  assert_equal 4, MrPost.mine?(nil).count
end

test "a scope with next and return" do
  assert_equal [], titles(MrPost.searched(nil))
  assert_equal ["ten"], titles(MrPost.where(views: 1000).searched(""))
  assert_equal ["10%"], titles(MrPost.searched("0%"))
  assert_equal ["two", "10%"], titles(MrPost.between(10, most: 500))
  assert_equal ["10%"], titles(MrPost.between(10, slugged: true))
end

test "a scope with keywords, a splat and options, and one that calls others" do
  assert_equal ["ten", "10%", "two"], titles(MrPost.hot("views"))
  assert_equal ["10%", "ten"], titles(MrPost.where("views > 5").hot("title", least: 60))
  assert_equal ["one", "two"], titles(MrPost.tagged("one", "two"))
  assert_equal ["two"], titles(MrPost.having_all(title: "two", views: 50))
end

test "the scopes of a concern, of the class above and of an STI subclass read their own constants" do
  assert_equal ["two", "10%", "ten"], titles(MrPost.ranked)
  assert_equal ["one", "two"], titles(MrPost.paged)
  assert_equal ["ten"], titles(MrNote.ranked.paged(5))
  assert_equal ["ten"], titles(MrNote.short)
  assert_equal ["ten"], titles(MrNote.famous)
  assert_equal [], titles(MrNote.famous(least: 2000))
end

test "enums of words, of constants and of keywords" do
  task = MrTask.create!(size: :large, device: :ios, kind: "to do", rank: :first_class)
  task = MrTask.find(task.id)
  assert_equal ["open", "low", "large", "ios", "to do", "first_class", "so so"],
               [task.state, task.level, task.size, task.device, task.kind, task.rank, task.mood]
  assert task.is_open?
  assert task.large_size?
  assert task.kind_to_do?
  assert task.first_class?
  refute task.good?
  refute task.respond_to?(:ios?)
  refute MrTask.respond_to?(:low)
  assert_equal 1, MrTask.is_open.large_size.ios.first_class.so_so.count
  assert_equal 0, MrTask.not_kind_to_do.count
  assert_equal 1, MrTask.where(level: "low", size: :large, device: "ios").count
  assert_equal({ "small" => 1, "large" => 1000 }, MrTask.sizes)
  assert_equal({ "android" => "Android", "ios" => "iOS" }, MrTask.devices)
  assert_equal({ "low" => "low", "high" => "high" }, MrTask.levels)
  task.is_shut!
  assert_equal "shut", MrTask.find(task.id).state
  task.kind = "other"
  refute task.valid?
  assert_equal ["Kind is not included in the list"], task.errors.full_messages
  task.kind = nil
  assert task.valid?
end

Cybertrain::Test.run!
