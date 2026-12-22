# Issue #449 spike, part 1: BigDecimal through the shapes a generated model
# has (docs/design.md D187): a nullable ivar, a plain attr_writer, a poly
# read_attribute and write_attribute, the dirty comparison, a poly Hash and
# JSON.generate, `case` against Numeric, and a BigDecimal#to_s reopened to
# plain notation as ActiveSupport's. A record, not a test.
#
# Run (2026-12-22, Spinel 2026.12.21.20494, from spikes/decimal/):
#   spinel $(spin flags) bigdecimal_model.rb -o /tmp/bigdecimal_model && /tmp/bigdecimal_model
#   ruby bigdecimal_model.rb   (CRuby 3.3.6 prints the same)
# Output, compiled:
#   new: nil changed false
#   loaded: 19.99 0.1999e2 BigDecimal changed false
#   same value, other text: changed false
#   changed true [0.1999e2, 0.999999999912345679e10]
#   case: Integer
#   case: Float
#   case: String
#   case: nil
#   case: Numeric
#   json: {"a":1,"b":"x","c":null,"price":"9999999999.12345679"}
#   poly to_s: 9999999999.12345679 interpolated 9999999999.12345679
#   small: 0.00000001 neg -0.5 int 5.0 zero 0.0
#   eql/hash: 1
#   sum: 0.3
#   to_s(3F): 1 234 567.891
#   a Float through the writer: 1.5 Float
require "bigdecimal"
require "json"

class BigDecimal
  alias to_s__package to_s
  def to_s(*args) = args.empty? ? to_s__package("F") : to_s__package(args[0])
  def inspect = to_s__package
end

module Units
  def self.or_nil(v)
    case v
    when Integer then BigDecimal(v.to_s + "e-2")
    else nil
    end
  end
end

class Shape
  attr_writer :price, :name

  def initialize
    @price = nil
    @name = ""
    @price__was = @price
  end

  def price = @price

  def load_row(row)
    @price = Units.or_nil(row["price"])
    @name = row["name"].to_s
    @price__was = @price
    nil
  end

  def read_attribute(name)
    case name
    when :price then @price
    when :name then @name
    end
  end

  def price_changed? = @price != @price__was
  def price_change = price_changed? ? [@price__was, @price] : nil
end

def kind(v)
  case v
  when Integer then "Integer"
  when Float then "Float"
  when String then "String"
  when Numeric then "Numeric"
  when nil then "nil"
  else "else"
  end
end

r = { "price" => 1999, "name" => "a" }
s = Shape.new
puts "new: #{s.price.inspect} changed #{s.price_changed?}"
s.load_row(r)
puts "loaded: #{s.price} #{s.price.inspect} #{s.price.class} changed #{s.price_changed?}"
s.price = BigDecimal("19.990")
puts "same value, other text: changed #{s.price_changed?}"
s.price = BigDecimal("9999999999.12345679")
puts "changed #{s.price_changed?} #{s.price_change.inspect}"
[1, 1.5, "x", nil, s.read_attribute(:price)].each { |v| puts "case: #{kind(v)}" }
h = { "a" => 1, "b" => "x", "c" => nil }
h["price"] = s.read_attribute(:price)
puts "json: #{JSON.generate(h)}"
v = s.read_attribute(:price)
puts "poly to_s: #{v.to_s} interpolated #{v}"
puts "small: #{BigDecimal("0.00000001")} neg #{BigDecimal("-0.5")} int #{BigDecimal("5")} zero #{BigDecimal("0")}"
puts "eql/hash: #{{ BigDecimal("1.0") => 1 }[BigDecimal("1")]}"
puts "sum: #{[BigDecimal("0.1"), BigDecimal("0.2")].sum(BigDecimal("0"))}"
puts "to_s(3F): #{BigDecimal("1234567.891").to_s("3F")}"
s.price = 1.5
puts "a Float through the writer: #{s.price} #{s.price.class}"
