require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/config"
require "cybertrain/encryptor"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# `record.dup` is a new record with the original's values (docs/design.md
# D138), on the checked-in gen/models files of test/fixtures/gen_model_dup.
# SQLite is FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_model_dup/db/schema"
require_relative "fixtures/gen_model_dup/gen/models/dp_owner"
require_relative "fixtures/gen_model_dup/gen/models/dp_line"
require_relative "fixtures/gen_model_dup/gen/models/dp_note"
require_relative "fixtures/gen_model_dup/app/models/dp_owner"
require_relative "fixtures/gen_model_dup/app/models/dp_line"
require_relative "fixtures/gen_model_dup/gen/lifted/models/dp_note"
require_relative "fixtures/gen_model_dup/app/models/dp_card"

DUP_FIXTURE = "test/fixtures/gen_model_dup"

Cybertrain.config.encryption_key = "8f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# What was logged since the last call, without the after_initialize lines.
def dp_logged
  seen = DP_LOG.reject { |line| line.start_with?("made ") }
  DP_LOG.clear
  seen
end

def dp_note
  note = DpNote.create!(title: "a", status: :live, meta: { "k" => "v" }, secret: "s", serial: "one", score: 3,
                        shade: "red")
  note.hint = "h"
  note.update!(score: 4)
  dp_logged
  note
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(DUP_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{DUP_FIXTURE}/#{path}"), source }
  assert_equal 3, outputs.size
end

test "the copy of a saved record is new and has its values" do
  note = dp_note
  copy = note.dup
  assert copy.new_record?
  refute copy.persisted?
  assert_equal 0, copy.id
  assert_equal ["a", "live", "s", "one", "red", "h"],
               [copy.title, copy.status, copy.secret.to_s, copy.serial.to_s, copy.shade.to_s, copy.hint.to_s]
  assert_equal 4, copy.score
  assert_equal note.token, copy.token
  assert copy.created_at.nil?
  assert copy.updated_at.nil?
  assert_equal [1, 0], [note.lock_version, copy.lock_version]
end

test "saving the copy inserts a row and leaves the original's alone" do
  note = dp_note
  count = DpNote.count
  copy = note.dup
  copy.title = "b"
  copy.serial = "two"
  assert copy.save
  assert_equal ["created b", "committed b"], dp_logged
  assert_equal count + 1, DpNote.count
  refute copy.id == note.id
  refute copy.created_at.nil?
  assert_equal "a", DpNote.find(note.id).title
  found = DpNote.find(copy.id)
  assert_equal ["b", "two", "s"], [found.title, found.serial.to_s, found.secret.to_s]
  raised = ""
  begin
    copy.serial = "three"
  rescue Cybertrain::ReadonlyAttributeError
    raised = "readonly"
  end
  assert_equal "readonly", raised
end

test "its changes are counted from the columns' defaults" do
  note = dp_note
  copy = note.dup
  assert_equal %w[title status meta secret token serial score], copy.changed
  assert_equal ["untitled", "a"], [copy.title_was, copy.title]
  assert_equal [nil, 4], copy.score_change
  assert copy.saved_changes.empty?
  refute note.changed?
  note.title = "pending"
  assert_equal ["untitled", "pending"], [note.dup.title_was, note.dup.title]
  assert_equal "a", note.title_was
end

test "a json column's Hash is the copy's own" do
  note = dp_note
  note.meta
  copy = note.dup
  copy.meta["k"] = "w"
  assert_equal "v", note.meta["k"].to_s
  assert_equal "w", copy.meta["k"].to_s
  # Not read yet, either.
  other = DpNote.find(note.id).dup
  assert_equal "v", other.meta["k"].to_s
end

test "errors stay with the record that has them" do
  note = DpNote.new(title: "")
  refute note.valid?
  copy = note.dup
  assert copy.errors.empty?
  refute note.errors.empty?
  copy.title = "x"
  assert copy.valid?
  refute note.errors.empty?
end

test "a value that is no number is kept by the copy of a new record" do
  note = DpNote.new(title: "x", score: "abc")
  refute note.valid?
  refute note.dup.valid?
end

test "associations and nested records stay with the original" do
  note = DpNote.new(title: "x", dp_lines_attributes: [{ text: "1" }])
  copy = note.dup
  lines = DpLine.count
  assert copy.save
  assert_equal lines, DpLine.count
  owner = DpOwner.create!(name: "o")
  note.dp_owner = owner
  note.save!
  assert_equal lines + 1, DpLine.count
  note.dp_lines.to_a
  after = note.dup
  assert_equal 0, after.dp_lines.to_a.size
  assert_equal owner.id, after.dp_owner_id
  held = after.dp_owner
  assert_equal "o", held.nil? ? "" : held.name.to_s
end

test "each has its own part in a transaction" do
  dp_logged
  ids = [0, 0]
  note = DpNote.new(title: "t")
  copy = DpNote.new(title: "none")
  begin
    Cybertrain::DB.transaction do
      note.save!
      copy = note.dup
      copy.title = "t2"
      copy.save!
      raise ArgumentError, "undo"
    end
  rescue ArgumentError
    ids = [note.id, copy.id]
  end
  assert_equal [0, 0], ids
  assert note.new_record? && copy.new_record?
  assert_equal ["created t", "created t2", "rolled back t", "rolled back t2"], dp_logged
end

test "a destroyed record's copy can be saved again" do
  note = DpNote.create!(title: "gone")
  note.destroy
  copy = note.dup
  assert copy.save
  assert_equal 1, DpNote.where(title: "gone").count
end

test "after_initialize runs before the copy is a new record" do
  note = dp_note
  DP_LOG.clear
  copy = note.dup
  assert_equal ["made a false"], DP_LOG
  assert copy.new_record?
end

test "a String changed in place in the copy is the copy's own, the original new or saved" do
  note = DpNote.new(title: +"a", secret: +"s", shade: +"red")
  copy = note.dup
  copy.title << " (copy)"
  copy.secret.to_s.upcase!
  copy.shade.to_s << "dish"
  assert_equal ["a", "s", "red"], [note.title, note.secret.to_s, note.shade.to_s]
  assert_equal ["a (copy)", "S", "reddish"], [copy.title, copy.secret.to_s, copy.shade.to_s]
  assert note.save
  assert copy.save
  assert_equal ["a", "s"], [DpNote.find(note.id).title, DpNote.find(note.id).secret.to_s]
  assert_equal ["a (copy)", "S"], [DpNote.find(copy.id).title, DpNote.find(copy.id).secret.to_s]
  assert_equal "a (copy)", DpNote.find(copy.id).dup.title

  saved = dp_note
  other = saved.dup
  other.title << " (copy)"
  other.token.to_s << "x"
  assert other.save
  refute saved.changed?
  refute saved.token == other.token
  saved.touch
  assert_equal ["a", "a"], [saved.title, DpNote.find(saved.id).title]
end

test "nor does it reach the original's row when a save writes every column" do
  note = DpNote.find(dp_note.id)
  Cybertrain::Model.partial_updates = false
  begin
    copy = note.dup
    copy.title << " (copy)"
    copy.save!
    note.score = 9
    note.save!
  ensure
    Cybertrain::Model.partial_updates = true
  end
  assert_equal ["a", 9], [DpNote.find(note.id).title, DpNote.find(note.id).score]
end

test "a String that is nil stays nil in the copy" do
  note = DpNote.create!(title: "x")
  copy = note.dup
  assert copy.secret.nil? && copy.serial.nil? && copy.shade.nil?
  card = DpCard.new(title: "c").dup
  assert card.side.nil?
end

test "a subclass's copy is of the subclass" do
  card = DpCard.create!(title: "c", side: +"l")
  copy = card.dup
  copy.side.to_s << "eft"
  assert_equal "l", card.side.to_s
  copy.side = "l"
  assert_equal ["DpCard", "DpCard", "l"], [copy.model_name, copy.type.to_s, copy.side.to_s]
  cards = DpCard.count
  assert copy.save
  assert_equal cards + 1, DpCard.count
end

test "the copy of a record read through select has its columns, the others empty" do
  note = dp_note
  part = DpNote.select(:id, :title).find(note.id).dup
  assert_equal "a", part.title
  assert part.score.nil?
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- its checked-in gen/models check scans every model class the program defines, other tests' included (D143)
