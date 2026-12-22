require "tmpdir"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/blob_store/orphans"
require_relative "support/file_tree"

# Cybertrain::BlobStore.orphans and .purge_orphans (docs/design.md D194):
# which files under a temporary root go, against an in-memory database. A
# file's age is set with File.utime.

ORPHANS_ROOT = Dir.mktmpdir("cybertrain-orphans")
ORPHANS_DAY = 86_400

at_exit do
  FileTree.remove(ORPHANS_ROOT)
end

def orphans_store = "#{ORPHANS_ROOT}/uploads"

def age(path, seconds)
  at = Cybertrain::Clock.now - seconds
  File.utime(at, at, path)
  nil
end

# A stored blob last written `seconds` ago; its key.
def blob_aged(seconds)
  key = Cybertrain::BlobStore.new_key
  Cybertrain::BlobStore.write(key, "bytes")
  age(Cybertrain::BlobStore.path_for(key), seconds)
  key
end

def old_blob = blob_aged(3 * ORPHANS_DAY)

def stored?(key) = Cybertrain::BlobStore.exist?(key)

def run_sql(sql)
  Cybertrain::DB.with { |c| c.exec_script(sql) }
  nil
end

def refusal
  message = "not refused"
  begin
    Cybertrain::BlobStore.purge_orphans
  rescue Cybertrain::BlobStore::PurgeRefused => e
    message = e.message
  end
  message
end

# An empty store and a database with one attachment (posts.cover_key), a
# table keeping keys under another name, and the jobs table.
def orphans_setup
  FileTree.remove(orphans_store)
  Cybertrain::BlobStore.root = orphans_store
  Cybertrain::DB.connect(":memory:", size: 1)
  run_sql("CREATE TABLE posts (id INTEGER PRIMARY KEY, title VARCHAR, cover_key VARCHAR NOT NULL DEFAULT '', " \
          "deleted_at DATETIME); " \
          "CREATE TABLE old_files (id INTEGER PRIMARY KEY, \"blob\" TEXT, size INTEGER, meta JSON); " \
          "CREATE TABLE cybertrain_jobs (id INTEGER PRIMARY KEY, concurrency_key VARCHAR);")
end

test "an old file no row names is removed, one a row names is kept" do
  orphans_setup
  kept = old_blob
  gone = old_blob
  run_sql("INSERT INTO posts (cover_key) VALUES (''), ('#{kept}')")
  assert_equal 1, Cybertrain::BlobStore.purge_orphans
  assert stored?(kept)
  refute stored?(gone)
  assert_equal 0, Cybertrain::BlobStore.purge_orphans
end

test "a soft-deleted row still keeps its file" do
  orphans_setup
  key = old_blob
  run_sql("INSERT INTO posts (cover_key, deleted_at) VALUES ('#{key}', '2026-01-01 00:00:00')")
  assert_equal 0, Cybertrain::BlobStore.purge_orphans
  assert stored?(key)
end

test "a file younger than older_than is kept" do
  orphans_setup
  young = blob_aged(ORPHANS_DAY)
  fresh = blob_aged(0)
  assert_equal 0, Cybertrain::BlobStore.purge_orphans
  assert_equal 1, Cybertrain::BlobStore.purge_orphans(older_than: 3600)
  refute stored?(young)
  assert stored?(fresh)
  assert_raises("ArgumentError") { Cybertrain::BlobStore.purge_orphans(older_than: -1) }
end

test "orphans lists the paths and removes nothing" do
  orphans_setup
  first = old_blob
  used = old_blob
  run_sql("INSERT INTO posts (cover_key) VALUES ('#{used}')")
  assert_equal [Cybertrain::BlobStore.path_for(first)], Cybertrain::BlobStore.orphans
  assert stored?(first)
  assert stored?(used)
end

test "a key in a column under any other name keeps its file, named in columns: or not" do
  orphans_setup
  key = old_blob
  run_sql("INSERT INTO old_files (\"blob\") VALUES ('#{key}')")
  assert_equal 0, Cybertrain::BlobStore.purge_orphans
  assert_equal 0, Cybertrain::BlobStore.purge_orphans(columns: ["old_files.blob"])
  assert stored?(key)
end

test "a name in columns: that is no string or text column raises and removes nothing" do
  orphans_setup
  key = old_blob
  ["posts.photo", "blob", "old_files.size", "old_files.meta", "posts.id", ""].each do |name|
    message = ""
    begin
      Cybertrain::BlobStore.purge_orphans(columns: [name])
    rescue ArgumentError => e
      message = e.message
    end
    assert_equal "columns: the database has no string or text column #{name.inspect} (write \"table.column\")", message
  end
  assert stored?(key)
end

test "without a key column nothing is removed; the jobs table's is not one" do
  orphans_setup
  run_sql("DROP TABLE posts")
  key = old_blob
  puts refusal
  assert stored?(key)
  # Naming the column that holds the keys is enough.
  assert_equal 1, Cybertrain::BlobStore.purge_orphans(columns: ["old_files.blob"])
  refute stored?(key)
end

test "inside a transaction nothing is removed" do
  orphans_setup
  key = old_blob
  message = ""
  Cybertrain::DB.transaction { message = refusal }
  puts message
  assert stored?(key)
end

test "an interrupted write's temporary file goes once it is old" do
  orphans_setup
  shard = File.dirname(Cybertrain::BlobStore.path_for(old_blob))
  name = File.basename(shard)
  stale = "#{shard}/.#{name}#{"0" * 30}.deadbeef.tmp"
  young = "#{shard}/.#{name}#{"1" * 30}.deadbeef.tmp"
  other = "#{shard}/.#{name}#{"2" * 30}-deadbeef.tmp"
  [stale, young, other].each { |path| File.write(path, "half") }
  [stale, other].each { |path| age(path, 3 * ORPHANS_DAY) }
  assert Cybertrain::BlobStore.orphans.include?(stale)
  assert_equal 2, Cybertrain::BlobStore.purge_orphans
  refute File.exist?(stale)
  assert File.exist?(young)
  assert File.exist?(other)
end

test "files the store did not write, symlinks and directories are left alone" do
  orphans_setup
  Cybertrain::BlobStore.make_directory("#{orphans_store}/ab")
  Cybertrain::BlobStore.make_directory("#{orphans_store}/ab/#{"ab" + "d" * 30}")
  Cybertrain::BlobStore.make_directory("#{ORPHANS_ROOT}/outside")
  outside = "#{ORPHANS_ROOT}/outside/#{"cd" + "0" * 30}"
  paths = ["#{orphans_store}/.gitkeep", "#{orphans_store}/#{"a" * 32}", "#{orphans_store}/ab/notes.txt",
           "#{orphans_store}/ab/#{"cd" + "0" * 30}", "#{orphans_store}/ab/#{"AB" + "0" * 30}", outside]
  paths.each do |path|
    File.write(path, "x")
    age(path, 3 * ORPHANS_DAY)
  end
  link = "#{orphans_store}/ab/#{"ab" + "e" * 30}"
  File.symlink(outside, link)
  # A shard directory that is itself a link elsewhere.
  File.symlink("#{ORPHANS_ROOT}/outside", "#{orphans_store}/cd")
  assert_equal 0, Cybertrain::BlobStore.orphans.size
  assert_equal 0, Cybertrain::BlobStore.purge_orphans
  paths.each { |path| assert File.exist?(path) }
  assert File.symlink?(link)
end

test "more files than one query looks up" do
  orphans_setup
  kept = Array.new(0) { "" }
  601.times { |i| i % 2 == 0 ? kept << old_blob : old_blob }
  # Half of the kept ones only in a column no name gives away.
  kept.each_with_index do |key, i|
    run_sql(i % 2 == 0 ? "INSERT INTO posts (cover_key) VALUES ('#{key}')" : "INSERT INTO posts (title) VALUES ('#{key}')")
  end
  assert_equal 300, Cybertrain::BlobStore.purge_orphans
  assert_equal 301, kept.count { |key| stored?(key) }
end

test "a store nothing was written to has no orphans" do
  orphans_setup
  assert_equal 0, Cybertrain::BlobStore.orphans.size
  assert_equal 0, Cybertrain::BlobStore.purge_orphans
end

Cybertrain::Test.run!
