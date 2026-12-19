require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# delegated_type (docs/design.md D164) on the checked-in gen/models files
# of test/fixtures/gen_delegated: an Entry is a Message or a Comment.
require_relative "fixtures/gen_delegated/db/schema"
require_relative "fixtures/gen_delegated/gen/models/comment"
require_relative "fixtures/gen_delegated/gen/models/entry"
require_relative "fixtures/gen_delegated/gen/models/message"
require_relative "fixtures/gen_delegated/app/models/comment"
require_relative "fixtures/gen_delegated/app/models/entry"
require_relative "fixtures/gen_delegated/app/models/message"

DELEGATED_FIXTURE = "test/fixtures/gen_delegated"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

hello = Message.create!(subject: "hello")
Entry.create!(title: "first", entryable: hello)
Entry.create!(title: "second", entryable: Comment.create!(content: "nice"))

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(DELEGATED_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{DELEGATED_FIXTURE}/#{path}"), source }
  assert_equal 3, outputs.size
end

test "the role's name, a predicate, a reader and an id per type" do
  first = Entry.find_by!(title: "first")
  assert_equal "message", first.entryable_name
  assert first.message?
  refute first.comment?
  assert_equal "hello", first.message.subject
  assert_nil first.comment
  assert_equal hello.id, first.message_id
  assert_nil first.comment_id
  second = Entry.find_by!(title: "second")
  assert_equal "comment", second.entryable_name
  assert_equal "nice", second.comment.content
  assert_nil second.message
  assert_equal "", Entry.new.entryable_name
end

test "a scope per type" do
  assert_equal ["first"], Entry.messages.to_a.map { |e| e.title }
  assert_equal ["second"], Entry.comments.to_a.map { |e| e.title }
  assert_equal "SELECT * FROM `entries` WHERE `entryable_type` = ?", Entry.messages.to_sql
end

test "the polymorphic reader answers either type, and the type's has_one finds the entry" do
  first = Entry.find_by!(title: "first")
  assert_equal "message hello", first.entryable.summary
  assert_equal "first", hello.entry.title
  assert_equal ["first", "second"], Entry.includes(:entryable).order(:id).to_a.map { |e| e.title }
end

test "dependent: :destroy destroys the entry's message or comment with it" do
  doomed = Message.create!(subject: "bye")
  entry = Entry.create!(title: "third", entryable: doomed)
  entry.destroy
  refute Message.where(id: doomed.id).exists?
  assert Message.where(id: hello.id).exists?
end

# cybertrain-test: standalone -- its fixture defines Comment, which other fixtures define too (D143)
Cybertrain::Test.run!
