require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/active_record"
require "cybertrain/schema"
require_relative "support/schema_tables"

# The attribute declarations in every form Rails 8 takes and gen reads
# (docs/design.md D154, D267): attribute, normalizes, store_accessor,
# alias_attribute, attr_readonly and generates_token_for, in a model, its
# abstract class, a concern and a single table inheritance subclass
# (test/fixtures/gen_attribute_forms). What each test expects is what the
# same models answer under ActiveRecord 8.0.2.
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_attribute_forms/db/schema"
require_relative "fixtures/gen_attribute_forms/gen/concerns/models/concerns/af_tracked"
require_relative "fixtures/gen_attribute_forms/app/models/application_record"
require_relative "fixtures/gen_attribute_forms/app/models/af_tidy"
require_relative "fixtures/gen_attribute_forms/gen/models/af_item"
require_relative "fixtures/gen_attribute_forms/gen/lifted/models/af_item"
require_relative "fixtures/gen_attribute_forms/gen/lifted/models/af_gift"
require_relative "fixtures/gen_attribute_forms/gen/concerns"

Cybertrain.config.secret_key_base = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# The class of what a block raises, without the module it is in.
def raised
  yield
  "nothing"
rescue StandardError => e
  e.class.name.to_s.split("::").last.to_s
end

def titles(relation) = relation.to_a.map { |item| item.title }

test "a default is asked for each new record, over the table's, and is a change" do
  item = AfItem.new
  other = AfItem.new
  assert_equal 7, item.quantity
  assert_equal [1, 7], item.quantity_change
  assert_equal "draft", item.status
  assert_equal Date.new(2026, 1, 2), item.held_on
  assert_equal true, item.owner != other.owner
  assert_equal true, item.owner.start_with?("owner ")
  assert_equal %w[held_on owner quantity status], item.changed.sort
  assert_equal 3, AfItem.new(quantity: 3).quantity
  assert_nil AfItem.new(owner: nil).owner
end

test "a record that is read has its row's values, and its own defaults for the others" do
  AfItem.create!(title: "Read", quantity: 0, owner: "x", held_on: nil, level: 3, labels: ["old"])
  found = AfItem.find_by(title: "Read")
  assert_equal 0, found.quantity
  assert_equal "x", found.owner
  assert_nil found.held_on
  assert_equal 14, found.level
  assert_equal ["new"], found.labels
  assert_equal false, found.changed?
end

test "an attribute without a type holds what it is given" do
  item = AfItem.new
  assert_nil item.anything
  item.anything = { "a" => [1, 2.5] }
  assert_equal({ "a" => [1, 2.5] }, item.anything)
  item.anything = "text"
  assert_equal "text", item.anything
  item.labels << "more"
  assert_equal ["new", "more"], item.labels
  assert_equal ["new"], AfItem.new.labels
  assert_equal [], item.trace
end

test "the types that Rails has beside the columns'" do
  item = AfItem.new(big: "12", short: 5, tree: [1, nil], level: "3")
  assert_equal 12, item.big
  assert_equal 5, AfItem.new.big
  assert_equal "5", item.short
  assert_equal [1, nil], item.tree
  assert_equal 3, item.level
  assert_equal true, item.tracked
end

test "normalizes: several lines and names, it, a class method of a concern, nil" do
  item = AfItem.new(title: "  a   b ", slug: " SLUG ", owner: " Me ", code: "7", note: nil)
  assert_equal "a b", item.title
  assert_equal "slug", item.slug
  assert_equal "me", item.owner
  assert_equal "af-7", item.code
  assert_equal "", item.note
  item.title = " "
  assert_equal "none", item.title
  gift = AfGift.new(motto: " be kind ", verse: "a  b ", shout: "Hey", slug: " Up ")
  assert_equal ["BE KIND", "a b", "hEY", "up"], [gift.motto, gift.verse, gift.shout, gift.slug]
  assert_equal "a b", AfItem.normalize_value_for(:title, " a  b")
end

test "store_accessor: keys of a constant, prefix: and suffix:" do
  item = AfItem.new(theme: "dark", settings_color: "red", rank_kept: 2)
  item.settings_size = 3
  assert_equal({ "theme" => "dark", "color" => "red", "rank" => 2, "size" => 3 }, item.settings)
  assert_equal "red", item.settings_color
  assert_nil item.locale
end

test "alias_attribute: the record's methods" do
  item = AfItem.create!(subject: "First", state: "live", amount: 4, preferences: { "theme" => "x" })
  assert_equal "First", item.title
  assert_equal "First", item.subject
  assert_equal "live", item.state
  assert_equal "x", item.theme
  assert_equal item.id, item.number
  assert_equal Date.new(2026, 1, 2), item.day
  assert_equal 14, item.height
  assert_equal true, item.subject?
  assert_equal true, item.amount?
  assert_equal "First", item.read_attribute(:subject)
  item.subject = "  Second "
  assert_equal "Second", item.title
  assert_equal true, item.subject_changed?
  assert_equal ["First", "Second"], item.subject_change
  assert_equal "First", item.subject_was
  assert_equal "First", item.subject_in_database
  assert_equal ["title"], item.changed
  item.height = "9"
  assert_equal 9, item.level
  item.save!
  assert_equal ["First", "Second"], item.saved_change_to_subject
  assert_equal true, item.saved_change_to_subject?
  assert_equal "First", item.subject_before_last_save
  assert_equal ["nil to First", "\"First\" to Second"], item.trace
  assert_equal true, item.update(subject: "Third", remark: "r")
  assert_equal ["Third", "r"], [item.title, item.note]
  item.state = "draft"
  assert_equal ["live", "draft"], item.state_change
  item.restore_state!
  assert_equal "live", item.status
  item.update_columns(subject: "Fourth")
  assert_equal "Fourth", AfItem.find(item.id).title
  item.update_attribute(:amount, 5)
  assert_equal 5, AfItem.find(item.id).quantity
  item.increment!(:amount)
  assert_equal 6, AfItem.find(item.id).quantity
end

test "alias_attribute: errors and validations have the alias's name" do
  AfItem.create!(title: "Taken")
  item = AfItem.new(title: "far too long")
  assert_equal false, item.valid?
  assert_equal ["is too long (maximum is 8 characters)"], item.errors[:subject]
  assert_equal [], item.errors[:title]
  assert_equal ["Subject is too long (maximum is 8 characters)"], item.errors.full_messages
  item.title = "TAKEN"
  assert_equal false, item.valid?
  assert_equal ["has already been taken"], item.errors[:subject]
  item.title = nil
  assert_equal true, item.valid?
end

test "alias_attribute: the queries" do
  AfItem.delete_all
  AfItem.create!(title: "one", quantity: 1, status: "live", code: "1")
  AfItem.create!(title: "two", quantity: 2, code: "2")
  AfItem.create!(title: "three", quantity: 2, code: "3")
  assert_equal ["two"], AfItem.where(subject: " two ").pluck_str(:subject)
  assert_equal ["one"], titles(AfItem.where(state: "live"))
  assert_equal ["one", "three"], AfItem.where.not(subject: "two").order(:subject).pluck_str(:title)
  assert_equal ["two", "three", "one"], titles(AfItem.order(amount: :desc, subject: :desc))
  assert_equal ["two", "three", "one"], AfItem.order(subject: :desc).pluck_str(:title)
  assert_equal [["one", 1], ["three", 2]], AfItem.order(:subject).limit(2).pluck(:subject, :amount)
  assert_equal "two", AfItem.find_by(subject: "two").title
  assert_equal "one", AfItem.find_by!(reference: "1").title
  assert_equal true, AfItem.exists?(subject: "one")
  assert_equal 3, AfItem.count(:subject)
  assert_equal 1, AfItem.where(amount: 2..).where(subject: ["two", "x"]).count
  assert_equal 2, AfItem.where(amount: 1).rewhere(amount: 2).count
  assert_equal "four", AfItem.find_or_create_by!(subject: "four").title
  assert_equal "five", AfItem.where(subject: "five").first_or_initialize.title
  assert_equal ["one", "two", "three", "four"], AfItem.select(:subject).order(:id).to_a.map { |item| item.subject }
  assert_equal "MissingAttributeError", raised { AfItem.select(:subject).first.amount }
  assert_equal 1, AfItem.where(subject: "one").update_all(subject: "uno", amount: 9)
  assert_equal ["uno", 9], AfItem.order(:id).pluck(:title, :quantity).first
end

test "attr_readonly: set once, then refused" do
  item = AfItem.new(code: "1")
  item.code = "2"
  item.save!
  assert_equal "ReadonlyAttributeError", raised { item.code = "3" }
  assert_equal "ReadonlyAttributeError", raised { item.reference = "3" }
  assert_equal "ReadonlyAttributeError", raised { item.update(code: "3") }
  assert_equal "af-2", item.code
  item.update!(title: "kept")
  assert_equal "af-2", item.reload.code
  assert_equal 1, AfItem.where(id: item.id).update_all(code: "af-4")
  assert_equal "af-4", item.reload.code
end

test "self.locking_column = nil: lock_version is a column as any other" do
  item = AfItem.create!(title: "lock")
  stale = AfItem.find(item.id)
  item.update!(title: "locked")
  assert_equal 0, item.lock_version
  assert_equal true, stale.update(title: "stale")
end

test "generates_token_for: a block that reads the record as self" do
  item = AfItem.create!(title: "token", slug: "s", code: "9")
  share = item.generate_token_for(:share)
  mail = item.generate_token_for(:mail)
  tracking = item.generate_token_for(:tracking)
  assert_equal item.id, AfItem.find_by_token_for(:share, share).id
  assert_equal item.id, AfItem.find_by_token_for(:tracking, tracking).id
  item.update!(title: "changed")
  assert_equal true, AfItem.find_by_token_for(:share, share).nil?
  assert_equal item.id, AfItem.find_by_token_for(:mail, mail).id
  item.update!(slug: "t")
  assert_equal true, AfItem.find_by_token_for(:mail, mail).nil?
end

test "a single table inheritance subclass adds its own" do
  gift = AfGift.new(label: " Bow ")
  assert_equal 2, gift.quantity
  assert_equal true, gift.wrapped
  assert_equal true, gift.paper
  assert_equal true, gift.paper?
  assert_equal "To you", gift.card
  assert_equal "bow", gift.slug
  assert_equal ["new"], gift.labels
  assert_equal "draft", gift.status
  gift.paper = "0"
  assert_equal false, gift.wrapped
  gift.assign_attributes(card: "FOR ME", ribbon: "red", theme: "t")
  assert_equal "For me", gift.card
  assert_equal({ "ribbon" => "red", "theme" => "t" }, gift.settings)
  gift.save!
  assert_equal "ReadonlyAttributeError", raised { gift.slug = "x" }
  assert_equal "ReadonlyAttributeError", raised { gift.label = "x" }
  assert_equal "ReadonlyAttributeError", raised { gift.live! }
  assert_equal 1, AfGift.where(label: "BOW").count
  assert_equal ["bow"], AfGift.order(:label).pluck_str(:label)
  found = AfGift.find(gift.id)
  assert_equal ["To you", 2, "red"], [found.card, found.quantity, found.ribbon]
  assert_equal found.id, AfGift.find_by_token_for(:gift, found.generate_token_for(:gift)).id
  item = AfItem.create!(title: "plain", slug: "p")
  item.slug = "q"
  assert_equal "q", item.slug
  assert_equal false, item.respond_to?(:label)
end

Cybertrain::Test.run!
