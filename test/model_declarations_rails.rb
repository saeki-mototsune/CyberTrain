require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/active_model"
require "cybertrain/active_record"
require "cybertrain/schema"
require_relative "support/schema_tables"

# Every form of a model's declarations that Rails 8 takes and gen reads
# (docs/design.md D267): the checked-in gen/ of
# test/fixtures/gen_model_declarations_rails with its app/models files,
# loaded as gen/app.rb loads them and driven against SQLite. What each test
# expects is what the same models answer under ActiveRecord 8.0.2.
# cybertrain-test: standalone -- Spinel refuses its scopes beside other models: their `where` has no one class to go to (D143)
require_relative "fixtures/gen_model_declarations_rails/db/schema"
require_relative "fixtures/gen_model_declarations_rails/gen/concerns/models/concerns/mr_leveled"
require_relative "fixtures/gen_model_declarations_rails/gen/concerns/models/concerns/mr_priced"
require_relative "fixtures/gen_model_declarations_rails/gen/concerns/models/concerns/mr_ranked"
require_relative "fixtures/gen_model_declarations_rails/app/validators/mr_prefix_validator"
require_relative "fixtures/gen_model_declarations_rails/app/validators/mr_upper_validator"
require_relative "fixtures/gen_model_declarations_rails/gen/lifted/models/application_record"
require_relative "fixtures/gen_model_declarations_rails/app/models/mr_device"
require_relative "fixtures/gen_model_declarations_rails/gen/models/mr_count"
require_relative "fixtures/gen_model_declarations_rails/gen/models/mr_event"
require_relative "fixtures/gen_model_declarations_rails/gen/models/mr_post"
require_relative "fixtures/gen_model_declarations_rails/gen/models/mr_task"
require_relative "fixtures/gen_model_declarations_rails/gen/lifted/models/mr_count"
require_relative "fixtures/gen_model_declarations_rails/app/models/mr_post"
require_relative "fixtures/gen_model_declarations_rails/app/models/mr_note"
require_relative "fixtures/gen_model_declarations_rails/gen/lifted/models/mr_event"
require_relative "fixtures/gen_model_declarations_rails/gen/lifted/models/mr_party"
require_relative "fixtures/gen_model_declarations_rails/gen/lifted/models/mr_task"
require_relative "fixtures/gen_model_declarations_rails/gen/concerns"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def titles(relation) = relation.to_a.map { |post| post.title }

MrPost.create!(title: "one", slug: "a", views: 5)
MrPost.create!(title: "two", views: 50)
MrPost.create!(title: "10%", slug: "c", views: 500)
MrNote.create!(title: "ten", views: 1000)

test "a scope's lambda in every spelling, over several lines, with a default" do
  assert_equal ["10%", "ten"], titles(MrPost.popular)
  assert_equal ["two", "10%", "ten"], titles(MrPost.popular(50))
  assert_equal ["one", "two"], titles(MrPost.in_words)
  assert_equal ["one", "two"], titles(MrPost.small_pages)
  assert_equal 4, MrPost.everything.count
  assert !(all = MrPost.all).everything.equal?(all)
end

test "a scope whose body answers nil is the relation it is called on" do
  assert_equal ["ten", "10%", "two", "one"], titles(MrPost.sorted_by("views"))
  assert_equal ["10%", "one", "ten", "two"], titles(MrPost.sorted_by("title"))
  assert_equal ["one", "two"], titles(MrPost.where("views < 100").sorted_by("size"))
  assert_equal ["two"], titles(MrPost.titled("two"))
  assert_equal ["one"], titles(MrPost.where(views: 5).titled(nil))
  assert_equal ["one"], titles(MrPost.mine?(5))
  assert_equal 4, MrPost.mine?(nil).count
end

test "each query in a scope starts from the relation the scope is called on" do
  assert_equal ["one", "ten"], titles(MrPost.cheap_or_named("ten"))
  assert_equal ["one"], titles(MrPost.where("views < 100").cheap_or_named("ten"))
  assert_equal ["one", "two", "ten"], titles(MrPost.either)
  assert_equal ["one", "10%"], titles(MrPost.in_parts)
  assert_equal ["two"], titles(MrPost.as_many_as("two"))
  assert_equal ["two"], titles(MrPost.any_or_all("two"))
  assert_equal 4, MrPost.any_or_all("none").count
  assert_equal ["one", "two"], titles(MrPost.where("views < 100").any_or_all("ten"))
  # One call that a block or a loop makes again and again.
  assert_equal ["one", "ten"], titles(MrPost.titled_any(["one", "ten"]))
  assert_equal ["one"], titles(MrPost.where("views < 100").titled_any(["one", "ten"]))
  assert_equal 4, MrPost.titled_any([]).count
  assert_equal ["one", "ten"], titles(MrPost.titled_each(["one", "ten"]))
end

test "a scope leaves the relation it is called on as it was" do
  kept = MrPost.where("views < 100")
  sql = kept.bound_sql__sql
  assert_equal ["one"], titles(kept.titled("one"))
  assert_equal ["one", "two"], titles(kept.in_parts.or(kept.either))
  assert_equal ["one"], titles(kept.titled_any(["one", "ten"]))
  assert_equal ["two"], titles(kept.any_or_all("two"))
  assert_equal ["two"], titles(kept.hot("views"))
  # One that answers the relation itself answers a relation of its own.
  all = kept.everything
  assert_equal ["one"], titles(all.where(title: "one"))
  assert_equal ["one", "two"], titles(all)
  assert_equal sql, kept.bound_sql__sql
  assert_equal ["one", "two"], titles(kept)
end

test "a scope that finds nothing answers the relation as it was" do
  assert_equal 4, MrPost.named("none").count
  assert_equal ["one", "two"], titles(MrPost.where("views < 100").unless_any("ten"))
  assert_equal 0, MrPost.unless_any("ten").count
  assert_equal ["two"], titles(MrPost.where(title: "two").unchanged)
end

test "a scope with next and return" do
  assert_equal [], titles(MrPost.searched(nil))
  assert_equal ["ten"], titles(MrPost.where(views: 1000).searched(""))
  assert_equal ["10%"], titles(MrPost.searched("0%"))
  assert_equal ["two", "10%"], titles(MrPost.between(10, most: 500))
  assert_equal ["10%"], titles(MrPost.between(10, slugged: true))
end

test "a scope with keywords, a splat and options, and one that calls others" do
  assert_equal ["ten", "10%", "two"], titles(MrPost.hot("views"))
  assert_equal ["10%", "ten"], titles(MrPost.where("views > 5").hot("title", least: 60))
  assert_equal ["one", "two"], titles(MrPost.tagged("one", "two"))
  assert_equal ["two"], titles(MrPost.having_all(title: "two", views: 50))
end

test "the scopes of a concern, of the class above and of an STI subclass read their own constants" do
  assert_equal ["two", "10%", "ten"], titles(MrPost.ranked)
  assert_equal ["one", "two"], titles(MrPost.paged)
  assert_equal ["ten"], titles(MrNote.ranked.paged(5))
  assert_equal ["ten"], titles(MrNote.short)
  assert_equal ["ten"], titles(MrNote.famous)
  assert_equal [], titles(MrNote.famous(least: 2000))
end

test "enums of words, of constants and of keywords" do
  task = MrTask.create!(size: :large, device: :ios, kind: "to do", rank: :first_class)
  task = MrTask.find(task.id)
  assert_equal ["open", "low", "large", "ios", "to do", "first_class", "so so"],
               [task.state, task.level, task.size, task.device, task.kind, task.rank, task.mood]
  assert task.is_open?
  assert task.large_size?
  assert task.kind_to_do?
  assert task.first_class?
  refute task.good?
  refute task.respond_to?(:ios?)
  refute MrTask.respond_to?(:low)
  assert_equal 1, MrTask.is_open.large_size.ios.first_class.so_so.count
  assert_equal 0, MrTask.not_kind_to_do.count
  assert_equal 1, MrTask.where(level: "low", size: :large, device: "ios").count
  assert_equal({ "small" => 1, "large" => 1000 }, MrTask.sizes)
  assert_equal({ "android" => "Android", "ios" => "iOS" }, MrTask.devices)
  assert_equal({ "low" => "low", "high" => "high" }, MrTask.levels)
  task.is_shut!
  assert_equal "shut", MrTask.find(task.id).state
  task.kind = "other"
  refute task.valid?
  assert_equal ["Kind is not included in the list"], task.errors.full_messages
  task.kind = nil
  assert task.valid?
end

# The messages of a record validated in a context.
def said(event, context = nil)
  event.valid?(context)
  event.errors.full_messages.sort
end

test "validates_presence_of and the others take the options of the rule and of the line" do
  assert_equal ["Title is needed", "create without a title"], said(MrEvent.new)
  assert_equal [], said(MrEvent.new, :import)
  assert_equal ["Code is over 8", "Title is over 8"], said(MrEvent.new(title: "a long one", code: "LONGER THAN 8"))
  assert_equal ["Title is over 3"], said(MrEvent.new(title: "long", seats: 13)).select { |m| m.start_with?("Title") }
  short = MrEvent.new(title: "a", code: "A", starts_on: Date.new(2026, 2, 1), open: true)
  assert_equal [], said(short)
  assert_equal ["Code is too short (minimum is 2 characters)"], said(short, :publish)
end

test "a rule's option is asked of the record at each validation" do
  event = MrEvent.new(title: "a", kind: "party")
  assert_equal ["Kind shouts of a"], said(MrEvent.new(title: "a", kind: "TALK")).select { |m| m.include?("shouts") }
  assert_equal [], said(event)
  event.seats = 1
  assert_equal ["Kind is not included in the list"], said(event)
  event.seats = 101
  assert_equal ["Seats Seats: 101 of a is over 100"], said(event)
  event.kind = "talk"
  event.seats = 11
  assert_equal ["Seats Seats: 11 of a is over 10"], said(event)
  event.seats = 1000
  assert_equal ["Seats are too many"], said(event)
  event.seats = 10
  assert_equal [], said(event)
end

test "in: takes a Range of dates or floats, with open ends, and the class's own list" do
  event = MrEvent.new(title: "a", starts_on: Date.new(2025, 12, 31))
  assert_equal ["Starts on can't be blank"], said(event)
  event.starts_on = Date.new(2026, 1, 1)
  assert_equal [], said(event)
  event.starts_on = Date.new(2026, 5, 5)
  assert_equal ["Starts on is reserved"], said(event)
  event.starts_on = Date.new(2026, 5, 6)
  event.ends_on = Date.new(2026, 5, 6)
  assert_equal ["Ends on must be greater than 2026-05-06"], said(event)
  event.ends_on = Date.new(2027, 5, 6)
  assert_equal ["Ends on must be less than 2027-01-01"], said(event)
  event.ends_on = nil
  event.price = 9.6
  assert_equal ["Price is not included in the list"], said(event)
  event.price = 7.5
  assert_equal ["Price 7.5 is no price of a in 0.5..9.5, but one of a list"], said(event)
  event.price = 2.0
  event.seats = 2
  assert_equal ["Price 2.0 is no price of a in 0.5..9.5, but one of a list"], said(event)
  event.seats = nil
  assert_equal [], said(event)
end

test "numericality in: and even:, a Regexp the record picks, a list of true and false" do
  assert_equal ["Floor must be even", "Floor must be in 0..9"], said(MrEvent.new(title: "a", floor: 11))
  assert_equal ["Floor must be even"], said(MrEvent.new(title: "a", floor: 3))
  assert_equal ["Code is invalid"], said(MrEvent.new(title: "a", kind: "party", code: "TALK"))
  assert_equal [], said(MrEvent.new(title: "a", kind: "party", code: "PLAY"))
  assert_equal ["Code is invalid"], said(MrEvent.new(title: "a", code: "PLAY"))
  assert_equal ["Open is not included in the list"], said(MrEvent.new(title: "a"), :publish)
end

test "a context of the application's own runs its rules, its callbacks and no :create ones" do
  event = MrEvent.new(open: false)
  assert_equal ["Title is needed", "publish without a title"], said(event, :publish)
  assert_equal "talk", event.kind
  assert_nil event.validation_context
  event.title = "a"
  event.open = true
  assert_equal ["Starts on is missing"], said(event, :publish)
  assert_equal [], said(event)
  refute event.save(context: :publish)
  event.starts_on = Date.new(2026, 2, 1)
  assert event.save(context: :publish)
  assert event.invalid?(:archive) == false
  event.code = "YES"
  assert_equal ["Code starts with no X"], said(event, :archive)
  assert_equal [], said(event)
end

test "uniqueness in a scope of several columns" do
  day = Date.new(2026, 3, 1)
  first = MrEvent.create!(title: "one", floor: 2, seats: 3, starts_on: day)
  assert_equal [], said(first, :archive)
  assert_equal ["Floor has already been taken"], said(MrEvent.new(title: "two", floor: 2, seats: 3, starts_on: day), :archive)
  assert_equal [], said(MrEvent.new(title: "two", floor: 2, seats: 3), :archive)
  assert_equal [], said(MrEvent.new(title: "two", floor: 2, seats: 4, starts_on: day), :archive)
end

test "validate with a block that takes the record, and validators by Rails' names" do
  assert_equal ["is bad"], said(MrEvent.new(title: "bad"))
  assert_equal ["Code is not in capitals"], said(MrEvent.new(title: "a", code: "low"))
end

test "a subclass has the rules above it and its own, with conditions and options of its own" do
  party = MrParty.new(title: "a", floor: 2, seats: 2)
  assert_equal [], said(party)
  party.floor = 8
  party.seats = 4
  assert_equal ["Code can't be blank", "Floor is odd for a"], said(party)
  party = MrParty.new(title: "work", floor: 2, seats: 0)
  assert_equal ["Seats are for nobody", "Title is no party"], said(party)
  assert_equal ["Kind is not in capitals", "Title is needed", "create without a title"], said(MrParty.new(kind: "talk"))
  assert_equal [], said(MrEvent.new(title: "work", floor: 8))
end

# The messages of `context` for a record made of `values`.
def count_errors(context, values)
  record = MrCount.new(values)
  record.valid?(context)
  record.errors.full_messages
end

test "false, an empty Hash and white space of any kind are blank" do
  assert_equal ["Label can't be blank", "Done can't be blank", "Extras can't be blank"],
               count_errors(:presence, { "label" => "\u3000\u00a0 \n", "done" => false, "extras" => {} })
  assert_equal Array.new(0) { "" }, count_errors(:presence, { "label" => "\u3000a", "done" => true, "extras" => { "a" => 1 } })
  assert_equal Array.new(0) { "" }, count_errors(:absence, { "label" => "\u2003" })
  assert_equal ["Label must be blank"], count_errors(:absence, { "label" => "\u3042" })
  assert_equal ["Label can't be blank"], count_errors(:comparison, { "label" => "\u3000" })
  assert_equal Array.new(0) { "" }, count_errors(:least_or_blank, { "label" => "\u3000" })
end

test "nil breaks every limit of a length but a maximum: alone" do
  none = Array.new(0) { "" }
  assert_equal ["Label is too short (minimum is 3 characters)"], count_errors(:least, { "label" => nil })
  assert_equal ["Label is the wrong length (should be 3 characters)"], count_errors(:exactly, { "label" => nil })
  assert_equal ["Label is too short (minimum is 2 characters)"], count_errors(:between, { "label" => nil })
  assert_equal none, count_errors(:most, { "label" => nil })
  assert_equal ["Label is too long (maximum is 3 characters)"], count_errors(:most_not_nil, { "label" => nil })
  assert_equal ["Label is too short (minimum is 1 character)", "Label is too long (maximum is 3 characters)"],
               count_errors(:most_not_blank, { "label" => nil })
  assert_equal ["Label is too short (minimum is 1 character)"], count_errors(:most_not_blank, { "label" => "" })
  assert_equal none, count_errors(:most_not_blank, { "label" => "abc" })
  assert_equal none, count_errors(:format, { "label" => nil })
end

test "numericality asks about the number as it was assigned" do
  none = Array.new(0) { "" }
  ["abc", "12abc", "0x1A", "1__0", ""].each do |text|
    assert_equal ["Size is not a number"], count_errors(:number, { "size" => text })
  end
  assert_equal ["Size is not a number"], count_errors(:whole, { "size" => true })
  ["3.7", "1e2", "1_000", " 3 "].each do |text|
    assert_equal none, count_errors(:number, { "size" => text })
    assert_equal ["Size must be an integer"], count_errors(:whole, { "size" => text })
  end
  assert_equal ["Size must be an integer"], count_errors(:whole, { "size" => 3.7 })
  assert_equal none, count_errors(:whole, { "size" => "+7" })
  assert_equal none, count_errors(:large, { "size" => 9_007_199_254_740_993 })
  assert_equal ["Size must be greater than 9007199254740992"], count_errors(:large, { "size" => 9_007_199_254_740_992 })
  assert_equal ["Size must be in 1.5..3"], count_errors(:range, { "size" => 3.7 })
  assert_equal none, count_errors(:range, { "size" => 1.5 })
  assert_equal ["Size 1000 is off"], count_errors(:odd, { "size" => 1000 })
  assert_equal none, count_errors(:whole_ratio, { "ratio" => 1 })
  assert_equal ["Ratio must be an integer"], count_errors(:whole_ratio, { "ratio" => 1.0 })
  assert_equal none, count_errors(:third, { "ratio" => 0.1 + 0.2 })
  assert_equal none, count_errors(:whole_amount, { "amount" => 0 })
  assert_equal ["Amount is not a number"], count_errors(:whole_amount, { "amount" => "x" })
  assert_equal ["Places must be an integer"], count_errors(:places, { "places" => "2.5" })
  assert_equal none, count_errors(:places, { "places" => nil })
end

test "what a number was assigned as is forgotten when it is written again, saved or reloaded" do
  record = MrCount.new("size" => "12abc")
  refute record.valid?(:number)
  assert_equal 12, record.size
  record.size = 12
  assert record.valid?(:number)
  record.size = "12abc"
  refute record.valid?(:number)
  assert record.save
  assert record.valid?(:number)
  record.size = "x"
  record.reload
  assert_equal 12, record.size
  assert record.valid?(:number)
end

test "what a number was assigned as is forgotten when the attributes are restored" do
  record = MrCount.create!(size: 5, ratio: 1.5)
  ["restore_attributes", "restore_size!", "clear_changes_information"].each do |way|
    record.size = "12abc"
    refute record.valid?(:number)
    case way
    when "restore_attributes" then record.restore_attributes
    when "restore_size!" then record.restore_size!
    else record.clear_changes_information
    end
    assert record.valid?(:number)
    assert_equal way == "clear_changes_information" ? 12 : 5, record.size
    record.size = 5
    record.changes_applied
  end
  # Text that is no number is a change, even over the 0 it is cast to.
  zero = MrCount.create!(size: 0, ratio: 0.0)
  zero.size = "x"
  zero.ratio = "x"
  assert zero.size_changed?
  assert zero.ratio_changed?
  assert_equal ["size", "ratio"], zero.changed
  zero.restore_attributes
  refute zero.changed?
  assert zero.valid?(:number)
  zero.size = "0"
  refute zero.changed?
  zero.size = "0x"
  refute zero.changed?
  refute zero.valid?(:number)
end

test "a copy of a saved record has the number, a copy of a new one what was assigned" do
  saved = MrCount.create!(size: 5)
  saved.size = "12abc"
  copy = saved.dup
  assert_equal 12, copy.size
  assert copy.valid?(:number)
  refute saved.valid?(:number)
  refute MrCount.new("size" => "12abc").dup.valid?(:number)
end

test "white space is no number, and a decimal is compared as it is rounded" do
  assert_nil MrCount.new("size" => " ").size
  assert_nil MrCount.new("ratio" => " \n").ratio
  assert_equal Array.new(0) { "" }, count_errors(:places, { "places" => " " })
  assert_equal ["Amount must be greater than 0"], count_errors(:paid, { "amount" => "0.001" })
  assert_equal ["Amount must be greater than 0"], count_errors(:paid, { "amount" => 0.004 })
  assert_equal Array.new(0) { "" }, count_errors(:paid, { "amount" => "0.005" })
end

test "errors.add with an attribute alone says that it is invalid" do
  record = MrCount.new
  record.errors.add(:label)
  assert_equal ["Label is invalid"], record.errors.full_messages
end

test "validates!, errors.add with a key of the dictionaries, and one context at a time" do
  assert_equal Array.new(0) { "" }, count_errors(:strict, { "label" => "ab", "size" => 2 })
  message = assert_raises("Cybertrain::StrictValidationFailed") { MrCount.new("label" => "ab", "size" => 3).valid?(:strict) }
  assert_equal "Label is too short (minimum is 3 characters)", message
  assert_equal ["Label can't be blank", "Label is too short (minimum is 1 character)", "Size is odd", "is invalid"],
               count_errors(:added, { "size" => 1 })
  message = assert_raises("ArgumentError") { MrCount.new.valid?([:strict, :added]) }
  assert_equal "valid? takes one context; ask for each of them", message
end

Cybertrain::Test.run!
