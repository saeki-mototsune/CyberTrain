require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"

# test/model_delegated_type.rb on MySQL, against the server
# CYBERTRAIN_TEST_MYSQL_URL names (script/test-mysql runs this program):
# delegated_type (docs/design.md D164) on the checked-in generated models
# of test/fixtures/gen_delegated, with the original's tests and its
# snapshot (test/model_delegated_type.rb.expected, copied). What differs
# from the original: the database (the fixture schema's tables as
# hand-written MySQL DDL, dropped first).
require_relative "../fixtures/gen_delegated/db/schema"
require_relative "../fixtures/gen_delegated/gen/models/comment"
require_relative "../fixtures/gen_delegated/gen/models/entry"
require_relative "../fixtures/gen_delegated/gen/models/message"
require_relative "../fixtures/gen_delegated/app/models/comment"
require_relative "../fixtures/gen_delegated/app/models/entry"
require_relative "../fixtures/gen_delegated/app/models/message"

DELEGATED_FIXTURE = "test/fixtures/gen_delegated"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

TABLE_OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
CREATE_TABLES_SQL =
  "CREATE TABLE entries (id BIGINT AUTO_INCREMENT PRIMARY KEY, entryable_type VARCHAR(255) NOT NULL, " \
  "entryable_id BIGINT NOT NULL, title VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE messages (id BIGINT AUTO_INCREMENT PRIMARY KEY, subject VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};" \
  "CREATE TABLE comments (id BIGINT AUTO_INCREMENT PRIMARY KEY, content VARCHAR(255) NOT NULL)#{TABLE_OPTIONS};"
Cybertrain::DB.connect(URL, size: 1)
Cybertrain::DB.with { |c| MySQLTestTables.drop(c, ["entries", "messages", "comments"]) }
Cybertrain::DB.with { |c| c.exec_script(CREATE_TABLES_SQL) }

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
  assert_equal "SELECT * FROM `entries` WHERE `entryable_type` = ?", Entry.messages.bound_sql__sql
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

Cybertrain::Test.run!
