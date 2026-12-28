require "stringio"
require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/job"
require "cybertrain/cache"
require "cybertrain/lease"
require "cybertrain/feature"
require "cybertrain/db/stream_table"
require_relative "support/tables"
require_relative "support/services"

# Model callbacks on MySQL, against the server CYBERTRAIN_TEST_MYSQL_URL
# names (script/test-mysql runs this program): what a callback needs of the
# framework on a database that has none of its tables yet, which MySQL
# cannot create inside the save's transaction, and the files of a
# rolled-back save (docs/design.md D264, D166). On the generated models of
# test/fixtures/gen_callback_rollback, as test/model_callbacks_rollback.rb.
require_relative "../fixtures/gen_callback_rollback/db/schema"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_album"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_cover"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_crate"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_disc"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_genre"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_player"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_tagging"
require_relative "../fixtures/gen_callback_rollback/gen/models/rb_track"
require_relative "../fixtures/gen_callback_rollback/gen/concerns/models/concerns/rb_logged"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_album"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_cover"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_crate"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_disc"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_genre"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_player"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_deck"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_jukebox"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_tagging"
require_relative "../fixtures/gen_callback_rollback/app/models/rb_track"
require_relative "../fixtures/gen_callback_rollback/gen/concerns"


URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

CALLBACK_STORAGE = "tmp/test_callback_mysql"
Cybertrain.config.storage_root = CALLBACK_STORAGE

# The fixture's schema as MySQL's DDL.
OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
KEY = "id BIGINT AUTO_INCREMENT PRIMARY KEY"
NAMED = "VARCHAR(255) NOT NULL DEFAULT ''"
TABLES = {
  "active_storage_blobs" => "#{KEY}, `key` VARCHAR(255) NOT NULL, filename VARCHAR(255) NOT NULL, " \
                            "content_type VARCHAR(255), metadata MEDIUMTEXT, service_name VARCHAR(255) NOT NULL, " \
                            "byte_size BIGINT NOT NULL, checksum VARCHAR(255), created_at DATETIME(6) NOT NULL",
  "active_storage_attachments" => "#{KEY}, name VARCHAR(255) NOT NULL, record_type VARCHAR(255) NOT NULL, " \
                                  "record_id BIGINT NOT NULL, blob_id BIGINT NOT NULL, created_at DATETIME(6) NOT NULL",
  "active_storage_variant_records" => "#{KEY}, blob_id BIGINT NOT NULL, variation_digest VARCHAR(255) NOT NULL",
  "action_text_rich_texts" => "#{KEY}, name VARCHAR(255) NOT NULL, body MEDIUMTEXT, record_type VARCHAR(255) NOT NULL, " \
                              "record_id BIGINT NOT NULL, created_at DATETIME(6) NOT NULL, updated_at DATETIME(6) NOT NULL",
  "rb_albums" => "#{KEY}, title #{NAMED}, released TINYINT(1) NOT NULL DEFAULT 0, stock BIGINT",
  "rb_tracks" => "#{KEY}, rb_album_id BIGINT NOT NULL, name #{NAMED}",
  "rb_covers" => "#{KEY}, rb_album_id BIGINT NOT NULL, name #{NAMED}",
  "rb_genres" => "#{KEY}, name #{NAMED}",
  "rb_taggings" => "#{KEY}, rb_album_id BIGINT NOT NULL, rb_genre_id BIGINT NOT NULL"
}

Cybertrain::Job.handle("rb_genre") { |_payload| nil }

# The broadcasts are the package cybertrain-hotwire's. This does with the
# table what its 0.1.0 does: it is created by the first broadcast, and never
# registered with DB.framework_table.
module PackagedStream
  TABLE = "cybertrain_messages"
  @installed_generation = -1

  def self.broadcast(stream, payload)
    install! unless @installed_generation == Cybertrain::DB.generation
    Cybertrain::DB.with do |c|
      c.execute("INSERT INTO cybertrain_messages (stream, payload, created_at) VALUES (?, ?, ?)", [stream, payload, 1])
    end
    nil
  end

  def self.install!
    Cybertrain::DB.with do |c|
      Cybertrain::DB::Dialect.framework_table_install(c, TABLE, Cybertrain::DB::Dialect.stream_table_sql)
    end
    @installed_generation = Cybertrain::DB.generation if Cybertrain::DB.install_lasts?
    nil
  end
end

class PackagedStreamsFeature < Cybertrain::Feature
  def feature_name = "streams"
end

Cybertrain::Features.register_feature(PackagedStreamsFeature.new)

class RbGenre
  after_create { |genre| genre.use_services if genre.name == "services" }

  def use_services
    Cybertrain::Job.enqueue("rb_genre", { id: id })
    PackagedStream.broadcast("rb_genres", "made")
    Cybertrain::Cache.write("rb_genre", "cached")
    Cybertrain::Lease.acquire("rb_genre", "me", 100, ttl: 30)
  end
end

# A table of the framework that cannot be created while REFUSED holds a reason.
REFUSED = Array.new(0) { "" }
TRIED = Array.new(0) { "" }
Cybertrain::DB.framework_table do
  TRIED << "tried"
  raise Cybertrain::DB::Error, REFUSED[0] unless REFUSED.empty?
end

def fresh_db
  MySQLServices.fresh_db(URL, TABLES.keys)
  Cybertrain::DB.with { |c| TABLES.each { |name, columns| c.exec_script("CREATE TABLE #{name} (#{columns})#{OPTIONS}") } }
end

def rows(table)
  Cybertrain::DB.with { |c| Cybertrain::Cast.int(c.execute("SELECT COUNT(*) AS n FROM #{table}")[0]["n"]) }
end

def services_rows
  ["cybertrain_jobs", "cybertrain_messages", "cybertrain_cache", "cybertrain_leases"].map { |table| rows(table) }
end

def upload(text) = Cybertrain::UploadedFile.new("sleeve.txt", "text/plain", text.b)

def stored_files = Dir.glob("#{CALLBACK_STORAGE}/**/*").count { |path| File.file?(path) }

test "a callback enqueues, broadcasts, caches and takes a lease on a database without their tables" do
  fresh_db
  RbGenre.create!(name: "services")
  assert_equal [1, 1, 1, 1], services_rows
end

test "the same in the application's own transaction, whose rollback takes it all back" do
  fresh_db
  RbGenre.transaction do
    RbGenre.create!(name: "services")
    raise Cybertrain::DB::Rollback
  end
  assert_equal 0, RbGenre.count
  assert_equal [0, 0, 0, 0], services_rows
  RbGenre.transaction { RbGenre.create!(name: "services") }
  assert_equal [1, 1, 1, 1], services_rows
end

test "a table that cannot be created is logged once and tried again before the next transaction" do
  log = StringIO.new
  logger = Cybertrain.logger
  Cybertrain.logger = Cybertrain::Logger.new(log)
  REFUSED << "CREATE command denied"
  fresh_db
  TRIED.clear
  2.times { RbGenre.create!(name: "plain") }
  assert_equal 2, TRIED.size
  assert_equal 1, log.string.scan("CREATE command denied").size
  REFUSED.clear
  2.times { RbGenre.create!(name: "plain") }
  assert_equal 3, TRIED.size
  assert_equal 4, RbGenre.count
ensure
  REFUSED.clear
  Cybertrain.logger = logger unless logger.nil?
end

test "a rolled-back save keeps the record's file and deletes the new one" do
  fresh_db
  album = RbAlbum.create!(title: "first")
  album.sleeve.attach(io: "old-bytes", filename: "old.txt", content_type: "text/plain")
  files = stored_files
  album.title = "raise"
  album.sleeve = upload("new-bytes")
  assert_raises(ArgumentError) { album.save }
  assert_equal "old-bytes", RbAlbum.find(album.id).sleeve.download
  assert_equal files, stored_files
  RbAlbum.transaction do
    RbAlbum.find(album.id).sleeve.purge
    raise Cybertrain::DB::Rollback
  end
  RbAlbum.transaction do
    RbAlbum.find(album.id).destroy!
    raise Cybertrain::DB::Rollback
  end
  assert_equal "old-bytes", RbAlbum.find(album.id).sleeve.download
  album.title = "second"
  assert album.save
  assert_equal "new-bytes", RbAlbum.find(album.id).sleeve.download
  assert_equal files, stored_files
  RbAlbum.find(album.id).destroy!
  assert_equal files - 1, stored_files
end

test "a nested record a callback stops leaves no row" do
  fresh_db
  refute RbAlbum.new(title: "a", rb_tracks_attributes: [{ name: "ok" }, { name: "stop" }]).save
  assert_equal 0, RbAlbum.count + RbTrack.count
end

Cybertrain::Test.run!
