require "tmpdir"
require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/blob_store/orphans"
require_relative "support/tables"
require_relative "../support/file_tree"

# Cybertrain::BlobStore.purge_orphans (docs/design.md D194) on MySQL: the
# columns are found in information_schema and the keys looked up under
# MySQL's collations. What does not depend on the database is
# test/blob_store_orphans.rb's. The program creates its own tables
# (orphan_*) and drops them at the end: the sweep reads every table of the
# database, so what other programs left there is searched too.

ORPHANS_URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if ORPHANS_URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

ORPHANS_ROOT = Dir.mktmpdir("cybertrain-orphans")
ORPHANS_TABLES = ["orphan_posts", "orphan_files"]
Cybertrain::BlobStore.root = "#{ORPHANS_ROOT}/uploads"
Cybertrain::DB.connect(ORPHANS_URL, size: 1)

at_exit do
  FileTree.remove(ORPHANS_ROOT)
end

def run_sql(sql)
  Cybertrain::DB.with { |c| c.exec_script(sql) }
  nil
end

def orphans_setup
  FileTree.remove(Cybertrain::BlobStore.root)
  Cybertrain::DB.with { |c| MySQLTestTables.drop(c, ORPHANS_TABLES) }
  run_sql("CREATE TABLE orphan_posts (id BIGINT AUTO_INCREMENT PRIMARY KEY, cover_key VARCHAR(255) NOT NULL DEFAULT ''); " \
          "CREATE TABLE orphan_files (id BIGINT AUTO_INCREMENT PRIMARY KEY, `blob` CHAR(32) COLLATE utf8mb4_0900_ai_ci, " \
          "note MEDIUMTEXT, size BIGINT);")
end

# A stored blob three days old; its key.
def old_blob
  key = Cybertrain::BlobStore.new_key
  Cybertrain::BlobStore.write(key, "bytes")
  at = Cybertrain::Clock.now - 3 * 86_400
  File.utime(at, at, Cybertrain::BlobStore.path_for(key))
  key
end

def stored?(key) = Cybertrain::BlobStore.exist?(key)

test "purge_orphans keeps a file any string or text column names" do
  orphans_setup
  cover = old_blob
  char = old_blob
  text = old_blob
  gone = old_blob
  run_sql("INSERT INTO orphan_posts (cover_key) VALUES (''), ('#{cover}'); " \
          "INSERT INTO orphan_files (`blob`, note) VALUES ('#{char.upcase}', NULL), (NULL, '#{text}');")
  assert_equal [Cybertrain::BlobStore.path_for(gone)], Cybertrain::BlobStore.orphans
  assert_equal 1, Cybertrain::BlobStore.purge_orphans
  assert stored?(cover)
  assert stored?(char)
  assert stored?(text)
  refute stored?(gone)
end

test "columns: names a string or text column of the database" do
  orphans_setup
  key = old_blob
  run_sql("INSERT INTO orphan_files (`blob`) VALUES ('#{key}')")
  assert_equal 0, Cybertrain::BlobStore.purge_orphans(columns: ["orphan_files.blob", "orphan_files.note"])
  assert_raises("ArgumentError") { Cybertrain::BlobStore.purge_orphans(columns: ["orphan_files.size"]) }
  assert stored?(key)
end

test "inside a transaction nothing is removed" do
  orphans_setup
  key = old_blob
  Cybertrain::DB.transaction do
    assert_raises("Cybertrain::BlobStore::PurgeRefused") { Cybertrain::BlobStore.purge_orphans }
  end
  assert stored?(key)
  Cybertrain::DB.with { |c| MySQLTestTables.drop(c, ORPHANS_TABLES) }
end

Cybertrain::Test.run!
