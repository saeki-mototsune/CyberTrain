require "cybertrain/core_ext/object"

# What an Array, a Range, a Set and every other Enumerable answers. A
# relation has its own (cybertrain/relation/records.rb).
module Enumerable
  # Raised by {#sole} for a list that has not exactly one item.
  class SoleItemExpectedError < StandardError; end

  # @return [Boolean] `!include?(item)`
  # @api public
  def exclude?(item) = !include?(item)

  # Whether there is more than one item, or more than one the block is true
  # for.
  # @return [Boolean]
  # @api public
  def many?(&block) = block ? count(&block) > 1 : count > 1

  # A Hash of the items by what the block answers; the last item wins a key
  # that comes twice: `posts.index_by(&:id)`.
  # @return [Hash]
  # @api public
  def index_by
    return to_enum(:index_by) unless block_given?

    found = {}
    each { |item| found[yield(item)] = item }
    found
  end

  # A Hash with the items as its keys, and as values what the block answers
  # or `default`.
  # @return [Hash]
  # @api public
  def index_with(default = nil, &block)
    found = {}
    if block
      each { |item| found[item] = block.call(item) }
    else
      each { |item| found[item] = default }
    end
    found
  end

  # The items that are not blank.
  # @return [Array]
  # @api public
  def compact_blank = reject { |item| item.blank? }

  # {#compact_blank} in place, for an Array.
  # @return [self]
  # @api public
  def compact_blank!
    # Named through `case`: Spinel refuses `reject!` on the module's own self.
    list = self
    case list
    when Array then list.reject! { |item| item.blank? }
    end
    self
  end

  # The items without the ones given: `ids.without(1, 2)`.
  # @return [Array]
  # @api public
  def without(*items) = excluding(*items)

  # The items without the ones given, or without those of an Array given.
  # @return [Array]
  # @api public
  def excluding(*items)
    left_out = items.flatten(1)
    reject { |item| left_out.include?(item) }
  end

  # What each item has under the key, for a list of Hashes, Arrays or
  # records; under several keys an Array of them for each item.
  # @example
  #   [{ id: 1, name: "Ann" }, { id: 2, name: "Bo" }].pluck(:name)  # => ["Ann", "Bo"]
  # @return [Array]
  # @api public
  def pluck(*keys)
    return map { |item| keys.map { |key| item[key] } } if keys.size > 1

    only = keys[0]
    map { |item| item[only] }
  end

  # The items and the ones given after them.
  # @return [Array]
  # @api public
  def including(*items) = to_a + items.flatten(1)

  # The one item there is.
  # @return [Object]
  # @raise [Enumerable::SoleItemExpectedError] when there is none or more than one
  # @api public
  def sole
    items = first(2)
    raise SoleItemExpectedError, "no item found" if items.empty?
    raise SoleItemExpectedError, "multiple items found" if items.size > 1

    items[0]
  end

  # The items in rows of `number`, the last one filled up with `fill_with`,
  # or left short when that is false.
  # @return [Array<Array>]
  # @raise [ArgumentError] when `number` is not positive
  # @api public
  def in_groups_of(number, fill_with = nil)
    raise ArgumentError, "Group size must be a positive integer, was #{number.inspect}" if number.to_i <= 0

    rows = each_slice(number).map do |slice|
      row = slice.dup
      row << fill_with while fill_with != false && row.size < number
      row
    end
    return rows unless block_given?

    rows.each { |row| yield row }
  end

  # The items in `number` rows of about the same size, the shorter ones
  # filled up with `fill_with`, or left short when that is false.
  # @return [Array<Array>]
  # @api public
  def in_groups(number, fill_with = nil)
    items = to_a
    least = items.size / number
    longer = items.size % number
    rows = []
    start = 0
    number.times do |index|
      size = least + (index < longer ? 1 : 0)
      row = items[start, size] || []
      row << fill_with if fill_with != false && longer > 0 && size == least
      rows << row
      start += size
    end
    return rows unless block_given?

    rows.each { |row| yield row }
  end

  # @return [Object, nil] the second item
  # @api public
  def second = first(2)[1]

  # @return [Object, nil] the third item
  # @api public
  def third = first(3)[2]

  # @return [Object, nil] the fourth item
  # @api public
  def fourth = first(4)[3]

  # @return [Object, nil] the fifth item
  # @api public
  def fifth = first(5)[4]

  # @return [Object, nil] the item before the last
  # @api public
  def second_to_last = to_a[-2]

  # @return [Object, nil] the item two before the last
  # @api public
  def third_to_last = to_a[-3]
end

class Hash
  # The pairs but for those of the keys given, `except` by another name.
  # @return [Hash]
  # @api public
  def without(*keys) = excluding(*keys)

  # {#without}.
  # @return [Hash]
  # @api public
  def excluding(*keys)
    left_out = keys.flatten(1)
    reject { |key, _value| left_out.include?(key) }
  end

  # The pairs whose value is not blank.
  # @return [Hash]
  # @api public
  def compact_blank = reject { |_key, value| value.blank? }

  # {#compact_blank} in place.
  # @return [self]
  # @api public
  def compact_blank! = delete_if { |_key, value| value.blank? }
end
