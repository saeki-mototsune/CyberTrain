require "bigdecimal"
require "cybertrain/decimal_units"
require "cybertrain/relation"

# As ActiveSupport does: plain notation ("19.99") where the package writes
# "0.1999e2", so a template, a form field and an interpolated text show the
# number. A format argument is the package's own.
class BigDecimal
  alias to_s__package to_s

  def to_s(*args)
    args.empty? ? to_s__package("F") : to_s__package(args[0])
  end
end

module Cybertrain
  # What a model with an `exact_decimal` column loads (its gen/models file
  # requires this one): BigDecimal, the attribute's type, and the readers
  # that answer it. The stored form is {DecimalUnits}'; docs/design.md D187
  # is the contract.
  module ExactDecimal
    # `v` as the BigDecimal a column of `scale` places stores: an Integer,
    # a Float (its shortest text), a numeric String or a BigDecimal,
    # rounded half away from zero; nil for nil, `""` and text that is not a
    # number. A value past 18 digits is kept as it is, for the column's
    # range validation to refuse (storing it raises RangeError).
    # @example
    #   Cybertrain::ExactDecimal.cast("19.995", 2)  # => 20.0
    # @param v [Object]
    # @param scale [Integer]
    # @return [BigDecimal, nil]
    # @api public
    def self.cast(v, scale)
      d = DecimalUnits.digits_of(v)
      return nil if d.nil?

      n = DecimalUnits.units_of(d, scale, :half)
      return from_units(n, scale) if n > -DecimalUnits::LIMIT && n < DecimalUnits::LIMIT

      BigDecimal("#{d.negative ? "-" : ""}0.#{d.digits}e#{d.point}")
    end

    # A stored cell as a BigDecimal, nil for NULL.
    # @raise [TypeError] when the cell is not an Integer
    # @api private
    def self.load_cell(cell, scale)
      case cell
      when nil then nil
      when Integer then from_units(cell, scale)
      else raise TypeError, DecimalUnits.bad_cell(cell)
      end
    end

    # The value `units` stands for in a column of `scale` places: what a
    # row of `Connection#execute` holds, as a BigDecimal.
    # @example
    #   Cybertrain::ExactDecimal.from_units(1999, 2)  # => 19.99
    # @param units [Integer]
    # @param scale [Integer]
    # @return [BigDecimal]
    # @api public
    def self.from_units(units, scale)
      BigDecimal("#{units.to_i}e-#{scale}")
    end

    # The Integer a column of `scale` places stores for `v`, to bind in
    # your own SQL.
    # @example
    #   Cybertrain::ExactDecimal.to_units("19.99", 2)  # => 1999
    # @param v [Object]
    # @param scale [Integer]
    # @return [Integer]
    # @raise [ArgumentError] when `v` is not a number of at most `scale`
    #   places
    # @api public
    def self.to_units(v, scale)
      DecimalUnits.exactly(v, scale, "to_units")
    end

    # The exact readers of a Relation whose table has an `exact_decimal`
    # column; the generated Relation includes them. Each takes such a
    # column and raises ArgumentError for any other.
    module Readers
      # The exact sum of `column` (`SUM`), 0 when no row matches.
      # @example
      #   Invoice.where(paid: true).sum_decimal(:total)
      # @param column [Symbol, String]
      # @return [BigDecimal]
      # @raise [DB::Error] when the sum passes 64 bits
      # @api public
      def sum_decimal(column)
        scale = exact_scale!("sum_decimal", column)
        total = ExactDecimal.load_cell(aggregate_expr("SUM", Relation.own_column("sum_decimal", column)), scale)
        total.nil? ? ExactDecimal.from_units(0, scale) : total
      end

      # The smallest value of `column`, nil when there is none.
      # @param column [Symbol, String]
      # @return [BigDecimal, nil]
      # @api public
      def minimum_decimal(column)
        scale = exact_scale!("minimum_decimal", column)
        ExactDecimal.load_cell(aggregate_expr("MIN", Relation.own_column("minimum_decimal", column)), scale)
      end

      # The largest value of `column`, nil when there is none.
      # @param column [Symbol, String]
      # @return [BigDecimal, nil]
      # @api public
      def maximum_decimal(column)
        scale = exact_scale!("maximum_decimal", column)
        ExactDecimal.load_cell(aggregate_expr("MAX", Relation.own_column("maximum_decimal", column)), scale)
      end

      # {#sum_decimal} per value of `group`, keyed as {Relation#sum_int_by}.
      # @param group [Symbol, String]
      # @param column [Symbol, String]
      # @return [Hash{String => BigDecimal}]
      # @api public
      def sum_decimal_by(group, column)
        scale = exact_scale!("sum_decimal_by", column)
        found = grouped_exact("sum_decimal_by", "SUM", group, column)
        out = { "" => ExactDecimal.from_units(0, 0) }
        out.delete("")
        i = 0
        while i < found.size
          key = Cast.str(found[i]["k"])
          total = ExactDecimal.from_units(Cast.int(found[i]["n"]), scale)
          out[key] = out.key?(key) ? out[key] + total : total
          i += 1
        end
        out
      end

      # One `exact_decimal` column of the matching rows, in the relation's
      # order; nil for NULL.
      # @param column [Symbol, String]
      # @return [Array<BigDecimal, nil>]
      # @api public
      def pluck_decimal(column)
        scale = exact_scale!("pluck_decimal", column)
        found = pluck_rows("pluck_decimal", column)
        out = [ExactDecimal.load_cell(nil, 0)]
        out.clear
        i = 0
        while i < found.size
          out << ExactDecimal.load_cell(found[i]["v"], scale)
          i += 1
        end
        out
      end

      # pluck's cell of an exact_decimal column (Relation#exact_cell).
      def exact_cell(cell, scale) = ExactDecimal.load_cell(cell, scale)
    end

    # {Readers} on the model class, as RelationDelegation has the others.
    module Delegation
      def sum_decimal(...) = all.sum_decimal(...)
      def minimum_decimal(...) = all.minimum_decimal(...)
      def maximum_decimal(...) = all.maximum_decimal(...)
      def sum_decimal_by(...) = all.sum_decimal_by(...)
      def pluck_decimal(...) = all.pluck_decimal(...)
    end
  end
end
