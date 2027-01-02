require "cybertrain/core_ext"
require_relative "fixtures/inquiry_app/gen/inquiry"

# The answers of Active Support 8.1 (docs/design.md D285):
# script/compare-core-ext runs this file with Active Support in the place of
# the lines above and writes the snapshot, so what a compiled program prints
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

# --- strings, numbers and hashes (D286) ---

texts = ["post", "posts", "person", "PostsController", "HTMLTidy", "admin/blog_posts", "Admin::BlogPost", "author_id",
         "published_at", "_id", "x-men: the_last stand", "ann's (big) day", "it’s o'clock", "Crème Brûlée!", "  a  b ",
         "日本語 タイトル", "Ærøskøbing", "money", "employee_salary", "ÉTÉ à Paris", "", "a", "-a--b-", "foo_BAR"]
texts.each do |text|
  say("inflections of #{text.inspect}",
      [text.pluralize, text.singularize, text.camelize, text.underscore, text.dasherize, text.demodulize,
       text.deconstantize, text.tableize, text.classify])
  say("texts of #{text.inspect}",
      [text.humanize, text.humanize(capitalize: false), text.humanize(keep_id_suffix: true), text.titleize,
       text.titleize(keep_id_suffix: true), text.upcase_first, text.downcase_first])
  say("parameterize #{text.inspect}",
      [text.parameterize, text.parameterize(separator: "_"), text.parameterize(preserve_case: true),
       text.parameterize(separator: "")])
end
say("pluralize with a count", [1, 2, 0].map { |n| "post".pluralize(n) })
say("camelize(:lower)", %w[blog_post BlogPost html].map { |t| t.camelize(:lower) })
say("camelcase, titlecase", ["blog_post".camelcase, "blog_post".titlecase])
raised("camelize(:middle)") { "a".camelize(:middle) }
say("ordinalize", [0, 1, 2, 3, 4, 11, 12, 13, 21, 22, 101, 111, 112, -1].map { |n| n.ordinalize })
say("ordinal", [1, 12].map { |n| n.ordinal })

say("squish", [" a \n\t b\u3000c ".squish, "".squish, "\u3000".squish])
long = "Once upon a time in a world far far away"
say("truncate", [long.truncate(27), long.truncate(27, separator: " "), long.truncate(27, omission: "… (more)"),
                 long.truncate(100), long.truncate(3), long.truncate(2), "料金表です".truncate(4, omission: "…"),
                 long.truncate(20, separator: /\s/), long.truncate(6, separator: "zz")])
say("truncate_words", [long.truncate_words(4), long.truncate_words(4, omission: "…"), long.truncate_words(50),
                       "a<br>b<br>c".truncate_words(2, separator: "<br>"), "a  b\nc".truncate_words(2)])
say("truncate_bytes", ["料金表です".truncate_bytes(10), "料金表".truncate_bytes(9), "abcdef".truncate_bytes(5),
                       "abcdef".truncate_bytes(4, omission: nil), "a👨‍👩‍👧b".truncate_bytes(12, omission: ""),
                       "ae\u0301x".truncate_bytes(2, omission: ""), "abcd".truncate_bytes(3)])
raised("truncate_bytes too small") { "a long title".truncate_bytes(2) }
say("starts_with?, ends_with?", ["cat".starts_with?("c"), "cat".starts_with?("x", "ca"), "cat".ends_with?("c", "x")])
say("strip_heredoc", "    a\n      b\n\n    c\n".strip_heredoc)

say("bytes", [1.byte, 2.bytes, 1.kilobyte, 2.kilobytes, 1.megabyte, 5.megabytes, 1.gigabyte, 3.gigabytes, 1.terabyte,
              2.terabytes, 1.petabyte, 1.5.kilobytes, 0.5.megabytes])
say("numbers to_fs", [1_234_567.to_fs(:delimited), 1_234_567.to_fs(:human), 1_234_567.to_fs(:human_size), 5.to_fs,
                      1234.5.to_fs(:currency), 12.5.to_fs(:percentage), 1.23456.to_fs(:rounded)])

at = Time.utc(2026, 11, 4, 12, 30, 5)
%i[db number time short long long_ordinal rfc822 rfc2822 iso8601 nothing].each do |format|
  say("Time to_fs(#{format.inspect})", [at.to_fs(format), at.to_formatted_s(format)])
end
%i[db number short long long_ordinal rfc822 rfc2822 iso8601 nothing].each do |format|
  say("Date to_fs(#{format.inspect})", Date.new(2026, 11, 2).to_fs(format))
end
Time::DATE_FORMATS[:day_and_time] = "%d.%m. %H:%M"
say("a format of the application's", at.to_fs(:day_and_time))

say("to_sentence", [[], ["a"], %w[a b], %w[a b c], [1, 2, 3, 4]].map { |list| list.to_sentence })
say("to_sentence with connectors",
    [%w[a b c].to_sentence(words_connector: " / ", last_word_connector: " or "), %w[a b].to_sentence(two_words_connector: "-")])

options = { "a" => 1, :b => { "c" => [{ "d" => 2 }] } }
say("symbolize_keys", [options.symbolize_keys.keys, options.symbolize_keys[:a]])
say("stringify_keys", options.stringify_keys.keys)
say("deep_symbolize_keys", [options.deep_symbolize_keys[:b][:c][0][:d], options.deep_symbolize_keys.keys])
say("deep_stringify_keys", [options.deep_stringify_keys["b"]["c"][0]["d"], options.deep_stringify_keys.keys])
say("deep_transform_keys", options.deep_transform_keys { |key| key.to_s.upcase }["B"]["C"][0]["D"])
say("deep_transform_values", { a: { b: 1 }, c: [2] }.deep_transform_values { |value| value.to_s }[:a][:b])
say("reverse_merge", { a: 1 }.reverse_merge({ a: 2, b: 3 }))
say("with_defaults", { a: 1 }.with_defaults(a: 2, b: 3))
filled = { a: 1 }
filled.reverse_merge!({ a: 2, b: 3 })
say("reverse_merge!", filled)
merged = { a: 1, b: { c: 2, d: 3 } }.deep_merge({ b: { d: 4, e: 5 }, f: 6 })
say("deep_merge", [merged[:a], merged[:b].to_a, merged[:f]])
summed = { a: 1, b: { c: 2 } }.deep_merge({ a: 10, b: { c: 20 } }) { |_key, mine, theirs| mine + theirs }
say("deep_merge with a block", [summed[:a], summed[:b].to_a])
merged = { a: 1, b: { c: 2 } }
merged.deep_merge!({ b: { c: "3" }, d: "4" })
say("deep_merge!", [merged[:a], merged[:b].to_a, merged[:d]])
# One call for Hashes with keys and values of several classes: a compiled Hash
# keeps the classes it was written with, and so does a copy of it.
[{ "a" => 1 }, { b: 1 }, { "c" => "x" }, { d: "s" }].each do |hash|
  say("a Hash of any class", [hash.symbolize_keys.to_a, hash.stringify_keys.to_a, hash.deep_symbolize_keys.to_a,
                              hash.deep_stringify_keys.to_a, hash.deep_merge({ "k" => "v", b: 2.5 }).to_a,
                              hash.reverse_merge({ "k" => "v", b: 2.5 }).to_a, hash.with_defaults(z: nil).to_a])
end
raised("assert_valid_keys") { { name: "a", age: 1 }.assert_valid_keys(:name, :years) }

say("to_query", [{ q: "a b&c", page: 2 }.to_query, { ids: [1, 2], user: { name: "é", tags: [] } }.to_query,
                 { a: nil, b: true }.to_query, { b: 1, a: 2 }.to_query("f"), 5.to_query("page"), [1, 2].to_query("ids")])

nested = { a: [1, { b: "x" }], c: "y" }
copy = nested.deep_dup
copy[:a][1][:b] << "z"
copy[:c] << "z"
say("deep_dup", [nested[:a][1][:b], nested[:c], copy[:a][1][:b], copy[:c], 1.deep_dup, nil.deep_dup, [[1]].deep_dup])
say("in_groups", [(1..10).to_a.in_groups(3), (1..10).to_a.in_groups(3, false), (1..7).to_a.in_groups(3, 0), [1].in_groups(2),
                  (1..4).to_a.in_groups(2)])

role = "admin".inquiry
say("inquiry", [role.admin?, role.editor?, role == "admin", role.size, "#{role}!", role.empty?, "".inquiry.empty?])
