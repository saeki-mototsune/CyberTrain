require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/active_model"
require "cybertrain/active_record"
require "cybertrain/storage"
require "cybertrain/rich_text"
require "cybertrain/schema"
require_relative "support/schema_tables"

# Rules that validate what is no column (docs/design.md D48): associations,
# methods, accessors, a store's keys, attachments and rich texts, on the
# checked-in gen/ of test/fixtures/gen_validated_reads. What each test expects
# is what the same models answer under ActiveRecord 8.0.2; the files and the
# rich text, what Active Storage and Action Text do.
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_validated_reads/db/schema"
require_relative "fixtures/gen_validated_reads/gen/concerns/models/concerns/vr_noted"
require_relative "fixtures/gen_validated_reads/gen/concerns/models/concerns/vr_stamped"
require_relative "fixtures/gen_validated_reads/app/validators/vr_big_validator"
require_relative "fixtures/gen_validated_reads/app/models/application_record"
require_relative "fixtures/gen_validated_reads/gen/models/vr_card"
require_relative "fixtures/gen_validated_reads/gen/models/vr_group"
require_relative "fixtures/gen_validated_reads/gen/models/vr_item"
require_relative "fixtures/gen_validated_reads/gen/models/vr_member"
require_relative "fixtures/gen_validated_reads/gen/models/vr_person"
require_relative "fixtures/gen_validated_reads/gen/models/vr_sheet"
require_relative "fixtures/gen_validated_reads/app/models/vr_card"
require_relative "fixtures/gen_validated_reads/app/models/vr_group"
require_relative "fixtures/gen_validated_reads/app/models/vr_club"
require_relative "fixtures/gen_validated_reads/app/models/vr_gang"
require_relative "fixtures/gen_validated_reads/gen/lifted/models/vr_item"
require_relative "fixtures/gen_validated_reads/gen/lifted/models/vr_member"
require_relative "fixtures/gen_validated_reads/app/models/vr_person"
require_relative "fixtures/gen_validated_reads/app/models/vr_sheet"
require_relative "fixtures/gen_validated_reads/app/models/vr_folio"
require_relative "fixtures/gen_validated_reads/gen/concerns"

Cybertrain.config.secret_key_base = "s" * 64
Cybertrain.config.storage_root = "tmp/test_validated_reads"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

NONE = Array.new(0) { "" }

def faults(record, context)
  record.valid?(context)
  record.errors.full_messages
end

def statements = Cybertrain::DB.with { |c| c.statements_run }

ANN = VrPerson.create!(name: "ann")
BOB = VrPerson.create!(name: "bob")
CLUB = VrClub.create!(name: "club")
GANG = VrGang.create!(name: "gang")

test "a belongs_to is its record, saved or not" do
  assert_equal ["Vr group can't be blank"], faults(VrMember.new, :group)
  assert_equal ["Vr group can't be blank"], faults(VrMember.new(vr_group_id: 99), :group)
  assert_equal NONE, faults(VrMember.new(vr_group_id: CLUB.id), :group)
  assert_equal NONE, faults(VrMember.new(vr_group: CLUB), :group)
  assert_equal NONE, faults(VrMember.new(vr_group: VrClub.new), :group)
  assert_equal NONE, faults(VrMember.new, :alone)
  assert_equal ["Vr group must be blank"], faults(VrMember.new(vr_group: CLUB), :alone)
  assert_equal ["About can't be blank"], faults(VrItem.new, :about)
  assert_equal NONE, faults(VrItem.new(about: CLUB), :about)
end

test "a belongs_to is loaded once" do
  member = VrMember.new(vr_group_id: CLUB.id)
  before = statements
  member.valid?(:group)
  member.vr_group
  member.valid?(:alone)
  assert_equal 1, statements - before
end

test "a has_many is its records, with those of nested attributes" do
  group = VrClub.create!(name: "a")
  assert_equal ["Vr members can't be blank"], faults(group, :some)
  assert_equal NONE, faults(group, :empty)
  assert_equal ["Vr members is too short (minimum is 1 character)"], faults(group, :one)
  assert_equal ["Vr people can't be blank"], faults(group, :people)
  first = VrMember.create!(vr_group: group, vr_person: ANN)
  assert_equal NONE, faults(group, :some)
  assert_equal ["Vr members must be blank"], faults(group, :empty)
  assert_equal NONE, faults(group, :one)
  assert_equal NONE, faults(group, :people)
  VrMember.create!(vr_group: group, vr_person: BOB)
  assert_equal ["Vr members are over 1"], faults(group, :one)
  assert_equal ["Vr people is too long (maximum is 1 character)"], faults(group, :people)
  group.assign_attributes(vr_members_attributes: [{ id: first.id, _destroy: "1" }])
  assert_equal NONE, faults(group, :one)
  group.assign_attributes(vr_members_attributes: [{ role: "x" }])
  assert_equal ["Vr members are over 1"], faults(group, :one)
  assert_equal ["Vr items is the wrong length (should be 1 character)"], faults(group, :items)
  VrItem.create!(title: "x", about: group)
  assert_equal NONE, faults(group, :items)
end

test "a new record has the children it was given, and asks the database for none" do
  before = statements
  assert_equal ["Vr members can't be blank"], faults(VrClub.new, :some)
  assert_equal ["Vr people can't be blank"], faults(VrClub.new, :people)
  assert_equal ["Vr card is needed", "Vr card is reserved"], faults(VrClub.new, :card)
  assert_equal NONE, faults(VrClub.new(vr_members_attributes: [{ role: "x" }]), :some)
  assert_equal NONE, faults(VrClub.new(vr_card_attributes: { code: "x" }), :card)
  assert_equal before, statements
  assert_equal NONE, faults(VrClub.new(vr_person_ids: [ANN.id]), :people)
  assert_equal ["Vr people is too long (maximum is 1 character)"], faults(VrClub.new(vr_person_ids: [ANN.id, BOB.id]), :people)
end

test "a has_one is its record, asked for once in a validation" do
  group = VrClub.create!(name: "a")
  assert_equal ["Vr card is needed", "Vr card is reserved"], faults(group, :card)
  member = VrMember.new(vr_group: group)
  assert_equal ["Vr card of Vr card is missing"], faults(member, :card)
  card = VrCard.create!(vr_group: group, code: "1")
  # The card's writer gave the group its card, as the has_one's inverse.
  before = statements
  assert_equal NONE, faults(group, :card)
  assert_equal 0, statements - before
  read = VrClub.find(group.id)
  before = statements
  assert_equal NONE, faults(read, :card)
  assert_equal 1, statements - before
  assert_equal NONE, faults(member, :card)
  group.assign_attributes(vr_card_attributes: { id: card.id, _destroy: "1" })
  assert_equal ["Vr card is needed", "Vr card is reserved"], faults(group, :card)
  # Nested attributes save its changes, so the club keeps it until reload.
  other = VrClub.find(group.id)
  assert_equal NONE, faults(other, :card)
  card.destroy
  assert_equal NONE, faults(other, :card)
  other.reload
  assert_equal ["Vr card is needed", "Vr card is reserved"], faults(other, :card)
end

test "a uniqueness of an association, and one within an association" do
  VrMember.create!(vr_group: CLUB, vr_person: ANN, role: "x")
  assert_equal ["Vr person has already been taken"], faults(VrMember.new(vr_group: CLUB, vr_person: ANN), :once)
  assert_equal NONE, faults(VrMember.new(vr_group: GANG, vr_person: ANN), :once)
  assert_equal NONE, faults(VrMember.new(vr_group: CLUB, vr_person: BOB), :once)
  assert_equal ["Vr person has already been taken"],
               faults(VrMember.new(vr_group: CLUB, vr_person: ANN, role: "x"), :once_a_role)
  assert_equal NONE, faults(VrMember.new(vr_group: CLUB, vr_person: ANN, role: "y"), :once_a_role)
  assert_equal NONE, faults(VrMember.new(vr_group: GANG, vr_person: ANN, role: "x"), :once_a_role)
  VrItem.create!(title: "same", about: CLUB)
  assert_equal ["Title has already been taken"], faults(VrItem.new(title: "same", about: CLUB), :once)
  assert_equal NONE, faults(VrItem.new(title: "same", about: GANG), :once)
end

test "a scope that is a column is compared by the row's value, not the reader's" do
  item = VrItem.create!(title: "seen", about: CLUB)
  assert_equal ["Title has already been taken"], faults(VrItem.new(title: "seen", about: GANG), :viewed)
  assert_equal ["Title has already been taken"], faults(VrItem.new(title: "seen", about: CLUB), :viewed_about)
  assert_equal NONE, faults(VrItem.new(title: "seen", about: GANG), :viewed_about)
  item.update_columns(views: 7)
  assert_equal NONE, faults(VrItem.new(title: "seen", about: CLUB), :viewed)
  assert_equal NONE, faults(VrItem.new(title: "seen", about: CLUB), :viewed_about)
end

test "a record is in a list of records" do
  assert_equal NONE, faults(VrMember.new(vr_person: ANN, guests: [BOB, ANN]), :guest)
  assert_equal ["Vr person is not included in the list"], faults(VrMember.new(vr_person: ANN, guests: [BOB]), :guest)
  assert_equal ["Vr person is not included in the list"], faults(VrMember.new(guests: [BOB]), :guest)
end

test "a method, an accessor and a store's key" do
  assert_equal ["Theme is not included in the list"], faults(VrItem.new, :theme)
  assert_equal NONE, faults(VrItem.new(theme: "dark"), :theme)
  item = VrItem.new
  item.see(3)
  assert_equal ["Seen is reserved"], faults(item, :seen)
  item.see(4)
  assert_equal NONE, faults(item, :seen)
  assert_equal ["Age is not a number"], faults(VrItem.new, :age)
  assert_equal ["Age is not a number"], faults(VrItem.new(age: "4x"), :age)
  assert_equal ["Age must be greater than 3"], faults(VrItem.new(age: 2), :age)
  assert_equal NONE, faults(VrItem.new(age: "4"), :age)
  assert_equal ["Age must be greater than 4"], faults(VrItem.new(age: 3, low: 4), :low)
  assert_equal ["Mail confirmation doesn't match Mail"], faults(VrItem.new(mail: "a@b", mail_confirmation: "a"), :mail)
  assert_equal ["Mail is invalid"], faults(VrItem.new(mail: "ab"), :mail)
  assert_equal ["Day must be greater than 2026-01-01"], faults(VrItem.new, :day)
end

test "a method that answers a relation is blank without records" do
  assert_equal ["Found can't be blank"], faults(VrItem.new, :found)
  VrGang.create!(size: 7)
  assert_equal NONE, faults(VrItem.new, :found)
end

test "the names of a concern, of a class above and of STI subclasses" do
  assert_equal NONE, faults(VrItem.new(note: "abc"), :note)
  assert_equal ["Note is too long (maximum is 3 characters)"], faults(VrItem.new(note: "abcd"), :note)
  assert_equal NONE, faults(VrItem.new(title: "a"), :shout)
  assert_equal ["Shout is not included in the list"], faults(VrItem.new(title: "c"), :shout)
  assert_equal NONE, faults(VrItem.new, :marker)
  assert_equal NONE, faults(CLUB, :kind)
  assert_equal ["Kind text can't be blank"], faults(GANG, :kind)
  assert_equal ["Rules is too short (minimum is 2 characters)"], faults(CLUB, :rules)
end

test "a reader in the place of a column's, which a number's rule goes past" do
  assert_equal NONE, faults(VrItem.new(title: "  abc  "), :title)
  assert_equal ["Title is too long (maximum is 3 characters)"], faults(VrItem.new(title: "abcd"), :title)
  assert_equal ["Name can't be blank"], faults(CLUB, :name)
  assert_equal ["Size must be greater than 5"], faults(VrClub.new(size: 3), :size)
  assert_equal ["Size is not a number"], faults(VrClub.new(size: "9x"), :size)
  assert_equal NONE, faults(VrClub.new(size: 9), :size)
  # Without a number of its own.
  assert_equal NONE, faults(VrClub.new, :size)
end

test "validates_each and an EachValidator get the value" do
  assert_equal ["About is given", "Note is given"], faults(VrItem.new(about: CLUB, note: "x"), :each)
  assert_equal NONE, faults(VrItem.new, :each)
  assert_equal ["Note is not big", "Shout is not big"], faults(VrItem.new, :big)
  assert_equal NONE, faults(VrItem.new(title: "ab", note: "cd"), :big)
end

test "an attachment and a rich text, assigned or saved" do
  blank = ["Cover can't be blank", "Scans can't be blank", "Essay can't be blank"]
  item = VrItem.new(title: "a")
  assert_equal blank, faults(item, :files)
  file = Cybertrain::UploadedFile.new("a.txt", "text/plain", "a")
  item.cover = file
  item.scans = [file, file]
  item.essay = "<div>text</div>"
  assert_equal NONE, faults(item, :files)
  assert_equal ["Scans is too long (maximum is 1 character)"], faults(item, :scans)
  assert item.save
  item = VrItem.find(item.id)
  assert_equal NONE, faults(item, :files)
  assert_equal ["Scans is too long (maximum is 1 character)"], faults(item, :scans)
  item.cover = nil
  item.scans = Array.new(0) { file }
  item.essay = "<div><br></div>"
  assert_equal blank, faults(item, :files)
  assert_equal NONE, faults(item, :scans)
end

# What errors.add writes for %{value} on that name, or the error it raises.
def shown(record, name)
  record.errors.clear
  record.errors.add(name, message: "%{value}")
  record.errors[name][0].to_s
rescue NoMethodError
  "NoMethodError"
end

def assert_shown(expected, record)
  expected.each { |name, text| assert_equal "#{name}: #{text}", "#{name}: #{shown(record, name)}" }
end

def sheet
  sheet = VrSheet.new(title: "Ti", slug: "s", views: 4, on_day: Date.new(2024, 1, 2), vr_person: ANN,
                      at: Time.utc(2024, 1, 2, 3, 4, 5), ok: true, plain: "p", mail: "a@b", label: "l")
  sheet.owner = ANN
  sheet.stamp = "st"
  sheet.mark = "mk"
  sheet.keep("o")
  sheet.lock("pi")
  sheet
end

test "%{value} of errors.add is any attribute, accessor or method of the record" do
  assert_shown({ title: "Ti", slug: "own s", views: "4", on_day: "2024-01-02", at: "2024-01-02 03:04:05 UTC",
                 ok: "true", type: "", heading: "Ti", points: "3", label: "l" }, sheet)
  assert_shown({ plain: "p", plain_two: "p", mail: "a@b", mail_confirmation: "", owner: "person ann", only: "o",
                 vr_person: "person ann", vr_person_id: ANN.id.to_s }, sheet)
  assert_shown({ shout: "Ti!", listed: "[1, \"a\", nil]", nothing: "", guarded: "guarded", pin: "pi",
                 hidden_day: "2024-01-02", described: "sheet" }, sheet)
  assert_shown({ stamp: "st", stamped: "stamped st", quiet: "ti", mark: "mk", marker: "good",
                 base_hidden: "base" }, sheet)
end

test "%{value} of errors.add on a record without values, and on its id" do
  assert_shown({ id: "", title: "", slug: "own ", at: "", ok: "", points: "3", label: "", plain: "", owner: "",
                 vr_person: "", vr_person_id: "", pin: "", hidden_day: "", stamped: "stamped " }, VrSheet.new)
  assert_shown({ id: ANN.id.to_s, name: "ann" }, VrPerson.find(ANN.id))
end

test "%{value} of errors.add on an STI subclass, with its own names and those above" do
  folio = VrFolio.new(title: "T", pages: 3, plain: "p", mark: "mk", stamp: "st")
  assert_shown({ title: "Folio T", pages: "3", bound: "bound", described: "folio", type: "VrFolio" }, folio)
  assert_shown({ plain: "p", stamped: "stamped st", quiet: "folio t", mark: "mk", base_hidden: "base" }, folio)
  assert_shown({ nowhere: "NoMethodError", written: "NoMethodError" }, folio)
end

test "%{value} of errors.add on a name that is no method" do
  assert_shown({ nowhere: "NoMethodError", written: "NoMethodError", pages: "NoMethodError",
                 bound: "NoMethodError" }, sheet)
  record = sheet
  record.errors.add(:plain, message: "is %{value}", value: "given")
  assert_equal ["Plain is given"], record.errors.full_messages
end

test "errors.inspect has the messages and not the record" do
  record = sheet
  assert_equal "#<ActiveModel::Errors []>", record.errors.inspect
  record.errors.add(:title, :blank)
  assert_equal "#<ActiveModel::Errors [#<ActiveModel::Error attribute=title, type=blank, message=can't be blank>]>",
               record.errors.inspect
end

Cybertrain::Test.run!
