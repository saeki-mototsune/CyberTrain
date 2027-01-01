require "cybertrain/core_ext"

# The answers of Active Support 8.1 (docs/design.md D285):
# script/compare-core-ext runs this file with Active Support in the place of
# the line above and writes the snapshot, so what a compiled program prints
# is compared with Rails itself. Add a line for each method that joins
# cybertrain/core_ext.

# A Hash as its pairs: how Ruby inspects one depends on its version.
def shown(value)
  case value
  when Hash then "Hash #{value.to_a.inspect}"
  else value.inspect
  end
end

def say(label, value)
  puts "#{label}: #{shown(value)}"
end

def raised(label)
  yield
  puts "#{label}: nothing raised"
rescue ArgumentError => e
  puts "#{label}: ArgumentError #{e.message}"
rescue TypeError => e
  puts "#{label}: TypeError #{e.message}"
rescue Enumerable::SoleItemExpectedError => e
  puts "#{label}: SoleItemExpectedError #{e.message}"
end

class Shelf
  attr_reader :books

  def initialize(books)
    @books = books
  end

  def empty? = @books.empty?
end

class Plain
end

[nil, true, false, 0, 1.5, "", " ", "\u3000", "\u00a0\t", "\u200b", "a", " a", "\u3000a", :a, :"", [], [nil], {}, { a: 1 },
 1..2].each do |value|
  say("blank? #{shown(value)}", value.blank?)
  say("present? #{shown(value)}", value.present?)
  say("presence #{shown(value)}", value.presence)
end
say("an object with empty?", [Shelf.new([]).blank?, Shelf.new([1]).blank?, Plain.new.blank?])

say("in?", [1.in?([1, 2]), 3.in?([1, 2]), "a".in?("cat"), :a.in?({ a: 1 }), 2.in?(1..3), nil.in?([nil]), 1.5.in?(1..2)])
say("presence_in", ["a".presence_in(%w[a b]), "c".presence_in(%w[a b]), nil.presence_in([1])])
raised("in? nil") { 1.in?(nil) }
raised("in? a number") { 1.in?(2) }

numbers = [3, 1, 2]
words = ["bb", "a", "ccc", "dd"]
say("exclude?", [numbers.exclude?(1), numbers.exclude?(9), "cat".exclude?("a"), (1..3).exclude?(9)])
say("many?", [numbers.many?, [1].many?, [].many?, numbers.many? { |n| n > 1 }, numbers.many? { |n| n > 2 }, (1..2).many?])
say("index_by", words.index_by { |word| word.size })
say("index_by &", words.index_by(&:size))
say("index_with", words.index_with { |word| word.size })
say("index_with a value", words.index_with(0))
say("compact_blank", [nil, 1, "", "x", " ", false, [], 0].compact_blank)
say("compact_blank of a Hash", { a: 1, b: nil, c: "", d: "x" }.compact_blank)
list = ["", "a", " "]
say("compact_blank!", list.compact_blank!)
say("compact_blank! in place", list)
say("compact_blank! without a blank", ["a"].compact_blank!)
hash = { a: "", b: 1 }
say("compact_blank! of a Hash", hash.compact_blank!)
say("compact_blank! of a Hash in place", hash)
say("without", [numbers.without(1), numbers.without(1, 2), numbers.excluding([1, 2])])
say("including", [numbers.including(4), numbers.including(4, 5), numbers.including([4, 5])])
say("sole", ["a"].sole)
raised("sole of none") { [].sole }
raised("sole of two") { [1, 2].sole }
say("second and on", [numbers.second, numbers.third, numbers.fourth, (1..5).to_a.fifth])
say("from the end", [numbers.second_to_last, numbers.third_to_last, [1].second_to_last, [1, 2].third_to_last])
say("in_groups_of", [numbers.in_groups_of(2), numbers.in_groups_of(2, 0), numbers.in_groups_of(2, false)])
say("in_groups_of, even", [numbers.in_groups_of(3), [].in_groups_of(3)])
numbers.in_groups_of(2, 9) { |group| say("in_groups_of a block", group) }
raised("in_groups_of zero") { numbers.in_groups_of(0) }

say("try on nil", [nil.try(:name), nil.try(:name, 1), nil.try { |value| value.to_s }, nil.try!(:name)])
say("try with a block", 2.try { |value| value + 1 })
