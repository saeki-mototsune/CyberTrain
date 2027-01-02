require "cybertrain/durations"
require "cybertrain/time_ext"

module Cybertrain
  # Calendar months, what `1.month` and `2.years` answer (docs/design.md
  # D287): a month has no fixed length, so it is moved on the calendar of
  # `Time.zone`, and 31 January plus a month is the end of February.
  # `1.month + 2.days` holds both.
  # @api public
  class CalendarSpan
    include Comparable

    # Rails' average lengths, for {#to_i}: a year of 365.2425 days and its
    # twelfth.
    SECONDS_IN_MONTH = 2_629_746

    # @return [Integer] the months, 12 for a year
    # @api public
    attr_reader :calendar_months

    # @return [Integer] what was added in seconds: `1.month + 2.days`
    # @api public
    attr_reader :extra_seconds

    def initialize(calendar_months, extra_seconds = 0)
      @calendar_months = calendar_months.to_i
      @extra_seconds = extra_seconds.to_i
    end

    # `1.month.ago`: the same day and time of the month before.
    # @param time [Time] `Time.current` when not given
    # @return [Time]
    # @api public
    def ago(time = Clock.now) = time.advance(months: -@calendar_months, seconds: -@extra_seconds)

    # @param time [Time]
    # @return [Time] {#ago}
    # @api public
    def before(time = Clock.now) = ago(time)

    # @param time [Time]
    # @return [Time] {#ago}
    # @api public
    def until(time = Clock.now) = ago(time)

    # `1.year.from_now`: the same day and time of the year after.
    # @param time [Time] `Time.current` when not given
    # @return [Time]
    # @api public
    def from_now(time = Clock.now) = time.advance(months: @calendar_months, seconds: @extra_seconds)

    # @param time [Time]
    # @return [Time] {#from_now}
    # @api public
    def since(time = Clock.now) = from_now(time)

    # @param time [Time]
    # @return [Time] {#from_now}
    # @api public
    def after(time = Clock.now) = from_now(time)

    # The date these months after `date`, or before it with `sign` -1. The
    # seconds count as whole days.
    # @api private
    def moved_date(date, sign) = (date >> (sign * @calendar_months)).next_day(sign * @extra_seconds.div(86_400))

    # The average length in seconds, as Rails': `1.month.to_i` is 2629746.
    # @return [Integer]
    # @api public
    def to_i = @calendar_months * SECONDS_IN_MONTH + @extra_seconds

    # @return [Float]
    # @api public
    def to_f = to_i.to_f

    # @return [String] the seconds, as Rails'
    # @api public
    def to_s = to_i.to_s

    # @param other [Integer, CalendarSpan] seconds, or months
    # @return [CalendarSpan]
    # @api public
    def +(other)
      case other
      when CalendarSpan
        CalendarSpan.new(@calendar_months + other.calendar_months, @extra_seconds + other.extra_seconds)
      else CalendarSpan.new(@calendar_months, @extra_seconds + other.to_i)
      end
    end

    # @param other [Integer, CalendarSpan]
    # @return [CalendarSpan]
    # @api public
    def -(other)
      case other
      when CalendarSpan
        CalendarSpan.new(@calendar_months - other.calendar_months, @extra_seconds - other.extra_seconds)
      else CalendarSpan.new(@calendar_months, @extra_seconds - other.to_i)
      end
    end

    # @param times [Integer]
    # @return [CalendarSpan]
    # @api public
    def *(times) = CalendarSpan.new(@calendar_months * times, @extra_seconds * times)

    # @return [CalendarSpan]
    # @api public
    def -@ = CalendarSpan.new(-@calendar_months, -@extra_seconds)

    # By the length in seconds: `1.month > 20.days`.
    # @param other [Integer, CalendarSpan]
    # @return [Integer, nil]
    # @api public
    def <=>(other)
      case other
      when CalendarSpan, Integer, Float then to_i <=> other.to_i
      end
    end

    # As Rails': "1 year and 2 months".
    # @return [String]
    # @api public
    def inspect
      sign = @calendar_months < 0 ? -1 : 1
      years = sign * (@calendar_months.abs / 12)
      months = sign * (@calendar_months.abs % 12)
      parts = Array.new(0) { "" }
      parts << "#{years} year#{"s" if years != 1}" if years != 0
      parts << "#{months} month#{"s" if months != 1}" if months != 0
      parts << "#{@extra_seconds} second#{"s" if @extra_seconds != 1}" if @extra_seconds != 0
      parts.empty? ? "0 months" : parts.join(" and ")
    end
  end
end

class Integer
  # This many calendar months: `3.months.ago`, `time + 1.month`.
  # @return [Cybertrain::CalendarSpan]
  # @api public
  def months = Cybertrain::CalendarSpan.new(self)

  # `1.month`.
  # @return [Cybertrain::CalendarSpan]
  # @api public
  def month = Cybertrain::CalendarSpan.new(self)

  # This many calendar years: `2.years.from_now`.
  # @return [Cybertrain::CalendarSpan]
  # @api public
  def years = Cybertrain::CalendarSpan.new(self * 12)

  # `1.year`.
  # @return [Cybertrain::CalendarSpan]
  # @api public
  def year = Cybertrain::CalendarSpan.new(self * 12)
end

class Time
  alias_method :plus_seconds__ct, :+
  alias_method :minus_seconds__ct, :-

  # @param other [Numeric, Cybertrain::CalendarSpan] seconds, or `1.month`
  # @return [Time]
  # @api public
  def +(other)
    return other.from_now(self) if other.is_a?(Cybertrain::CalendarSpan)

    plus_seconds__ct(other)
  end

  # @param other [Time, Numeric, Cybertrain::CalendarSpan]
  # @return [Time, Float] the seconds between two Times
  # @api public
  def -(other)
    return other.ago(self) if other.is_a?(Cybertrain::CalendarSpan)

    minus_seconds__ct(other)
  end
end

class Date
  alias_method :plus_days__ct, :+
  alias_method :minus_days__ct, :-

  # A Date moves by days, and `1.day` is 86400 seconds here: a number of
  # whole days in seconds counts as those days, so `date + 1.week` is the week
  # after. (`date + 86_400` in days would be 236 years.)
  # @api private
  def self.days_of(number)
    number.is_a?(Integer) && number != 0 && (number % 86_400) == 0 ? number.div(86_400) : number
  end

  # @param other [Integer, Cybertrain::CalendarSpan] days, `1.week` or `1.month`
  # @return [Date]
  # @api public
  def +(other)
    return other.moved_date(self, 1) if other.is_a?(Cybertrain::CalendarSpan)

    plus_days__ct(Date.days_of(other))
  end

  # @param other [Date, Integer, Cybertrain::CalendarSpan]
  # @return [Date, Rational] the days between two Dates
  # @api public
  def -(other)
    return other.moved_date(self, -1) if other.is_a?(Cybertrain::CalendarSpan)

    minus_days__ct(Date.days_of(other))
  end
end
