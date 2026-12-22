require "cybertrain/number_helper"

module Cybertrain
  # The stored form of an `exact_decimal` column (docs/design.md D187): an
  # Integer count of the column's last decimal place (`19.99` at scale 2 is
  # 1999), so SQLite compares, sorts and sums it exactly. Values are read
  # by their decimal text and never pass through a Float, and nothing here
  # names BigDecimal: a program without such a column does not load the
  # bigdecimal package (cybertrain/exact_decimal.rb does).
  module DecimalUnits
    # The most digits a column may declare: every count is then below
    # 10**18, inside a 64-bit INTEGER.
    MAX_PRECISION = 18

    # 10**18, which no count reaches: a value past it is clamped to it for
    # a comparison and refused for a write.
    LIMIT = 1_000_000_000_000_000_000

    # The declared type of the column in SQLite. "INT" in it gives the
    # column INTEGER affinity; the rest keeps the precision and scale for
    # the schema dump.
    SQL_TYPE = "EXACT_DECIMAL_INT"

    # A number's digits, nil for nil and for a String (or a NaN or an
    # Infinity) that is not a number. A value that is no number at all (a
    # Time, true, an Array) raises ArgumentError.
    # @return [NumberHelper::Decimal, nil]
    def self.digits_of(v)
      text = ""
      case v
      when nil then return nil
      when Integer then text = v.to_s
      when Float then text = v.to_s
      when String then text = v.strip
      when true, false, Symbol, Time, Date, Array, Hash, Range
        raise ArgumentError, "an exact decimal takes a number, not #{v.inspect}"
      else text = v.to_s
      end
      NumberHelper.parse_text(text)
    end

    # `d` as a count of 10**-scale. What does not fit the scale is rounded
    # by `mode`: :half (away from zero on a tie), :floor or :ceil. Clamped
    # to LIMIT either side of zero.
    def self.units_of(d, scale, mode)
      digits = d.digits
      return 0 if digits.empty?

      keep = d.point + scale
      return d.negative ? -LIMIT : LIMIT if keep > MAX_PRECISION

      size = digits.length
      whole = keep <= 0 ? "" : digits[0, keep]
      whole += "0" * (keep - size) if keep > size
      n = whole.to_i
      # digits ends in a nonzero one, so any digit left over is a remainder.
      n += 1 if keep < size && round_up?(d, keep, mode)
      d.negative ? -n : n
    end

    # Whether the magnitude grows by one when the digits from `keep` on are
    # dropped.
    def self.round_up?(d, keep, mode)
      return d.negative if mode == :floor
      return !d.negative if mode == :ceil

      keep >= 0 && d.digits[keep] >= "5"
    end

    # Whether `d` has no digit past `scale` places.
    def self.fits?(d, scale)
      d.digits.length <= d.point + scale
    end

    # What a write stores: `v` rounded half away from zero to `scale`; nil
    # for nil, `""` and text that is not a number. The column's CHECK
    # refuses a count past its precision.
    # @raise [RangeError] past 18 digits
    def self.stored(v, scale)
      d = digits_of(v)
      return nil if d.nil?

      n = units_of(d, scale, :half)
      raise RangeError, "#{v} does not fit an exact decimal of scale #{scale}" if n == LIMIT || n == -LIMIT

      n
    end

    # What `column = ?` binds: the count of `v`, nil for nil, and LIMIT,
    # which no row holds, for a value no row can equal (more places than
    # the scale, too large, text that is not a number).
    def self.equal_bind(v, scale)
      return nil if v.nil?

      d = digits_of(v)
      return LIMIT if d.nil? || !fits?(d, scale)

      units_of(d, scale, :half)
    end

    # What a range condition binds, so that it keeps the rows the exact
    # value keeps: `:ceil` for `>= ?` and `< ?`, `:floor` for `<= ?`.
    # @raise [ArgumentError] for text that is not a number
    def self.range_bind(v, scale, mode)
      d = digits_of(v)
      raise ArgumentError, "an exact decimal takes a number, not #{v.inspect}" if d.nil?

      units_of(d, scale, mode)
    end

    # The count of an amount or a default, which must fit the scale.
    # @raise [ArgumentError] when it is not a number of at most `scale`
    #   places
    def self.exactly(v, scale, what)
      d = digits_of(v)
      if d.nil? || !fits?(d, scale)
        raise ArgumentError, "#{what} takes a number of at most #{scale} decimal places, not #{v.inspect}"
      end

      units_of(d, scale, :half)
    end

    # A count as decimal text without trailing zeros, as the attribute's
    # `to_s` writes it: 1999 at scale 2 is "19.99", 500 is "5.0".
    # @param units [Integer]
    # @param scale [Integer]
    # @return [String]
    def self.units_text(units, scale)
      n = units.to_i
      digits = (n < 0 ? -n : n).to_s
      digits = "0" * (scale + 1 - digits.length) + digits if digits.length <= scale
      cut = digits.length - scale
      fraction = NumberHelper.strip_trailing_zeros(digits[cut, scale])
      fraction = "0" if fraction.empty?
      "#{n < 0 ? "-" : ""}#{digits[0, cut]}.#{fraction}"
    end

    # A stored cell as {units_text}, `""` for NULL.
    def self.cell_text(cell, scale)
      case cell
      when nil then ""
      when Integer then units_text(cell, scale)
      else raise TypeError, bad_cell(cell)
      end
    end

    def self.bad_cell(cell)
      "an exact_decimal column holds #{cell.inspect}, not an Integer count of its last decimal place"
    end

    # -1, 0 or 1 for two numbers by their decimal text, nil when either is
    # not one: the validators compare a BigDecimal so.
    def self.compare_digits(a, b)
      x = digits_of(a)
      y = digits_of(b)
      return nil if x.nil? || y.nil?

      left = x.digits.empty? ? 0 : (x.negative ? -1 : 1)
      right = y.digits.empty? ? 0 : (y.negative ? -1 : 1)
      return left < right ? -1 : 1 if left != right
      return 0 if left == 0

      larger = magnitude_order(x, y)
      left < 0 ? -larger : larger
    end

    # The order of two nonzero magnitudes 0.<digits> * 10**point (digits
    # has no leading zero, so the point decides first).
    def self.magnitude_order(x, y)
      return x.point < y.point ? -1 : 1 if x.point != y.point
      return 0 if x.digits == y.digits

      x.digits < y.digits ? -1 : 1
    end

    # Whether `v` is a number that is neither an Integer nor a Float: a
    # BigDecimal, spelled without naming it.
    def self.other_number?(v)
      case v
      when nil, Integer, Float, String then false
      when Numeric then true
      else false
      end
    end

    # The CHECK of an exact_decimal column: NULL or an INTEGER of at most
    # `precision` digits. It keeps out what raw SQL or another program
    # would store as a value of another size (`19.99`), and an `x + ?` that
    # leaves the range.
    def self.check_sql(name, precision)
      limit = "9" * precision
      "CHECK (#{name} IS NULL OR (typeof(#{name}) = 'integer' AND #{name} BETWEEN -#{limit} AND #{limit}))"
    end

    # A declared default (decimal text, "19.99") as the count DDL writes.
    # @raise [ArgumentError] when it is not a plain number that fits
    def self.default_sql(name, default, precision, scale)
      text = default.strip
      return "NULL" if text.upcase == "NULL"

      n = exactly(text, scale, "default: of the exact_decimal column #{name}")
      if n.abs.to_s.length > precision
        raise ArgumentError, "default: #{text} of the exact_decimal column #{name} is past its precision #{precision}"
      end

      n.to_s
    end

    # default_sql's inverse, for the schema dump: "1999" -> "19.99", "0" -> "0".
    def self.default_text(stored, scale)
      return stored unless stored.match?(/\A-?[0-9]+\z/)

      units_text(stored.to_i, scale).delete_suffix(".0")
    end
  end
end
