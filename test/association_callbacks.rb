require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/active_record"
require "cybertrain/schema"
require_relative "support/schema_tables"

# What association lines do around the callbacks of a model, and to the
# parent a record holds: default: and dependent: run at their line's place,
# those of a concern and of ApplicationRecord included; children are
# destroyed with their owner as their parent; a counter_cache: and a touch:
# show on the parent held. The answers are Rails 8.0.2's on the same models
# (test/fixtures/gen_association_callbacks), but for what a test says
# otherwise. SQLite is FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- it loads gen_association_callbacks, whose classes other tests define too (D143)
CALLS = Array.new(0) { "" }

require_relative "fixtures/gen_association_callbacks/db/schema"
require_relative "fixtures/gen_association_callbacks/app/models/application_record"
require_relative "fixtures/gen_association_callbacks/gen/models/book"
require_relative "fixtures/gen_association_callbacks/gen/models/bottle"
require_relative "fixtures/gen_association_callbacks/gen/models/crate"
require_relative "fixtures/gen_association_callbacks/gen/models/envelope"
require_relative "fixtures/gen_association_callbacks/gen/models/label"
require_relative "fixtures/gen_association_callbacks/gen/models/letter"
require_relative "fixtures/gen_association_callbacks/gen/models/lid"
require_relative "fixtures/gen_association_callbacks/gen/models/mark"
require_relative "fixtures/gen_association_callbacks/gen/models/note"
require_relative "fixtures/gen_association_callbacks/gen/models/seal"
require_relative "fixtures/gen_association_callbacks/gen/models/shelf"
require_relative "fixtures/gen_association_callbacks/gen/models/tag"
require_relative "fixtures/gen_association_callbacks/gen/models/writer"
require_relative "fixtures/gen_association_callbacks/gen/concerns/models/concerns/created"
require_relative "fixtures/gen_association_callbacks/app/models/book"
require_relative "fixtures/gen_association_callbacks/app/models/bottle"
require_relative "fixtures/gen_association_callbacks/app/models/crate"
require_relative "fixtures/gen_association_callbacks/app/models/envelope"
require_relative "fixtures/gen_association_callbacks/app/models/label"
require_relative "fixtures/gen_association_callbacks/app/models/letter"
require_relative "fixtures/gen_association_callbacks/app/models/lid"
require_relative "fixtures/gen_association_callbacks/app/models/mark"
require_relative "fixtures/gen_association_callbacks/app/models/note"
require_relative "fixtures/gen_association_callbacks/app/models/seal"
require_relative "fixtures/gen_association_callbacks/app/models/shelf"
require_relative "fixtures/gen_association_callbacks/app/models/tag"
require_relative "fixtures/gen_association_callbacks/app/models/writer"
require_relative "fixtures/gen_association_callbacks/gen/concerns"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# What the callbacks log while the block runs, without the ones that every
# model has from ApplicationRecord.
def calls
  CALLS.clear
  yield
  CALLS.reject { |line| line.start_with?("every:") }
end

def rolled_back
  Cybertrain::DB.transaction do |_c|
    yield
    raise Cybertrain::DB::Rollback
  end
end

def shelf_of(name) = Shelf.find(Shelf.create!(name: name, books_count: 0).id)

test "default: runs at its line among the before_validation callbacks" do
  ada = Writer.create!(name: "ada")
  note = Note.new(title: "a", writer: ada)
  assert_equal ["above the include: nil", "concern, above default: nil", "concern, below default: 1",
                "below the include: 1"], calls { note.save! }
  assert note.creator.equal?(ada)
  CALLS.clear
  note.valid?
  assert_equal "every: validation", CALLS[0]
end

test "dependent: runs at its line among the before_destroy callbacks" do
  note = Note.create!(title: "b")
  Tag.create!(note: note)
  Mark.create!(note: note)
  found = Note.find(note.id)
  found.title = "unsaved"
  lines = calls { assert found.destroy }
  assert_equal ["above the include: 1 tags, 1 marks", "a tag of unsaved",
                "concern, below its dependent: 0 tags, 1 marks", "a mark of unsaved", "last: 0 tags, 0 marks"], lines
  assert_equal "every: destroy", CALLS[0]
end

test "a child that stays keeps the record, and what stands below the line does not run" do
  note = Note.create!(title: "kept")
  Tag.create!(note: note)
  Mark.create!(note: note)
  lines = calls { refute note.destroy }
  assert_equal ["above the include: 1 tags, 1 marks", "a tag of kept", "concern, below its dependent: 0 tags, 1 marks",
                "a mark of kept"], lines
  assert note.persisted?
  assert_equal [1, 1], [Tag.count, Mark.count]
  assert_raises("Cybertrain::RecordNotDestroyed") { note.destroy! }
  note.update!(title: "c")
  assert note.destroy
end

test "a child the owner has loaded is the one destroyed, and one added since goes too" do
  note = Note.create!(title: "d")
  Tag.create!(note: note)
  held = Note.where(id: note.id).includes(:tags).to_a[0]
  tag = held.tags.first
  Tag.create!(note_id: note.id)
  assert held.destroy
  refute tag.persisted?
  # Rails leaves the second: it does not ask for the children again.
  assert_equal 0, Tag.count
end

test "two records that destroy each other run each callback once" do
  letter = Letter.create!(body: "hi")
  Envelope.create!(content: letter)
  held = Letter.find(letter.id)
  held.body = "unsaved"
  assert_equal ["envelope before, of unsaved", "envelope after", "letter before", "letter after"],
               calls { assert held.destroy }
  assert_equal [0, 0], [Letter.count, Envelope.count]
  letter = Letter.create!(body: "hi")
  envelope = Envelope.find(Envelope.create!(content: letter).id)
  assert_equal ["envelope before, of hi", "letter before", "letter after", "envelope after"],
               calls { assert envelope.destroy }
  assert_equal [0, 0], [Letter.count, Envelope.count]
  refute envelope.destroy
end

test "a counter_cache: counts on the parent a record holds, which has nothing to save" do
  shelf = shelf_of("s")
  book = shelf.books.create!(title: "one")
  assert_equal 1, shelf.books_count
  assert_equal ["\"two\" on \"s\"", "created: 2"], calls { shelf.books.create!(title: "two") }
  refute shelf.changed?
  assert_equal 2, Shelf.find(shelf.id).books_count
  assert_equal ["destroyed: 1"], calls { book.destroy }
  assert_equal [1, 1], [shelf.books_count, Shelf.find(shelf.id).books_count]
  shelf.name = "unsaved"
  Book.create!(title: "three", shelf: shelf)
  assert_equal [2, ["name"]], [shelf.books_count, shelf.changed]
  shelf.save!
  assert_equal 2, Shelf.find(shelf.id).books_count
end

test "a record moved to another parent counts there, and on the row of the former one" do
  from = shelf_of("from")
  to = shelf_of("to")
  book = from.books.create!(title: "m")
  book.shelf = to
  book.save!
  # As in Rails, the object of the former parent keeps its count.
  assert_equal [1, 1], [from.books_count, to.books_count]
  assert_equal [0, 1], [Shelf.find(from.id).books_count, Shelf.find(to.id).books_count]
  book.update!(shelf_id: from.id)
  assert_equal [1, 0], [Shelf.find(from.id).books_count, Shelf.find(to.id).books_count]
  assert_equal 1, book.shelf.books_count
end

test "a rollback leaves the count of the parent object, as in Rails, and not the row's" do
  shelf = shelf_of("r")
  rolled_back { shelf.books.create!(title: "x") }
  assert_equal [1, 0], [shelf.books_count, Shelf.find(shelf.id).books_count]
  refute shelf.changed?
  assert_equal 0, shelf.reload.books_count
end

test "a counter that is NULL counts from 0, on the parent held and on one that is not" do
  shelf = Shelf.create!(name: "n")
  shelf.books.create!(title: "x")
  assert_equal [1, 1], [shelf.books_count, Shelf.find(shelf.id).books_count]
  other = Shelf.create!(name: "o")
  Book.create!(title: "y", shelf_id: other.id)
  assert_equal [nil, 1], [other.books_count, Shelf.find(other.id).books_count]
end

test "the children a destroy takes along leave the counter of their owner alone" do
  shelf = shelf_of("d")
  shelf.books.create!(title: "x")
  assert_equal ["\"x\" on \"d\"", "destroyed: 1"], calls { shelf.destroy }
  assert_equal 1, shelf.books_count
end

test "a child that stayed counts again when it goes by itself" do
  shelf = shelf_of("k")
  Book.create!(title: "kept", shelf: shelf)
  held = Shelf.where(id: shelf.id).includes(:books).to_a[0]
  book = held.books.first
  refute held.destroy
  book.title = "free"
  assert book.destroy
  assert_equal 0, Shelf.find(shelf.id).books_count
end

test "a child with touch: does not make its owner stale while the owner takes it along" do
  crate = Crate.create!
  Bottle.create!(crate_id: crate.id)
  held = Crate.find(crate.id)
  assert held.destroy
  assert_equal [0, 0], [Crate.count, Bottle.count]
  bottle = Bottle.create!(crate_id: Crate.create!.id)
  bottle.crate.update_columns(updated_at: nil)
  Bottle.find(bottle.id).destroy
  refute Crate.first.updated_at.nil?
end

test "a has_one's dependent: acts on the record its reader answers alone" do
  crate = Crate.create!
  2.times { Lid.create!(crate_id: crate.id) }
  2.times { Seal.create!(crate_id: crate.id) }
  lid = crate.lid
  seal = crate.seal
  assert Crate.find(crate.id).destroy
  assert_equal [1, 1], [Lid.where(crate_id: crate.id).count, Seal.where(crate_id: crate.id).count]
  assert_nil Lid.find(lid.id).crate_id
  refute Seal.exists?(seal.id)
end

test "touch: touches the parent object held" do
  shelf = shelf_of("t")
  shelf.update_columns(updated_at: nil)
  shelf.name = "unsaved"
  assert_equal ["touched unsaved"], calls { shelf.labels.create!(text: "a") }
  refute shelf.updated_at.nil?
  assert_equal ["name"], shelf.changed
  assert_equal "t", Shelf.find(shelf.id).name
  label = shelf.labels.first
  shelf.update_columns(updated_at: nil)
  label.destroy
  refute shelf.updated_at.nil?
  label = Label.create!(text: "b", shelf_id: shelf.id)
  held = label.shelf
  held.update_columns(updated_at: nil)
  label.update!(text: "c")
  refute held.updated_at.nil?
end

test "a move with touch: touches both parents, the one held as the object" do
  from = shelf_of("from")
  to = shelf_of("to")
  label = Label.create!(text: "a", shelf: from)
  from.update_columns(updated_at: nil)
  to.update_columns(updated_at: nil)
  label.shelf = to
  lines = calls { label.save! }
  assert_equal ["touched from", "touched to"], lines.sort
  assert_equal [true, false], [from.updated_at.nil?, to.updated_at.nil?]
  refute Shelf.find(from.id).updated_at.nil?
end

test "after_initialize sees the owner of a record it builds" do
  shelf = shelf_of("i")
  shelf.name = "unsaved"
  assert_equal ["\"a\" on \"unsaved\""], calls { shelf.books.build(title: "a") }
  assert_equal ["\"b\" on \"unsaved\"", "created: 1"], calls { shelf.books.create!(title: "b") }
  assert_equal ["\"c\" on \"unsaved\""], calls { shelf.books.find_or_initialize_by(title: "c") }
  assert_equal ["\"d\" on \"unsaved\""], calls { shelf.books.where(title: "d").first_or_initialize }
  assert_equal ["\"d\" on \"unsaved\"", "created: 2"], calls { shelf.books.where(title: "d").first_or_create }
  assert_equal ["\"d\" on \"unsaved\""], calls { shelf.books.find_by(title: "d") }
  assert_equal ["\"e\" on \"new\""], calls { Shelf.new(name: "new").books.build(title: "e") }
  assert_equal ["\"f\" on nil"], calls { Book.new(title: "f") }
end

test "after_find sees the owner of a has_one" do
  shelf = shelf_of("f")
  Label.create!(text: "a", shelf_id: shelf.id)
  shelf.name = "unsaved"
  assert_equal ["found on unsaved"], calls { shelf.label }
end

test "a record that lets go of its parent is no longer its has_one" do
  shelf = shelf_of("g")
  label = Label.new(text: "a")
  label.shelf = shelf
  assert shelf.label.equal?(label)
  label.shelf = nil
  assert_nil shelf.label
end

Cybertrain::Test.run!
