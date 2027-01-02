require "date"
require "cybertrain/calendar_span"
require "cybertrain/strftime"

# What a Time, a Date and `Time.zone` answer as Active Support's do
# (docs/design.md D287), beyond cybertrain/time_ext. As there, the days,
# weeks and months are those of `Time.zone`, or of `zone:`, and every Time is
# a UTC instant.
module Cybertrain
  module Calendar
    WEEKDAYS = %i[sunday monday tuesday wednesday thursday friday saturday].freeze

    # The date of an instant in `zone`.
    # @api private
    def self.date_in(zone, epoch)
      wall = Calendar.wall(zone, epoch)
      Date.new(wall[0], wall[1], wall[2])
    end

    # The start of the `size` seconds (an hour, a minute) of the zone's clock
    # that an instant is in.
    # @api private
    def self.clock_start(zone, epoch, size) = epoch - zone.utc_to_local(epoch) % size

    # The instant of a wall time in `zone`.
    # @api private
    def self.instant(zone, year, month, day, hour, minute, second, usec)
      unless month.between?(1, 12) && day.between?(1, TimeZone.days_in_month(year, month)) && hour.between?(0, 23) &&
             minute.between?(0, 59) && second.between?(0, 59)
        raise ArgumentError, "argument out of range"
      end

      Time.at(zone.local_to_utc(TimeZone.civil_to_epoch(year, month, day, hour, minute, second)), usec).utc
    end

    # The days from `from` to the next `day`, 1 to 7; a weekday is its number.
    # @api private
    def self.days_until(from, day)
      to = WEEKDAYS.index(day.to_s.to_sym)
      raise ArgumentError, "#{day.inspect} is no day of the week" if to.nil?

      found = (to - from) % 7
      found == 0 ? 7 : found
    end
  end
end

class Time
  # `self > other`
  # @return [Boolean]
  # @api public
  def after?(other) = self > other

  # `self < other`
  # @return [Boolean]
  # @api public
  def before?(other) = self < other

  # Whether it is before `Time.current`.
  # @return [Boolean]
  # @api public
  def past? = self < Cybertrain::Clock.now

  # Whether it is after `Time.current`.
  # @return [Boolean]
  # @api public
  def future? = self > Cybertrain::Clock.now

  # Whether it is on `Date.current`, the day of `Time.zone`.
  # @return [Boolean]
  # @api public
  def today? = Cybertrain::Calendar.date_in(Time.zone, to_i) == Date.current

  # Whether it is on the day before `Date.current`.
  # @return [Boolean]
  # @api public
  def yesterday? = Cybertrain::Calendar.date_in(Time.zone, to_i) == Date.current.prev_day

  # Whether it is on the day after `Date.current`.
  # @return [Boolean]
  # @api public
  def tomorrow? = Cybertrain::Calendar.date_in(Time.zone, to_i) == Date.current.next_day

  # `time.since(5.minutes)`, `time.since(1.month)`.
  # @return [Time]
  # @api public
  def since(seconds) = self + seconds

  # {#since}
  # @return [Time]
  # @api public
  def in(seconds) = self + seconds

  # `time.ago(5.minutes)`, `time.ago(1.month)`.
  # @return [Time]
  # @api public
  def ago(seconds) = self - seconds

  # @return [Time]
  # @api public
  def days_ago(n) = advance(days: -n)

  # @return [Time]
  # @api public
  def days_since(n) = advance(days: n)

  # @return [Time]
  # @api public
  def weeks_ago(n) = advance(weeks: -n)

  # @return [Time]
  # @api public
  def weeks_since(n) = advance(weeks: n)

  # @return [Time]
  # @api public
  def next_day(n = 1) = advance(days: n)

  # @return [Time]
  # @api public
  def prev_day(n = 1) = advance(days: -n)

  # @return [Time]
  # @api public
  def next_month(n = 1) = advance(months: n)

  # @return [Time]
  # @api public
  def prev_month(n = 1) = advance(months: -n)

  # {#prev_month}
  # @return [Time]
  # @api public
  def last_month = advance(months: -1)

  # @return [Time]
  # @api public
  def next_year(n = 1) = advance(years: n)

  # @return [Time]
  # @api public
  def prev_year(n = 1) = advance(years: -n)

  # {#prev_year}
  # @return [Time]
  # @api public
  def last_year = advance(years: -1)

  # The start of the hour on the zone's clock.
  # @param zone [Cybertrain::TimeZone, String]
  # @return [Time]
  # @api public
  def beginning_of_hour(zone: Time.zone)
    Time.at(Cybertrain::Calendar.clock_start(Cybertrain::ZonedTime.zone_from(zone), to_i, 3600)).utc
  end

  # @param zone [Cybertrain::TimeZone, String]
  # @return [Time] the last instant of the hour
  # @api public
  def end_of_hour(zone: Time.zone) = Time.at(beginning_of_hour(zone: zone).to_i + 3599, 999_999).utc

  # @return [Time]
  # @api public
  def beginning_of_minute = Time.at(to_i - to_i % 60).utc

  # @return [Time] the last instant of the minute
  # @api public
  def end_of_minute = Time.at(to_i - to_i % 60 + 59, 999_999).utc

  # The first instant of January, April, July or October.
  # @param zone [Cybertrain::TimeZone, String]
  # @return [Time]
  # @api public
  def beginning_of_quarter(zone: Time.zone)
    at = Cybertrain::ZonedTime.zone_from(zone)
    wall = Cybertrain::Calendar.wall(at, to_i)
    Cybertrain::Calendar.start_of(at, wall[0], (wall[1] - 1).div(3) * 3 + 1, 1)
  end

  # @param zone [Cybertrain::TimeZone, String]
  # @return [Time] the last instant of the quarter
  # @api public
  def end_of_quarter(zone: Time.zone)
    at = Cybertrain::ZonedTime.zone_from(zone)
    wall = Cybertrain::Calendar.wall(at, to_i)
    Cybertrain::Calendar.end_before(at, wall[0], (wall[1] - 1).div(3) * 3 + 4, 1)
  end

  # @return [Time] {#beginning_of_day}
  # @api public
  def midnight = beginning_of_day

  # @return [Time] 12:00 of the day in `Time.zone`
  # @api public
  def noon = change(hour: 12)

  # @return [Time] {#beginning_of_day}
  # @api public
  def at_beginning_of_day = beginning_of_day

  # @return [Time] {#end_of_day}
  # @api public
  def at_end_of_day = end_of_day

  # @return [Time] {#beginning_of_week}
  # @api public
  def at_beginning_of_week = beginning_of_week

  # @return [Time] {#end_of_week}
  # @api public
  def at_end_of_week = end_of_week

  # @return [Time] {#beginning_of_month}
  # @api public
  def at_beginning_of_month = beginning_of_month

  # @return [Time] {#end_of_month}
  # @api public
  def at_end_of_month = end_of_month

  # @return [Time] {#beginning_of_quarter}
  # @api public
  def at_beginning_of_quarter = beginning_of_quarter

  # @return [Time] {#end_of_quarter}
  # @api public
  def at_end_of_quarter = end_of_quarter

  # @return [Time] {#beginning_of_year}
  # @api public
  def at_beginning_of_year = beginning_of_year

  # @return [Time] {#end_of_year}
  # @api public
  def at_end_of_year = end_of_year

  # @return [Time] {#beginning_of_hour}
  # @api public
  def at_beginning_of_hour = beginning_of_hour

  # @return [Time] {#end_of_hour}
  # @api public
  def at_end_of_hour = end_of_hour

  # @return [Time] {#beginning_of_minute}
  # @api public
  def at_beginning_of_minute = beginning_of_minute

  # @return [Time] {#end_of_minute}
  # @api public
  def at_end_of_minute = end_of_minute

  # The whole day in the zone, for a condition:
  # `Post.where(created_at: Time.current.all_day)`.
  # @param zone [Cybertrain::TimeZone, String]
  # @return [Range<Time>]
  # @api public
  def all_day(zone: Time.zone) = beginning_of_day(zone: zone)..end_of_day(zone: zone)

  # @param zone [Cybertrain::TimeZone, String]
  # @return [Range<Time>] Monday to Sunday
  # @api public
  def all_week(zone: Time.zone) = beginning_of_week(zone: zone)..end_of_week(zone: zone)

  # @param zone [Cybertrain::TimeZone, String]
  # @return [Range<Time>]
  # @api public
  def all_month(zone: Time.zone) = beginning_of_month(zone: zone)..end_of_month(zone: zone)

  # @param zone [Cybertrain::TimeZone, String]
  # @return [Range<Time>]
  # @api public
  def all_quarter(zone: Time.zone) = beginning_of_quarter(zone: zone)..end_of_quarter(zone: zone)

  # @param zone [Cybertrain::TimeZone, String]
  # @return [Range<Time>]
  # @api public
  def all_year(zone: Time.zone) = beginning_of_year(zone: zone)..end_of_year(zone: zone)

  # Midnight of a day of the next week, Monday when none is given.
  # @param day [Symbol]
  # @return [Time]
  # @api public
  def next_week(day = :monday)
    advance(weeks: 1).beginning_of_week.advance(days: Cybertrain::Calendar.days_until(0, day) - 1)
  end

  # Midnight of a day of the week before, Monday when none is given.
  # @param day [Symbol]
  # @return [Time]
  # @api public
  def prev_week(day = :monday)
    advance(weeks: -1).beginning_of_week.advance(days: Cybertrain::Calendar.days_until(0, day) - 1)
  end

  # @param day [Symbol]
  # @return [Time] {#prev_week}
  # @api public
  def last_week(day = :monday) = prev_week(day)

  # The next such day at the same time: `next_occurring(:friday)`.
  # @param day [Symbol]
  # @return [Time]
  # @api public
  def next_occurring(day)
    advance(days: Cybertrain::Calendar.days_until(Cybertrain::Calendar.date_in(Time.zone, to_i).wday, day))
  end

  # The last such day at the same time.
  # @param day [Symbol]
  # @return [Time]
  # @api public
  def prev_occurring(day)
    ahead = Cybertrain::Calendar.days_until(Cybertrain::Calendar.date_in(Time.zone, to_i).wday, day)
    advance(days: ahead == 7 ? -7 : ahead - 7)
  end

  # The Time with these parts of its date or its time of day replaced, in
  # `zone`. An hour given sets the minutes and the seconds to 0, minutes
  # the seconds.
  # @example
  #   Time.current.change(hour: 9)   # => 9:00 today in Time.zone
  # @return [Time]
  # @raise [ArgumentError] for a part that no calendar has
  # @api public
  def change(year: nil, month: nil, day: nil, hour: nil, min: nil, sec: nil, usec: nil, zone: Time.zone)
    at = Cybertrain::ZonedTime.zone_from(zone)
    wall = Cybertrain::Calendar.wall(at, to_i)
    minute = min || (hour.nil? ? wall[4] : 0)
    second = sec || (hour.nil? && min.nil? ? wall[5] : 0)
    micro = usec || (hour.nil? && min.nil? && sec.nil? ? self.usec : 0)
    Cybertrain::Calendar.instant(at, year || wall[0], month || wall[1], day || wall[2], hour || wall[3], minute, second,
                                 micro)
  end

  # The time of day in `Time.zone` as seconds: 43200.0 at noon, also on a
  # day that summer time begins.
  # @return [Float]
  # @api public
  def seconds_since_midnight = Time.zone.utc_to_local(to_i) % 86_400 + usec / 1_000_000.0
end

class Date
  # @return [Date] the day after {Date.current}
  # @api public
  def self.tomorrow = Date.current.next_day

  # @return [Date] the day before {Date.current}
  # @api public
  def self.yesterday = Date.current.prev_day

  # @return [Boolean]
  # @api public
  def after?(other) = self > other

  # @return [Boolean]
  # @api public
  def before?(other) = self < other

  # Whether it is before {Date.current}.
  # @return [Boolean]
  # @api public
  def past? = self < Date.current

  # Whether it is after {Date.current}.
  # @return [Boolean]
  # @api public
  def future? = self > Date.current

  # @return [Boolean]
  # @api public
  def today? = self == Date.current

  # @return [Boolean]
  # @api public
  def yesterday? = self == Date.current.prev_day

  # @return [Boolean]
  # @api public
  def tomorrow? = self == Date.current.next_day

  # @return [Date]
  # @api public
  def yesterday = prev_day

  # @return [Date]
  # @api public
  def tomorrow = next_day

  # @return [Date]
  # @api public
  def days_ago(n) = next_day(-n)

  # @return [Date]
  # @api public
  def days_since(n) = next_day(n)

  # @return [Date]
  # @api public
  def weeks_ago(n) = next_day(-n * 7)

  # @return [Date]
  # @api public
  def weeks_since(n) = next_day(n * 7)

  # @return [Date]
  # @api public
  def months_ago(n) = self >> -n

  # @return [Date]
  # @api public
  def months_since(n) = self >> n

  # @return [Date]
  # @api public
  def years_ago(n) = self >> (-n * 12)

  # @return [Date]
  # @api public
  def years_since(n) = self >> (n * 12)

  # @return [Date]
  # @api public
  def last_month = self >> -1

  # @return [Date]
  # @api public
  def last_year = self >> -12

  # Monday of the week.
  # @return [Date]
  # @api public
  def beginning_of_week = prev_day((wday - 1) % 7)

  # Sunday of the week.
  # @return [Date]
  # @api public
  def end_of_week = next_day((7 - wday) % 7)

  # @return [Date]
  # @api public
  def beginning_of_month = Date.new(year, month, 1)

  # @return [Date]
  # @api public
  def end_of_month = Date.new(year, month, -1)

  # @return [Date]
  # @api public
  def beginning_of_quarter = Date.new(year, (month - 1).div(3) * 3 + 1, 1)

  # @return [Date]
  # @api public
  def end_of_quarter = Date.new(year, (month - 1).div(3) * 3 + 3, -1)

  # @return [Date]
  # @api public
  def beginning_of_year = Date.new(year, 1, 1)

  # @return [Date]
  # @api public
  def end_of_year = Date.new(year, 12, 31)

  # @return [Date]
  # @api public
  def at_beginning_of_week = beginning_of_week

  # @return [Date]
  # @api public
  def at_end_of_week = end_of_week

  # @return [Range<Date>]
  # @api public
  def all_week = beginning_of_week..end_of_week

  # @return [Date]
  # @api public
  def at_beginning_of_month = beginning_of_month

  # @return [Date]
  # @api public
  def at_end_of_month = end_of_month

  # @return [Range<Date>]
  # @api public
  def all_month = beginning_of_month..end_of_month

  # @return [Date]
  # @api public
  def at_beginning_of_quarter = beginning_of_quarter

  # @return [Date]
  # @api public
  def at_end_of_quarter = end_of_quarter

  # @return [Range<Date>]
  # @api public
  def all_quarter = beginning_of_quarter..end_of_quarter

  # @return [Date]
  # @api public
  def at_beginning_of_year = beginning_of_year

  # @return [Date]
  # @api public
  def at_end_of_year = end_of_year

  # @return [Range<Date>]
  # @api public
  def all_year = beginning_of_year..end_of_year

  # Midnight of the day in `Time.zone`, a UTC Time.
  # @return [Time]
  # @api public
  def beginning_of_day = Cybertrain::Calendar.start_of(Time.zone, year, month, day)

  # @return [Time]
  # @api public
  def midnight = beginning_of_day

  # The last instant of the day in `Time.zone`.
  # @return [Time]
  # @api public
  def end_of_day = Cybertrain::Calendar.end_before(Time.zone, year, month, day + 1)

  # The instants of the day in `Time.zone`, for a condition on a datetime.
  # @return [Range<Time>]
  # @api public
  def all_day = beginning_of_day..end_of_day

  # Midnight of the day in `zone`, as its wall time.
  # @param zone [Cybertrain::TimeZone, String]
  # @return [Cybertrain::ZonedTime]
  # @api public
  def in_time_zone(zone = Time.zone)
    at = Cybertrain::ZonedTime.zone_from(zone)
    Cybertrain::Calendar.start_of(at, year, month, day).in_time_zone(at)
  end

  # A day of the next week, Monday when none is given.
  # @param day [Symbol]
  # @return [Date]
  # @api public
  def next_week(day = :monday) = beginning_of_week.next_day(6 + Cybertrain::Calendar.days_until(0, day))

  # A day of the week before, Monday when none is given.
  # @param day [Symbol]
  # @return [Date]
  # @api public
  def prev_week(day = :monday) = beginning_of_week.next_day(Cybertrain::Calendar.days_until(0, day) - 8)

  # @param day [Symbol]
  # @return [Date] {#prev_week}
  # @api public
  def last_week(day = :monday) = prev_week(day)

  # @param day [Symbol]
  # @return [Date] the next such day after this one
  # @api public
  def next_occurring(day) = next_day(Cybertrain::Calendar.days_until(wday, day))

  # @param day [Symbol]
  # @return [Date] the last such day before this one
  # @api public
  def prev_occurring(day)
    ahead = Cybertrain::Calendar.days_until(wday, day)
    prev_day(ahead == 7 ? 7 : 7 - ahead)
  end

  # The Date moved on the calendar: years and months first, then weeks and
  # days.
  # @return [Date]
  # @api public
  def advance(years: 0, months: 0, weeks: 0, days: 0) = (self >> (years * 12 + months)).next_day(weeks * 7 + days)

  # @return [Date] with these parts replaced
  # @raise [Date::Error] for a day that no calendar has
  # @api public
  def change(year: nil, month: nil, day: nil) = Date.new(year || self.year, month || self.month, day || self.day)
end

module Cybertrain
  # `Time.zone.now` and its kin, for the code of a Rails application: each
  # answers a UTC Time, as everywhere, whose text in the zone is `l`'s,
  # `to_fs`'s or `in_time_zone`'s.
  class TimeZone
    # @return [Time] `Time.current`
    # @api public
    def now = Clock.now

    # @return [Date] today in the zone
    # @api public
    def today = Calendar.date_in(self, Clock.now.to_i)

    # @return [Date]
    # @api public
    def yesterday = today.prev_day

    # @return [Date]
    # @api public
    def tomorrow = today.next_day

    # The instant of a wall time in the zone: `Time.zone.local(2026, 3, 1, 9)`.
    # @return [Time]
    # @raise [ArgumentError] for a part that no calendar has
    # @api public
    def local(year, month = 1, day = 1, hour = 0, min = 0, sec = 0)
      Calendar.instant(self, year, month, day, hour, min, sec, 0)
    end

    # @param seconds [Integer, Float] since the epoch
    # @return [Time]
    # @api public
    def at(seconds) = Time.at(seconds).utc

    # The instant a text names: a text without an offset is read in the
    # zone, `"2026-03-01 09:00"` or `"2026-03-01"`; one with an offset keeps
    # it. The formats are those of a datetime attribute; others that Ruby's
    # Time.parse guesses ("March 1st") are refused.
    # @param text [String]
    # @return [Time, nil] nil for text without a digit, as Rails
    # @raise [ArgumentError]
    # @api public
    def parse(text)
      given = text.to_s.strip
      return nil unless given.match?(/\d/)

      # As Time#to_s writes it: "2026-03-01 09:00:00 +0900", "... UTC".
      given = given.sub(/ ([+-]\d\d):?(\d\d)\z/, "\\1:\\2").sub(/ UTC\z/, "Z") if given.match?(/\A\d{4}-/)

      found = Cast.time_or_nil(given)
      raise ArgumentError, "no time information in #{given.inspect}" if found.nil?
      return found if given.match?(/(?:[zZ]|UTC|GMT|[+-]\d\d:?\d\d)\z/) && given.include?(":")

      Time.at(local_to_utc(found.to_i), found.usec).utc
    end

    # As {#parse}, and refuses a text that is empty or nil.
    # @param text [String]
    # @return [Time]
    # @raise [ArgumentError]
    # @api public
    def iso8601(text) = parse(text) || raise(ArgumentError, "invalid date")
  end

  class ZonedTime
    # @param pattern [String] as Time#strftime takes it
    # @return [String] the wall time of the zone in the pattern
    # @api public
    def strftime(pattern) = Strftime.walk(to_time, pattern, "strftime", @zt_zone)

    # @return [Time]
    # @api public
    def beginning_of_quarter = to_time.beginning_of_quarter(zone: @zt_zone)

    # @return [Time]
    # @api public
    def end_of_quarter = to_time.end_of_quarter(zone: @zt_zone)

    # @return [Time]
    # @api public
    def beginning_of_hour = to_time.beginning_of_hour(zone: @zt_zone)

    # @return [Time]
    # @api public
    def end_of_hour = to_time.end_of_hour(zone: @zt_zone)

    # @return [Range<Time>] in this value's zone
    # @api public
    def all_day = to_time.all_day(zone: @zt_zone)

    # @return [Range<Time>] in this value's zone
    # @api public
    def all_week = to_time.all_week(zone: @zt_zone)

    # @return [Range<Time>] in this value's zone
    # @api public
    def all_month = to_time.all_month(zone: @zt_zone)

    # @return [Range<Time>] in this value's zone
    # @api public
    def all_quarter = to_time.all_quarter(zone: @zt_zone)

    # @return [Range<Time>] in this value's zone
    # @api public
    def all_year = to_time.all_year(zone: @zt_zone)

    # @return [Boolean] whether it is today in its own zone
    # @api public
    def today? = to_date == Calendar.date_in(@zt_zone, Clock.now.to_i)

    # {Time#change} in this value's zone.
    # @return [Time]
    # @api public
    def change(year: nil, month: nil, day: nil, hour: nil, min: nil, sec: nil, usec: nil)
      to_time.change(year: year, month: month, day: day, hour: hour, min: min, sec: sec, usec: usec, zone: @zt_zone)
    end
  end
end

class Integer
  # The Time this many seconds after `time`: `10.minutes.since(post.created_at)`.
  # @param time [Time]
  # @return [Time]
  # @api public
  def since(time = Cybertrain::Clock.now) = time + self

  # @param time [Time]
  # @return [Time] {#since}
  # @api public
  def after(time = Cybertrain::Clock.now) = time + self

  # The Time this many seconds before `time`: `1.hour.before(event.starts_at)`.
  # @param time [Time]
  # @return [Time]
  # @api public
  def before(time = Cybertrain::Clock.now) = time - self

  # @param time [Time]
  # @return [Time] {#before}
  # @api public
  def until(time = Cybertrain::Clock.now) = time - self

  # @return [Integer] this many fortnights in seconds
  # @api public
  def fortnights = self * 1_209_600

  # @return [Integer] `1.fortnight`
  # @api public
  def fortnight = self * 1_209_600

  # @return [Integer] a length in milliseconds, for JavaScript: `1.hour.in_milliseconds`
  # @api public
  def in_milliseconds = self * 1000

  # @return [Float] a length in minutes
  # @api public
  def in_minutes = self / 60.0

  # @return [Float] a length in hours
  # @api public
  def in_hours = self / 3600.0

  # @return [Float] a length in days
  # @api public
  def in_days = self / 86_400.0

  # @return [Float] a length in weeks
  # @api public
  def in_weeks = self / 604_800.0
end
