require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require_relative "support/file_tree"

# `cybertrain generate active_storage` (docs/design.md D166): the migration
# of Rails' Active Storage tables, written once.
ENV["CYBERTRAIN_TIMESTAMP"] = "20260925120000"
TMP = Dir.mktmpdir("cybertrain-cli-generate-active-storage")
Dir.chdir(TMP)

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

Cybertrain::CLI::NewApp.create("shop", "{ path = \"../cybertrain\" }")

def generate(args)
  Dir.chdir("shop") { Cybertrain::CLI.run(["generate", "active_storage"] + args) }
end

def migrations = Dir.glob("shop/db/migrate/*_create_active_storage_tables.rb")

test "generate active_storage writes Rails' tables in one migration" do
  assert_equal 0, generate([])
  assert_equal 1, migrations.size
  source = File.read(migrations[0])
  assert source.start_with?("class CreateActiveStorageTables < Cybertrain::Migration::Base\n")
  assert_includes source, "create_table :active_storage_blobs do |t|"
  assert_includes source, "t.references :record, null: false, polymorphic: true, index: false"
  assert_includes source, "name: \"index_active_storage_attachments_uniqueness\""
  assert_includes source, "create_table :active_storage_variant_records do |t|"
end

test "a second run leaves the migration as it is" do
  before = File.read(migrations[0])
  assert_equal 0, generate([])
  assert_equal 1, migrations.size
  assert_equal before, File.read(migrations[0])
end

test "generate active_storage takes no argument" do
  assert_equal 1, generate(["extra"])
end

Cybertrain::Test.run!
