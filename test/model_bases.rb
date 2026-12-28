require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/active_record"
require "cybertrain/schema"
require_relative "support/schema_tables"

# ApplicationRecord, another abstract class and ActiveRecord::Base above the
# models (docs/design.md D267): the checked-in gen/ of
# test/fixtures/gen_model_bases with its app/models files, loaded as
# gen/app.rb loads them and driven against SQLite. SQLite is FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_model_bases/db/schema"
require_relative "fixtures/gen_model_bases/gen/concerns/models/concerns/mb_traced"
require_relative "fixtures/gen_model_bases/gen/lifted/models/application_record"
require_relative "fixtures/gen_model_bases/gen/lifted/models/mb_tagged"
require_relative "fixtures/gen_model_bases/gen/models/mb_alone"
require_relative "fixtures/gen_model_bases/gen/models/mb_badge"
require_relative "fixtures/gen_model_bases/gen/models/mb_card"
require_relative "fixtures/gen_model_bases/gen/models/mb_label"
require_relative "fixtures/gen_model_bases/gen/models/mb_plain"
require_relative "fixtures/gen_model_bases/gen/concerns/models/concerns/mb_checked"
require_relative "fixtures/gen_model_bases/gen/concerns/models/concerns/mb_findable"
require_relative "fixtures/gen_model_bases/gen/concerns/models/concerns/mb_hooked"
require_relative "fixtures/gen_model_bases/gen/concerns/models/concerns/mb_plain_words"
require_relative "fixtures/gen_model_bases/gen/concerns/models/concerns/mb_typed"
require_relative "fixtures/gen_model_bases/gen/concerns/models/mb_badge/expiring"
require_relative "fixtures/gen_model_bases/gen/concerns/models/mb_plain/keyed"
require_relative "fixtures/gen_model_bases/app/models/mb_alone"
require_relative "fixtures/gen_model_bases/app/models/mb_badge"
require_relative "fixtures/gen_model_bases/gen/lifted/models/mb_card"
require_relative "fixtures/gen_model_bases/app/models/mb_gold_card"
require_relative "fixtures/gen_model_bases/app/models/mb_label"
require_relative "fixtures/gen_model_bases/app/models/mb_plain"
require_relative "fixtures/gen_model_bases/gen/concerns"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# What the block logs.
def logged
  MB_LOG.clear
  yield
  MB_LOG.dup
end

test "the classes of a model are the ones its file names" do
  assert_equal "ApplicationRecord", MbBadge.superclass.name
  assert_equal "MbTagged", MbLabel.superclass.name
  assert_equal "ActiveRecord::Base", MbPlain.superclass.name
  assert_equal "Cybertrain::Model", MbAlone.superclass.name
  assert MbBadge.new.is_a?(ApplicationRecord)
  assert MbLabel.new.is_a?(ActiveRecord::Base)
  refute MbAlone.new.is_a?(ApplicationRecord)
end

test "the methods of ApplicationRecord, of the class and of the record" do
  MbBadge.delete_all
  MbBadge.create!(title: "One")
  MbBadge.create!(title: "Two")
  assert_equal "MbBadge One", MbBadge.first.label
  assert_equal ["Two"], MbBadge.latest_titles(1)
  assert_equal "Two", MbBadge.lookup(" Two ").title
end

test "its rules and callbacks run for each model, before the model's own" do
  badge = MbBadge.new(title: " ")
  refute badge.valid?
  assert_equal ["Title can't be blank"], badge.errors.full_messages
  badge.note = "blank"
  assert badge.valid?
  badge.title = "x" * 16
  refute badge.valid?
  assert_equal ["Title is long"], badge.errors.full_messages
  assert_equal ["created MbBadge One", "saved One"], logged { MbBadge.create!(title: " One ") }
  assert_equal ["checked Raw", "created MbCard Raw", "saved Raw"], logged { MbCard.create!(title: " Raw ") }
  card = MbCard.new(title: "One", note: "too long")
  refute card.valid?
  assert_equal ["Note is too long (maximum is 5 characters)"], card.errors.full_messages
end

test "a validate method that the model names again runs once" do
  assert_equal ["counted"], logged { MbBadge.new(title: "x", note: "count").valid? }
end

test "a model takes out a callback of ApplicationRecord for itself alone" do
  assert_equal " Two ", MbCard.create!(title: " Two ", note: "raw").title
  assert_equal "Two", MbBadge.create!(title: " Two ", note: "raw").title
end

test "its scopes are every model's, and a model's own replaces one" do
  MbCard.delete_all
  MbBadge.delete_all
  %w[b c a].each do |t|
    MbCard.create!(title: t)
    MbBadge.create!(title: t, note: t == "c" ? "n" : nil)
  end
  assert_equal %w[a b c], MbCard.newest.to_a.map { |x| x.title }
  assert_equal %w[a c b], MbBadge.newest.to_a.map { |x| x.title }
  assert_equal %w[c], MbBadge.noted.newest.titled("c").to_a.map { |x| x.title }
  assert_equal %w[a b], MbCard.latest_titles(2)
end

test "an STI subclass has them too" do
  MbCard.delete_all
  assert_equal ["checked Au", "created MbGoldCard Au", "shines Au", "saved Au"], logged { MbGoldCard.create!(title: "Au") }
  refute MbGoldCard.new(title: "").valid?
  assert_equal %w[Au], MbGoldCard.latest_titles(3)
end

test "an abstract class between ApplicationRecord and a model" do
  label = MbLabel.create!(title: " Red ")
  assert_equal "red", label.tag
  assert_equal %w[red], MbLabel.tags
  assert_equal %w[Red], MbLabel.tagged("red").newest.to_a.map { |x| x.title }
  refute MbLabel.new(title: "").valid?
end

test "a model of ActiveRecord::Base, and one with no class above it, have none of them" do
  refute MbPlain.new(title: "").valid?
  assert MbAlone.new(title: "").valid?
  assert_equal [], logged { MbPlain.create!(title: "x") }
  assert_equal " x ", MbAlone.create!(title: " x ").title
end

test "a concern's class methods run with the model for self" do
  MbBadge.delete_all
  MbAlone.delete_all
  MbBadge.create!(title: "One", note: "a")
  MbBadge.create!(title: "One", note: "b")
  %w[x y z].each { |t| MbAlone.create!(title: t) }
  assert_equal "b", MbBadge.find_titled("One", note: "b").note
  assert_equal "a", MbBadge.last.twin.note
  assert MbBadge.find_titled("Two").nil?
  assert_equal %w[x y], MbAlone.firsts
  assert_equal "MbAlone one", MbAlone.kept("one")
  assert_equal "MbBadge ", MbBadge.kept(nil)
  assert_equal "MbAlone one", MbAlone.kept(nil)
end

test "they read the concern's constants, whatever the model has, and its private methods" do
  MbAlone.delete_all
  ["a b", "c"].each { |t| MbAlone.create!(title: t) }
  assert_equal "ab/c", MbAlone.title_list
  assert_equal [true, false], [MbAlone.short?("ab"), MbAlone.short?("abc")]
  assert_equal [50, "+"], [MbAlone::LIMIT, MbAlone::SEPARATOR]
end

test "a model's own class method stays in the place of a concern's" do
  assert_equal ["none"], MbBadge.firsts
  assert_equal "hi?", MbBadge.shout("hi")
  assert_equal "HI!", MbPlainWords.shout("hi")
  assert_equal "a-b", MbBadge.joined(" a", "b ")
end

test "a hook that extends ClassMethods and opens the class is an included block" do
  MbAlone.delete_all
  assert MbAlone.create!(title: "One").hooked?
  assert_equal "*", MbAlone.star("Two").note
  assert_equal 1, MbAlone.stars
  assert_equal %w[Two], MbAlone.starred.to_a.map { |x| x.title }
end

test "a concern's normalizes, attribute, store_accessor and has_secure_token are the model's" do
  plain = MbPlain.new(title: " x ")
  assert_equal "x", plain.title
  assert_equal false, plain.loud
  plain.loud = "1"
  assert_equal true, plain.loud
  plain.theme = "dark"
  plain.save!
  assert_equal "dark", MbPlain.find(plain.id).theme
  assert_equal 30, plain.key.size
  plain.regenerate_key
  assert_equal 30, plain.key.size
end

test "an abstract class's are too" do
  label = MbLabel.new(title: "x", tag: "RED")
  assert_equal ["red", 1], [label.tag, label.weight]
  label.save!
  assert_equal 28, label.key.size
  label.regenerate_key
  assert_equal 28, label.key.size
end

test "class << self in a model, with private methods" do
  assert_equal "x", MbBadge.build(" x ").title
  assert_equal "a b", MbBadge.two
end

test "a concern in a model's own name, module MbBadge::Expiring" do
  MbBadge.delete_all
  MbBadge.create!(title: "New")
  assert_equal "expired", MbBadge.create!(title: "Old").note
  assert_equal %w[Old], MbBadge.expired.to_a.map { |x| x.title }
  assert_equal %w[Old], MbBadge.expired_titles
  assert_equal "expired expiring.rb", MbBadge.expired_word
  assert_equal "expired", MbBadge::Expiring::EXPIRED
end

test "one with its class reopened around it" do
  MbPlain.delete_all
  assert_equal "k-plain", MbPlain.create!(title: "plain").title
  MbPlain.create!(title: "other")
  assert_equal %w[k-plain], MbPlain.keyed.to_a.map { |x| x.title }
  assert_equal "k-x", MbPlain.key_of("x")
  assert_equal "k-", MbPlain::Keyed::PREFIX
end

test "a concern that an STI subclass includes again is its parent's" do
  card = MbGoldCard.new(title: "check")
  refute card.valid?
  assert_equal ["checked"], card.errors.full_messages
  assert_equal 1, logged { MbGoldCard.create!(title: "Ag", note: "ag") }.count("made Ag")
end
Cybertrain::Test.run!
