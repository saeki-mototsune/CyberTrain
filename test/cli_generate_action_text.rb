require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require_relative "support/file_tree"

# `cybertrain generate action_text` (docs/design.md D168): the migration
# of Rails' Action Text table, written once.
ENV["CYBERTRAIN_TIMESTAMP"] = "20260925120000"
TMP = Dir.mktmpdir("cybertrain-cli-generate-action-text")
Dir.chdir(TMP)

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

Cybertrain::CLI::NewApp.create("shop", "{ path = \"../cybertrain\" }")

def generate(args)
  Dir.chdir("shop") { Cybertrain::CLI.run(["generate", "action_text"] + args) }
end

def migrations = Dir.glob("shop/db/migrate/*_create_action_text_tables.rb")

test "generate action_text writes Rails' table in one migration" do
  assert_equal 0, generate([])
  assert_equal 1, migrations.size
  source = File.read(migrations[0])
  assert source.start_with?("class CreateActionTextTables < Cybertrain::Migration::Base\n")
  assert_includes source, "create_table :action_text_rich_texts do |t|"
  assert_includes source, "t.references :record, null: false, polymorphic: true, index: false"
  assert_includes source, "name: \"index_action_text_rich_texts_uniqueness\""
end

test "a second run leaves the migration as it is" do
  before = File.read(migrations[0])
  assert_equal 0, generate([])
  assert_equal 1, migrations.size
  assert_equal before, File.read(migrations[0])
end

test "generate action_text takes no argument" do
  assert_equal 1, generate(["extra"])
end

Cybertrain::Test.run!
