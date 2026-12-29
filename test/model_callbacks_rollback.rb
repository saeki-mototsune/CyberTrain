# cybertrain-test: bundle storage -- it sets the storage root as the attachment tests do (D143)
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/job"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require "cybertrain/generator/concerns_emitter"
require_relative "support/schema_tables"

# What a save or a destroy that a callback stops, or that rolls back,
# leaves behind (docs/design.md D264, D139, D151, D166): the stored files,
# the nested records and their parent, what was to be written, the
# application's own transaction around it; and the callbacks an STI parent
# leaves to its subclasses. On test/fixtures/gen_callback_rollback.
require_relative "fixtures/gen_callback_rollback/db/schema"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_album"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_cover"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_crate"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_disc"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_genre"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_player"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_tagging"
require_relative "fixtures/gen_callback_rollback/gen/models/rb_track"
require_relative "fixtures/gen_callback_rollback/gen/concerns/models/concerns/rb_logged"
require_relative "fixtures/gen_callback_rollback/app/models/rb_album"
require_relative "fixtures/gen_callback_rollback/app/models/rb_cover"
require_relative "fixtures/gen_callback_rollback/app/models/rb_crate"
require_relative "fixtures/gen_callback_rollback/app/models/rb_disc"
require_relative "fixtures/gen_callback_rollback/app/models/rb_genre"
require_relative "fixtures/gen_callback_rollback/app/models/rb_player"
require_relative "fixtures/gen_callback_rollback/app/models/rb_deck"
require_relative "fixtures/gen_callback_rollback/app/models/rb_jukebox"
require_relative "fixtures/gen_callback_rollback/app/models/rb_tagging"
require_relative "fixtures/gen_callback_rollback/app/models/rb_track"
require_relative "fixtures/gen_callback_rollback/gen/concerns"

ROLLBACK_FIXTURE = "test/fixtures/gen_callback_rollback"
ROLLBACK_STORAGE = "tmp/test_callback_rollback"

Cybertrain.config.storage_root = ROLLBACK_STORAGE
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(CALLBACK_ROLLBACK_SCHEMA)) }

def upload(text) = Cybertrain::UploadedFile.new("sleeve.txt", "text/plain", text.b)

def stored?(key) = File.file?(Cybertrain::Storage.path_for(key))

# How many files the storage holds.
def stored_files = Dir.glob("#{ROLLBACK_STORAGE}/**/*").count { |path| File.file?(path) }

def clean_slate
  %w[action_text_rich_texts active_storage_attachments active_storage_blobs rb_tracks rb_covers rb_taggings
     rb_genres rb_albums rb_discs rb_crates rb_players].each do |table|
    Cybertrain::DB.with { |c| c.execute("DELETE FROM #{table}") }
  end
  RB_LOG.clear
end

# An album whose sleeve holds "old-bytes".
def album_with_sleeve
  album = RbAlbum.create!(title: "first")
  album.sleeve.attach(io: "old-bytes", filename: "old.txt", content_type: "text/plain")
  album
end

test "the checked-in gen files match the emitters (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(ROLLBACK_FIXTURE + "/app/models")
  Cybertrain::Gen::ModelsEmitter.outputs(CALLBACK_ROLLBACK_SCHEMA, infos).each do |path, source|
    assert_equal File.read("#{ROLLBACK_FIXTURE}/#{path}"), source
  end
  concerns = Cybertrain::Gen::ConcernScan.scan_dir(ROLLBACK_FIXTURE + "/app/models")
  Cybertrain::Gen::ConcernsEmitter.module_files(concerns).each do |path, source|
    assert_equal File.read("#{ROLLBACK_FIXTURE}/#{path}"), source
  end
end

test "a file replaced in a save that raises is still there, and the new one is gone" do
  clean_slate
  album = album_with_sleeve
  key = album.sleeve.key
  files = stored_files
  album.title = "raise"
  album.sleeve = upload("new-bytes")
  assert_raises(ArgumentError) { album.save }
  found = RbAlbum.find(album.id)
  assert_equal "first", found.title
  assert_equal "old-bytes", found.sleeve.download
  assert_equal files, stored_files
  # The same record saved again still has the new file to write.
  album.title = "again"
  assert album.save
  assert_equal "new-bytes", RbAlbum.find(album.id).sleeve.download
  refute stored?(key)
  assert_equal files, stored_files
end

test "a replaced, purged or destroyed file goes with the COMMIT of the application's transaction" do
  clean_slate
  album = album_with_sleeve
  key = album.sleeve.key
  files = stored_files
  RbAlbum.transaction do
    album.update!(sleeve: upload("in between"))
    assert stored?(key)
    raise Cybertrain::DB::Rollback
  end
  assert_equal "old-bytes", RbAlbum.find(album.id).sleeve.download
  assert_equal files, stored_files
  RbAlbum.transaction do
    RbAlbum.find(album.id).sleeve.purge
    raise Cybertrain::DB::Rollback
  end
  assert_equal "old-bytes", RbAlbum.find(album.id).sleeve.download
  RbAlbum.transaction do
    RbAlbum.find(album.id).destroy!
    raise Cybertrain::DB::Rollback
  end
  assert_equal "old-bytes", RbAlbum.find(album.id).sleeve.download
  RbAlbum.transaction do
    RbAlbum.transaction(requires_new: true) do
      RbAlbum.find(album.id).sleeve.purge
      raise Cybertrain::DB::Rollback
    end
  end
  assert_equal "old-bytes", RbAlbum.find(album.id).sleeve.download
  RbAlbum.transaction do
    RbAlbum.find(album.id).sleeve.purge
    assert stored?(key)
  end
  refute stored?(key)
  assert_equal files - 1, stored_files
end

test "an invalid or stopped save leaves no file behind" do
  clean_slate
  files = stored_files
  album = RbAlbum.new(title: "rollback", sleeve: upload("x"))
  refute album.save
  assert album.new_record?
  assert_equal files, stored_files
  album.title = "kept now"
  assert album.save
  assert_equal "x", album.sleeve.download
end

test "a nested record a callback stops stops the parent: false, or RecordInvalid as in Rails, and nothing written" do
  clean_slate
  album = RbAlbum.new(title: "a", rb_tracks_attributes: [{ name: "ok" }, { name: "stop" }])
  refute album.save
  assert album.new_record?
  assert_equal 0, RbAlbum.count + RbTrack.count
  assert_raises(Cybertrain::RecordInvalid) { album.save! }
  assert_equal 0, RbAlbum.count + RbTrack.count
  refute RbAlbum.new(title: "a", rb_cover_attributes: { name: "stop" }).save
  assert_equal 0, RbAlbum.count + RbCover.count
end

test "a nested _destroy a callback stops raises RecordNotDestroyed and rolls back; a has_one's stays, as in Rails" do
  clean_slate
  album = RbAlbum.create!(title: "a", rb_tracks_attributes: [{ name: "keep" }], rb_cover_attributes: { name: "keep" })
  track = RbTrack.first
  message = assert_raises(Cybertrain::RecordNotDestroyed) do
    album.update(title: "b", rb_tracks_attributes: [{ id: track.id, _destroy: "1" }])
  end
  assert_equal "Failed to destroy RbTrack with id=#{track.id}", message
  assert_equal "a", RbAlbum.find(album.id).title
  album = RbAlbum.find(album.id)
  assert album.update(title: "c", rb_cover_attributes: { id: RbCover.first.id, _destroy: "1" })
  assert_equal 1, RbCover.count
  # As `rb_cover=` does: the key cannot be NULL, and no dependent: says what
  # becomes of the cover.
  assert_raises(Cybertrain::RecordNotSaved) { album.update(title: "d", rb_cover_attributes: { name: "new" }) }
  assert_equal "c", RbAlbum.find(album.id).title
  assert_equal ["keep"], RbCover.pluck_str(:name)
end

test "after a rollback the same record saves its nested records, genres, file and rich text again" do
  clean_slate
  genre = RbGenre.create!(name: "jazz")
  album = RbAlbum.new(title: "raise", rb_tracks_attributes: [{ name: "one" }, { name: "two" }],
                      rb_genre_ids: [genre.id], sleeve: upload("kept"), notes: "<div>new</div>")
  assert_raises(ArgumentError) { album.save }
  assert_equal 0, RbAlbum.count + RbTrack.count + RbTagging.count
  album.title = "fine"
  assert album.save
  assert_equal ["one", "two"], RbTrack.where(rb_album_id: album.id).order(:id).pluck_str(:name)
  assert_equal [genre.id], RbAlbum.find(album.id).rb_genre_ids
  assert_equal "kept", RbAlbum.find(album.id).sleeve.download
  assert_equal "<div>new</div>", RbAlbum.find(album.id).notes.body
  # Once written they are not written again, whatever rolls back later.
  album.title = "raise"
  album.notes = "<div>changed</div>"
  assert_raises(ArgumentError) { album.save }
  album.title = "fine again"
  assert album.save
  assert_equal "<div>changed</div>", RbAlbum.find(album.id).notes.body
  assert_equal 2, RbTrack.count
  assert_equal 1, RbTagging.count
end

test "a parent and children without callbacks are put back too" do
  clean_slate
  crate = RbCrate.create!(label: "a", rb_discs_attributes: [{ name: "x" }, { name: "gone" }])
  gone = RbDisc.find_by!(name: "gone")
  # The database refuses the last row.
  Cybertrain::DB.with do |c|
    c.execute("CREATE TRIGGER rb_no BEFORE INSERT ON rb_discs WHEN NEW.name = 'no' BEGIN SELECT RAISE(ABORT, 'no'); END")
  end
  crate.assign_attributes(label: "b", rb_discs_attributes: [{ id: gone.id, _destroy: "1" }, { name: "y" }, { name: "no" }])
  assert_raises(Cybertrain::DB::Error) { crate.save }
  assert_equal ["x", "gone"], RbDisc.order(:id).pluck_str(:name)
  assert_equal "a", RbCrate.find(crate.id).label
  Cybertrain::DB.with { |c| c.execute("DROP TRIGGER rb_no") }
  assert crate.save
  assert_equal ["x", "y", "no"], RbDisc.order(:id).pluck_str(:name)
  assert_equal "b", RbCrate.find(crate.id).label
end

test "destroy is false for a child that stays, but an error of an after_commit callback goes on" do
  clean_slate
  RbAlbum.create!(title: "kept")
  chain = RbAlbum.create!(title: "chain")
  assert_raises(Cybertrain::RecordNotDestroyed) { chain.destroy }
  refute chain.persisted?
  assert_equal ["kept"], RbAlbum.pluck_str(:title)
  refute RbAlbum.first.destroy
  with_track = RbAlbum.create!(title: "b", rb_tracks_attributes: [{ name: "keep" }])
  refute with_track.destroy
  assert with_track.persisted?
end

test "DB::Rollback out of a callback ends the save, not the application's transaction" do
  clean_slate
  answers = Array.new(0) { true }
  album = RbAlbum.new(title: "rollback")
  touched = RbAlbum.create!(title: "touched")
  Cybertrain::DB.with { |c| c.execute("UPDATE rb_albums SET title = 'rollback' WHERE id = #{touched.id}") }
  touched.reload
  RbAlbum.transaction do
    RbAlbum.create!(title: "one")
    answers << album.save
    answers << touched.destroy
    RbAlbum.create!(title: "two")
  end
  assert_equal [false, false], answers
  # As in Rails, the row the save wrote stays with the others.
  assert_equal ["rollback", "one", "rollback", "two"], RbAlbum.order(:id).pluck_str(:title)
  alone = RbAlbum.new(title: "rollback")
  refute alone.save
  assert alone.new_record?
  assert_raises(Cybertrain::RecordNotSaved) { alone.save! }
  assert_equal 4, RbAlbum.count
end

test "a boolean column has its predicate, another column the one a declaration names" do
  clean_slate
  RbAlbum.create!(title: "a", released: true, stock: 0)
  RbAlbum.create!(title: "a", released: false, stock: 2)
  RbAlbum.create!(title: "a", released: true)
  assert_equal [], RB_LOG
  album = RbAlbum.create!(title: "a", released: true, stock: 2)
  assert_equal ["sell"], RB_LOG
  assert album.released?
  assert album.stock?
  refute RbDisc.new(name: " ").name?
end

test "a concern's callbacks run where it is included, below those a class method declared" do
  clean_slate
  RbDeck.create!(name: "x")
  assert_equal ["first", "macro 1", "macro 2", "concern", "deck"], RB_LOG
  # The concern's own hook runs too.
  assert_equal ["RbPlayer"], RB_INCLUDED
end

test "a method only the subclasses of an STI parent have is theirs to run" do
  clean_slate
  RbJukebox.create!(name: "x")
  assert_equal "jukebox", RB_LOG.last
  assert_raises(ArgumentError) { RbPlayer.create!(name: "x") }
  # The same for the if: of a validates line.
  refute RbDeck.new(name: "").valid?
  assert RbJukebox.new(name: "").valid?
end

test "an attribute's predicate narrows a callback beside a line that defines another method" do
  clean_slate
  RbDeck.create!(name: "x")
  refute RB_LOG.include?("shout")
  deck = RbDeck.create!(name: "x", loud: true)
  assert_equal "shout", RB_LOG.last
  assert deck.noisy?
end

test "dup runs after_initialize" do
  clean_slate
  player = RbDeck.new(name: "copied")
  assert_equal ["init copied"], RB_LOG
  copy = player.dup
  assert_equal ["init copied", "init copied"], RB_LOG
  assert_equal "copied", copy.name
end

def jobs_table? = Cybertrain::DB.with { |c| Cybertrain::DB::Dialect.table_exists?(c, "cybertrain_jobs") }

def install_jobs = Cybertrain::Job::Store.ensure_installed

# A new database, for which nothing is installed yet.
def reconnect
  Cybertrain::DB.connect(":memory:", size: 1)
  Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(CALLBACK_ROLLBACK_SCHEMA)) }
end

test "a framework table created inside a transaction is remembered after the COMMIT only" do
  reconnect
  RbAlbum.transaction do
    install_jobs
    raise Cybertrain::DB::Rollback
  end
  refute jobs_table?
  RbAlbum.transaction { install_jobs }
  assert jobs_table?
  # Remembered: it is not looked for again, though it is gone.
  Cybertrain::DB.with { |c| c.exec_script("DROP TABLE cybertrain_jobs") }
  install_jobs
  refute jobs_table?
end

test "a framework table a savepoint took back is there after the COMMIT" do
  reconnect
  RbAlbum.transaction do
    RbAlbum.transaction(requires_new: true) do
      install_jobs
      raise Cybertrain::DB::Rollback
    end
  end
  assert jobs_table?
end

Cybertrain::Test.run!
