# cybertrain-test: bundle storage -- storage settings of its own, as the other storage tests
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/db/sqlite_ddl"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/template"

# has_one_attached, has_many_attached and has_rich_text of a model with a
# UUID key (docs/design.md D277), beside a model with a numbered one: the
# rows of both are in the same tables, whose record_id is a String column.
require_relative "fixtures/gen_key_files/db/schema"
require_relative "fixtures/gen_key_files/gen/models/key_album"
require_relative "fixtures/gen_key_files/gen/models/key_note"
require_relative "fixtures/gen_key_files/app/models/key_album"
require_relative "fixtures/gen_key_files/app/models/key_note"

KEY_FILES_ROOT = "tmp/test_key_files"

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.config.storage_root = KEY_FILES_ROOT
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  KEY_FILES_SCHEMA.tables.each { |t| c.exec_script(Cybertrain::DB::SqliteDDL.create_table(t)) }
end

def key_file_rows(sql) = Cybertrain::DB.with { |c| c.execute(sql) }

test "files are attached to, read, preloaded and purged with a record with a UUID" do
  album = KeyAlbum.create!(title: "one")
  other = KeyAlbum.create!(title: "two")
  refute album.cover.attached?
  album.cover.attach(io: "a", filename: "a.txt", content_type: "text/plain")
  album.photos.attach(io: "b", filename: "b.txt", content_type: "text/plain")
  album.photos.attach(io: "c", filename: "c.txt", content_type: "text/plain")
  found = KeyAlbum.find(album.id)
  assert_equal "a.txt", found.cover.filename
  assert_equal album.id, found.cover.record_id
  assert_equal %w[b.txt c.txt], found.photos.to_a.map(&:filename)
  assert_equal [album.id], key_file_rows("SELECT DISTINCT record_id AS v FROM active_storage_attachments").map { |r| r["v"].to_s }
  refute other.cover.attached?
  listed = KeyAlbum.with_attached_cover.with_attached_photos.order(:title).to_a
  assert_equal [true, false], listed.map { |a| a.cover.attached? }
  assert_equal [2, 0], listed.map { |a| a.photos.count }
  found.destroy!
  assert_equal 0, key_file_rows("SELECT id FROM active_storage_attachments").size
  assert_equal 0, key_file_rows("SELECT id FROM active_storage_blobs").size
end

test "a record with a number keeps its files in the same table" do
  note = KeyNote.create!(title: "n")
  note.file.attach(io: "n", filename: "n.txt", content_type: "text/plain")
  assert_equal "n.txt", KeyNote.find(note.id).file.filename
  assert_equal ["n.txt"], KeyNote.with_attached_file.to_a.map { |n| n.file.filename }
  assert_equal [note.id.to_s], key_file_rows("SELECT record_id AS v FROM active_storage_attachments").map { |r| r["v"].to_s }
  note.destroy!
  assert_equal 0, key_file_rows("SELECT id FROM active_storage_attachments").size
end

test "rich text is written, read and deleted with a record with a UUID" do
  album = KeyAlbum.create!(title: "t", notes: "<b>hi</b>")
  note = KeyNote.create!(title: "t", body: "<i>ho</i>")
  assert_equal "<b>hi</b>", KeyAlbum.find(album.id).notes.body
  assert_equal "<i>ho</i>", KeyNote.find(note.id).body.body
  album.update!(notes: "changed")
  assert_equal "changed", KeyAlbum.find(album.id).notes.body
  assert_equal 2, key_file_rows("SELECT id FROM action_text_rich_texts").size
  album.destroy!
  note.destroy!
  assert_equal 0, key_file_rows("SELECT id FROM action_text_rich_texts").size
end

Cybertrain::Test.run!
