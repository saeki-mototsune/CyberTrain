require "cybertrain/test"
require "cybertrain/core_ext"
# cybertrain-test: standalone -- it checks `try` without gen's table, which another test's fixture defines (D143)

# What Active Support adds to Ruby's own classes, as its 8.1 answers
# (docs/design.md D285; test/cruby/core_ext_rails.rb compares the two). Plain
# Ruby, no FFI: the snapshot comes from CRuby or the compiled binary alike.

class CoreExtBox
  attr_accessor :label

  def initialize(items)
    @items = items
  end

  def empty? = @items.empty?
  def include?(item) = @items.include?(item)
end

class CoreExtPlain
end

# The bug that keeps `class Array` closed (spikes/NOTES.md rule 134): an
# Array's objects a module holds keep their class.
module CoreExtRegistry
  @boxes = Array.new(1) { CoreExtBox.new(["a"]) }

  def self.held? = @boxes[0].include?("a")
end

test "blank?, present? and presence, for every kind of value" do
  values = [nil, false, "", " \n\t", "\u3000\u00a0", [], {}, CoreExtBox.new([])]
  assert_equal [true], values.map { |value| value.blank? }.uniq
  assert_equal [false], values.map { |value| value.present? }.uniq
  assert_equal [true], values.map { |value| value.presence.nil? }.uniq
  values = [0, 1.5, true, "a", " a ", "\u3000a", :a, [nil], { a: nil }, (1..2), Time.utc(2027), CoreExtPlain.new,
            CoreExtBox.new([1])]
  assert_equal [false], values.map { |value| value.blank? }.uniq
  assert_equal [true], values.map { |value| value.present? }.uniq
  assert_equal [false], values.map { |value| value.presence.nil? }.uniq
  assert_equal "none", "".presence || "none"
  assert_equal "a", "a".presence || "none"
  assert_equal [1], [1].presence
  refute "\xff".blank?
end

test "in? and presence_in" do
  assert 1.in?([1, 2])
  refute 3.in?([1, 2])
  assert "a".in?(%w[a b])
  assert "a".in?("cat")
  assert :a.in?({ a: 1 })
  assert 4.in?(1..5)
  assert nil.in?([nil])
  assert "x".in?(CoreExtBox.new(["x"]))
  assert_equal "new", "new".presence_in(%w[new old])
  assert_nil "odd".presence_in(%w[new old])
  message = "The parameter passed to #in? must respond to #include?"
  assert_equal message, assert_raises(ArgumentError) { 1.in?(nil) }
  assert_equal message, assert_raises(ArgumentError) { 1.in?(5) }
  assert_raises(TypeError) { 1.in?("123") }
end

test "lists" do
  assert [1, 2].exclude?(3)
  refute "cat".exclude?("a")
  assert_equal [true, false, false], [[1, 2].many?, [1].many?, [].many?]
  assert_equal [true, false], [[1, 2, 3].many? { |n| n > 1 }, [1, 2].many? { |n| n > 1 }]
  assert (1..3).many?
  assert_equal({ 1 => "b", 2 => "cc" }, %w[a cc b].index_by { |word| word.size })
  assert_equal({ 1 => "b", 2 => "cc" }, %w[a cc b].index_by(&:size))
  assert_equal({ "a" => 1, "bb" => 2 }, %w[a bb].index_with(&:size))
  assert_equal({ "a" => true, "b" => true }, %w[a b].index_with(true))
  assert_equal({ "a" => nil }, ["a"].index_with)
  assert_equal [1, "x"], [nil, 1, "", "x", " ", false].compact_blank
  words = ["", "a"]
  assert_equal ["a"], words.compact_blank!
  assert_equal ["a"], words
  assert_equal({ a: 1 }, { a: 1, b: nil, c: "" }.compact_blank)
  settings = { a: "x", b: "" }
  settings.compact_blank!
  assert_equal [:a], settings.keys
  assert_equal [[3], [3], [3]], [[1, 2, 3].without(1, 2), [1, 2, 3].excluding(1, 2), [1, 2, 3].excluding([1, 2])]
  assert_equal [1, 2, 3], [1].including(2, [3])
  assert_equal [2, 3, 4, 5, 4, 3], [[1, 2].second, [1, 2, 3].third, (1..4).to_a.fourth, (1..5).to_a.fifth,
                                    (1..5).to_a.second_to_last, (1..5).to_a.third_to_last]
  assert_nil [1].second
  assert_nil [1].second_to_last
end

test "sole and in_groups_of" do
  assert_equal "a", ["a"].sole
  assert_equal "no item found", assert_raises(Enumerable::SoleItemExpectedError) { [].sole }
  assert_equal "multiple items found", assert_raises(Enumerable::SoleItemExpectedError) { [1, 2].sole }
  assert_equal [[1, 2], [3, nil]], [1, 2, 3].in_groups_of(2)
  assert_equal [[1, 2], [3, 0]], [1, 2, 3].in_groups_of(2, 0)
  assert_equal [[1, 2], [3]], [1, 2, 3].in_groups_of(2, false)
  seen = []
  %w[a b c].in_groups_of(2, "-") { |row| seen << row.join }
  assert_equal %w[ab c-], seen
  assert_raises(ArgumentError) { [1].in_groups_of(0) }
end

test "try without gen's table" do
  assert_nil nil.try(:name)
  assert_nil nil.try { |value| value.to_s }
  assert_equal 2, 1.try { |value| value + 1 }
  error = assert_raises(ArgumentError) { 1.try(:name) }
  assert error.start_with?("try(:name): no call in app/, lib/, config/, db/ or test/ has this written out")
end

test "strings" do
  assert_equal "a b c", " a\n b\u3000 c ".squish
  text = +" a  b "
  assert_equal "a b", text.squish!
  assert_equal "a b", text
  assert_equal ["Hello...", "Hello", "Hello...", "料金…"], ["Hello world".truncate(8), "Hello".truncate(5),
                                                          "Hello world".truncate(10, separator: " "), "料金表です".truncate(3, omission: "…")]
  assert_equal ["posts", "post", "post", "people"], ["post".pluralize, "post".pluralize(1), "posts".singularize, "person".pluralize(2)]
  assert_equal ["BlogPost", "blogPost", "blog_post", "blog_posts", "BlogPost"],
               ["blog_post".camelize, "blog_post".camelize(:lower), "BlogPost".underscore, "BlogPost".tableize, "blog_posts".classify]
  assert_equal ["Author", "Published at", "The Last Stand", "Post"],
               ["author_id".humanize, "published_at".humanize, "the last_stand".titleize, "Admin::Post".demodulize]
  assert_equal ["creme-brulee", "a_b", ""], ["Crème Brûlée!".parameterize, "a b".parameterize(separator: "_"), "日本".parameterize]
  # A letter and its combining mark are one.
  assert_equal "creme", "cre\u0300me".parameterize
  assert_equal %w[1st 2nd 3rd 4th 11th 22nd], [1, 2, 3, 4, 11, 22].map { |n| n.ordinalize }
  assert "cat".starts_with?("c") && "cat".ends_with?("x", "t")
end

test "to_sentence in the locale's words" do
  assert_equal ["", "a", "a and b", "a, b, and c"], [[], ["a"], %w[a b], %w[a b c]].map { |list| list.to_sentence }
  assert_equal "a or b", %w[a b].to_sentence(two_words_connector: " or ")
  I18n.available_locales = [:en, :ja]
  I18n.with_locale(:ja) { puts [%w[a b].to_sentence, %w[a b c].to_sentence].inspect }
end

test "numbers of bytes" do
  assert_equal [1024, 5_242_880, 1_073_741_824, 1536.0], [1.kilobyte, 5.megabytes, 1.gigabyte, 1.5.kilobytes]
end

test "the keys of a Hash" do
  assert_equal [:a, :b], { "a" => 1, "b" => 2 }.symbolize_keys.keys
  assert_equal %w[a b], { a: 1, b: 2 }.stringify_keys.keys
  deep = { "a" => [{ "b" => 1 }] }.deep_symbolize_keys
  assert_equal 1, deep[:a][0][:b]
  assert_equal [1, 3], { a: 1 }.reverse_merge({ a: 2, b: 3 }).values
  merged = { a: { b: 1, c: 2 } }.deep_merge({ a: { c: 3 } })
  assert_equal [1, 3], merged[:a].values
  assert_raises(ArgumentError) { { a: 1 }.assert_valid_keys(:b) }
end

test "to_query" do
  assert_equal "ids%5B%5D=1&ids%5B%5D=2&q=a+b", { q: "a b", ids: [1, 2] }.to_query
  assert_equal "user%5Bname%5D=x", { name: "x" }.to_query("user")
end

test "to_fs, in Time.zone for a UTC Time" do
  at = Time.utc(2026, 11, 4, 20, 30, 5)
  assert_equal ["04 Nov 20:30", "2026-11-04 20:30:05", "November 4th, 2026 20:30"], [at.to_fs(:short), at.to_fs(:db), at.to_fs(:long_ordinal)]
  Cybertrain::Clock.zone = Time.find_zone!("Asia/Tokyo")
  assert_equal ["05 Nov 05:30", "2026-11-04 20:30:05", "November 5th, 2026 05:30", "2026-11-05T05:30:05+09:00"],
               [at.to_fs(:short), at.to_fs(:db), at.to_fs(:long_ordinal), at.to_fs(:iso8601)]
  Cybertrain::Clock.zone = Time.find_zone!("UTC")
  Time::DATE_FORMATS[:clock] = "%H.%M"
  assert_equal "20.30", at.to_fs(:clock)
  assert_equal "November 04, 2026", Date.new(2026, 11, 4).to_fs(:long)
  assert_equal ["1,234,567", "5"], [1_234_567.to_fs(:delimited), 5.to_fs]
end

test "calendar months and years" do
  assert_equal [2_629_746, 31_556_952], [1.month.to_i, 1.year.to_i]
  travel_to(Time.utc(2026, 3, 31, 12)) do
    assert_equal [Time.utc(2026, 2, 28, 12), Time.utc(2027, 3, 31, 12)], [1.month.ago, 1.year.from_now]
    assert_equal Time.utc(2026, 5, 2, 12), Time.current + (1.month + 2.days)
    assert_equal [true, false], [1.month.ago.past?, 1.month.ago.future?]
  end
  assert_equal [Date.new(2026, 2, 28), Date.new(2026, 1, 31), Date.new(2026, 2, 7)],
               [Date.new(2026, 1, 31) + 1.month, Date.new(2026, 1, 30) + 1.day, Date.new(2026, 1, 31) + 7]
end

test "Time.zone's times are UTC, read in the zone by in_time_zone" do
  Cybertrain::Clock.zone = Time.find_zone!("Asia/Tokyo")
  travel_to(Time.utc(2026, 11, 4, 20, 30)) do
    now = Time.zone.now
    assert_equal [20, 5, "05 05:30"], [now.hour, now.in_time_zone.hour, now.in_time_zone.strftime("%d %H:%M")]
    assert_equal [Date.new(2026, 11, 5), true], [Time.zone.today, now.today?]
    assert_equal [2026, 11], [now.in_time_zone.year, now.in_time_zone.month]
    assert_equal Time.utc(2026, 11, 4, 15), now.all_day.begin
    assert_equal Time.utc(2026, 11, 4, 8), now.all_day(zone: "Europe/London").begin + 8 * 3600
    assert_equal Time.utc(2026, 11, 5, 0), now.in_time_zone.change(hour: 9)
  end
  assert_equal Time.utc(2026, 3, 1, 0), Time.zone.parse("2026-03-01 09:00")
  assert_equal "no time information in \"1 March\"", assert_raises(ArgumentError) { Time.zone.parse("1 March") }
  assert_equal "argument out of range", assert_raises(ArgumentError) { Time.zone.local(2026, 2, 30) }
  assert_raises(ArgumentError) { Time.utc(2026).next_occurring(:someday) }
  Cybertrain::Clock.zone = Time.find_zone!("UTC")
end

test "an Array's objects keep their class" do
  assert CoreExtRegistry.held?
end

Cybertrain::Test.run!
