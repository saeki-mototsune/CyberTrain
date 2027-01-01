require "date"
require "cybertrain/clock"
require "cybertrain/strftime"
require "cybertrain/number_helper"
require "cybertrain/inflector_words"

class Time
  # What {#to_fs} writes for a name: a strftime pattern. An application adds
  # its own in config/initializers:
  # `Time::DATE_FORMATS[:day_and_time] = "%d.%m. %H:%M"`. Rails also takes
  # a lambda.
  # @api public
  DATE_FORMATS = {
    db: "%Y-%m-%d %H:%M:%S", inspect: "%Y-%m-%d %H:%M:%S.%9N %z", number: "%Y%m%d%H%M%S",
    nsec: "%Y%m%d%H%M%S%9N", usec: "%Y%m%d%H%M%S%6N", time: "%H:%M", short: "%d %b %H:%M",
    long: "%B %d, %Y %H:%M", rfc822: "%a, %d %b %Y %H:%M:%S %z"
  }

  # The Time as a format of {DATE_FORMATS}: `post.created_at.to_fs(:short)`
  # → "04 Nov 12:30". A UTC Time, as every attribute of a record is, is
  # written in `Time.zone`, except for `:db`; `to_s` for a name that is not
  # there.
  # @param format [Symbol]
  # @return [String]
  # @api public
  def to_fs(format = :default)
    zone = Cybertrain::Clock.zone
    case format
    when :db then return strftime("%Y-%m-%d %H:%M:%S")
    when :long_ordinal
      day = Cybertrain::Strftime.zoned_time(self, zone).day
      pattern = "%B #{day}#{Cybertrain::Inflector.ordinal(day)}, %Y %H:%M"
      return Cybertrain::Strftime.walk(self, pattern, "to_fs", zone)
    when :iso8601, :rfc3339, :xmlschema
      return strftime("%Y-%m-%dT%H:%M:%SZ") if utc? && Cybertrain::Strftime.utc_zone?(zone, to_i)

      return Cybertrain::Strftime.walk(self, "%Y-%m-%dT%H:%M:%S%:z", "to_fs", zone)
    when :rfc2822
      # A Time in UTC is written with -0000, as Ruby's rfc2822.
      return strftime("%a, %d %b %Y %H:%M:%S -0000") if utc? && Cybertrain::Strftime.utc_zone?(zone, to_i)

      return Cybertrain::Strftime.walk(self, "%a, %d %b %Y %H:%M:%S %z", "to_fs", zone)
    end
    pattern = DATE_FORMATS[format]
    return to_s if pattern.nil?

    Cybertrain::Strftime.walk(self, pattern, "to_fs", zone)
  end

  # @return [String] {#to_fs}
  # @api public
  def to_formatted_s(format = :default) = to_fs(format)
end

class Date
  # What {#to_fs} writes for a name, as {Time::DATE_FORMATS}.
  # @api public
  DATE_FORMATS = {
    short: "%d %b", long: "%B %d, %Y", db: "%Y-%m-%d", inspect: "%Y-%m-%d", number: "%Y%m%d",
    rfc822: "%d %b %Y", rfc2822: "%d %b %Y", iso8601: "%Y-%m-%d"
  }

  # The Date as a format of {DATE_FORMATS}: `to_fs(:long)` → "November 04,
  # 2026"; `to_s` for a name that is not there.
  # @param format [Symbol]
  # @return [String]
  # @api public
  def to_fs(format = :default)
    if format == :long_ordinal
      written = "%B #{day}#{Cybertrain::Inflector.ordinal(day)}, %Y"
      return Cybertrain::Strftime.walk(self, written, "to_fs", Cybertrain::Clock.zone)
    end
    pattern = DATE_FORMATS[format]
    return to_s if pattern.nil?

    Cybertrain::Strftime.walk(self, pattern, "to_fs", Cybertrain::Clock.zone)
  end

  # @return [String] {#to_fs}
  # @api public
  def to_formatted_s(format = :default) = to_fs(format)
end

module Cybertrain
  module NumberHelper
    # A number as Integer#to_fs and Float#to_fs write it.
    # @api private
    def self.formatted(number, format)
      case format
      when :delimited then number_with_delimiter(number)
      when :rounded then number_with_precision(number)
      when :currency then number_to_currency(number)
      when :percentage then number_to_percentage(number)
      when :human then number_to_human(number)
      when :human_size then number_to_human_size(number)
      else number.to_s
      end
    end
  end
end

class Integer
  # `1234567.to_fs(:delimited)` → "1,234,567"; also :rounded, :currency,
  # :percentage, :human and :human_size, with the number helpers' English
  # defaults. {Cybertrain::NumberHelper} takes their options.
  # @param format [Symbol]
  # @return [String]
  # @api public
  def to_fs(format = :default) = Cybertrain::NumberHelper.formatted(self, format)

  # @return [String] {#to_fs}
  # @api public
  def to_formatted_s(format = :default) = to_fs(format)
end

class Float
  # @param format [Symbol]
  # @return [String] as {Integer#to_fs}
  # @api public
  def to_fs(format = :default) = Cybertrain::NumberHelper.formatted(self, format)

  # @return [String] {#to_fs}
  # @api public
  def to_formatted_s(format = :default) = to_fs(format)
end
