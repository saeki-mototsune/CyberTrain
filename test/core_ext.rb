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

test "an Array's objects keep their class" do
  assert CoreExtRegistry.held?
end

Cybertrain::Test.run!
