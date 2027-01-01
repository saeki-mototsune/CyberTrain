require "cybertrain/cron"

module Cybertrain
  module Gen
    # When a task of config/recurring.yml runs: schedule_seconds above 0 for
    # one that runs every so many seconds, else the cron expression and its
    # zone ("" for {Config#scheduler_tz}).
    class RecurringSchedule
      attr_reader :schedule_seconds, :schedule_cron, :schedule_zone

      def initialize(schedule_seconds, schedule_cron, schedule_zone)
        @schedule_seconds = schedule_seconds
        @schedule_cron = schedule_cron
        @schedule_zone = schedule_zone
      end
    end

    # Reads a `schedule:` of config/recurring.yml, which Solid Queue has the
    # gem fugit read, at generation (docs/design.md D291): a cron expression,
    # with seconds or a zone, a shortcut such as `@daily`, or the sentences
    # its guide and applications use ("every day at 9am", "every hour at
    # minute 12", "every mon,wed at 10:30 Asia/Tokyo"). What fugit reads in a
    # way its words do not say ("every 90 minutes" is every hour to it) is
    # refused with the other sentences this does not know.
    class ScheduleReader
      SHORTCUTS = { "@hourly" => "0 * * * *", "@daily" => "0 0 * * *", "@midnight" => "0 0 * * *",
                    "@noon" => "0 12 * * *", "@weekly" => "0 0 * * 0", "@monthly" => "0 0 1 * *",
                    "@yearly" => "0 0 1 1 *", "@annually" => "0 0 1 1 *" }.freeze
      UNITS = { "s" => "second", "sec" => "second", "second" => "second", "m" => "minute",
                "min" => "minute", "minute" => "minute",
                "h" => "hour", "hour" => "hour", "d" => "day", "day" => "day",
                "month" => "month", "week" => "week", "year" => "year" }.freeze
      ZONE = %r{\A(?:UTC|Z|[A-Z][A-Za-z0-9+\-]+(?:/[A-Z][A-Za-z0-9+\-_]+){1,2})\z}
      FIELD = %r{\A[0-9*][0-9A-Za-z*,/\-]*\z}
      NAMED = /\A(?:sun|mon|tue|wed|thu|fri|sat|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z,\-]*\z/i
      WEEKDAY = /\A(?:(?:sun|mon|fri)(?:days?)?|tue(?:s|sdays?)?|wed(?:nesdays?)?|thu(?:rs|rsdays?)?|sat(?:urdays?)?)\z/
      CLOCK = /\A(\d{1,2})(?::(\d\d))?(am|pm)?\z/

      # @return [RecurringSchedule]
      # @raise [ArgumentError] "<place>: ..." for what this does not read
      def self.read_schedule(text, place) = ScheduleReader.new(text.strip, place).read_it

      def initialize(text, place)
        @text = text
        @place = place
        @zone = ""
        @words = Array.new(0) { "" }
        @at = 0
        # The five fields, "" for one the sentence says nothing of.
        @minute = ""
        @hour = ""
        @day = ""
        @month = ""
        @wday = ""
      end

      def read_it
        words = @text.split(/\s+/)
        if words.size > 1 && words.last.to_s.match?(ZONE)
          @zone = words.pop.to_s
          @zone = "UTC" if @zone == "Z"
          words.pop if words.last == "in" || words.last == "on"
        end
        return cron(SHORTCUTS[words[0].to_s].to_s) if words.size == 1 && SHORTCUTS.key?(words[0].to_s)
        return cron_fields(words) if words.size.between?(5, 6) && words.all? { |word| cron_word?(word) }

        # "9 am" is "9am", and a comma a word of its own.
        joined = words.join(" ").downcase.gsub(/(\d) (am|pm)\b/, "\\1\\2").gsub(",", " , ")
        @words = joined.split(" ")
        seconds = every_seconds
        return RecurringSchedule.new(seconds, "", "") if seconds > 0

        sentence
      end

      def unknown
        refuse("gen does not read the schedule #{@text.inspect}; write it as a cron expression (\"0 9 * * 1-5\")")
      end

      def refuse(why)
        message = "#{@place}: #{why}"
        raise ArgumentError, message
      end

      def cron_word?(word)
        word.match?(FIELD) || word.match?(NAMED)
      end

      def cron(text)
        Cron.parse(text)
        RecurringSchedule.new(0, text, @zone)
      rescue ArgumentError => e
        refuse(e.message)
        RecurringSchedule.new(0, "", "")
      end

      # Five fields, or six with the seconds first.
      def cron_fields(words)
        return cron(words.join(" ")) if words.size == 5

        rest = words.drop(1)
        return cron(rest.join(" ")) if words[0] == "0"

        seconds = words[0].to_s == "*" ? 1 : words[0].to_s.delete_prefix("*/").to_i
        unless rest.uniq == ["*"] && seconds > 0 && 60 % seconds == 0 && words[0].to_s.start_with?("*")
          refuse("a schedule with seconds is every so many seconds (\"*/10 * * * * *\"), not #{@text.inspect}")
        end
        RecurringSchedule.new(seconds, "", "")
      end

      def word = @words[@at].to_s

      def accept(*options)
        return false unless options.include?(word)

        @at += 1
        true
      end

      # The N of "every N seconds", 0 for any other sentence and for a whole
      # minute.
      def every_seconds
        return 0 unless word == "every"

        seconds = 0
        if @words.size == 2 && unit_of(@words[1].to_s) == "second"
          seconds = count_of(@words[1].to_s)
        elsif @words.size == 3 && unit_of(@words[2].to_s) == "second"
          seconds = @words[1].to_i
        end
        return 0 if seconds == 0
        refuse("gen does not read #{@text.inspect}: a minute is no multiple of it") if 60 % seconds != 0
        if seconds == 60
          @words = %w[every minute]
          return 0
        end
        seconds
      end

      # "minutes" and "5m" name "minute"; "" for no unit.
      def unit_of(text)
        name = text.sub(/\A\d+/, "")
        UNITS.fetch(name, UNITS.fetch(name.delete_suffix("s"), ""))
      end

      # 5 for "5m", 1 for "minutes".
      def count_of(text)
        text.match?(/\A\d/) ? text.to_i : 1
      end

      def sentence
        until @at >= @words.size
          if accept("every")
            read_every
          elsif accept("at")
            read_at
          elsif accept("on")
            read_on
          else
            unknown
          end
        end
        at_midnight = "#{@day}#{@month}#{@wday}" != ""
        @day = "1" if @month != "" && @day == "" && @wday == ""
        @minute = at_midnight || @hour != "" ? "0" : "*" if @minute == ""
        @hour = at_midnight ? "0" : "*" if @hour == ""
        cron([@minute, @hour, star(@day), star(@month), star(@wday)].join(" "))
      end

      def star(field) = field == "" ? "*" : field

      def read_every
        if weekday?(word)
          @wday = weekdays
        elsif accept("weekday")
          @wday = "1-5"
        elsif monthday(word) > 0
          @day = monthdays
          return if accept("of") && accept("the") && accept("month")

          unknown
        else
          count = word.match?(/\A\d+\z/) ? word.to_i : 0
          @at += 1 if count > 0
          unit = unit_of(word)
          count = count_of(word) if count == 0
          unknown if unit == "" || count == 0
          @at += 1
          every_unit(unit, count)
        end
      end

      def every_unit(unit, count)
        case unit
        when "minute" then @minute = step(count, 60, "0")
        when "hour"
          @hour = step(count, 24, "0")
          @minute = "0"
        when "day" then @day = step(count, 31, "1")
        when "month" then @month = step(count, 12, "1")
        when "week"
          unknown if count != 1
          @wday = "0" if @wday == ""
        else
          unknown if count != 1 || unit != "year"
          @month = "1"
          @day = "1"
        end
      end

      # "*" for 1, "*/5"; `first` when the step is the whole range.
      def step(count, range, first)
        return "*" if count == 1

        refuse("gen does not read #{@text.inspect}: cron has no such step; write a cron expression") if count > range
        count == range ? first : "*/#{count}"
      end

      # "at 9am and 5pm", "at minute 12", "at noon".
      def read_at
        return read_minutes if accept("minute", "minutes")

        hours = Array.new(0) { "" }
        minute = -1
        while true
          found = clock(word)
          unknown if found[0].to_i < 0
          two = minute >= 0 && minute != found[1]
          refuse("#{@text.inspect} is more than one cron expression; write a task for each") if two
          minute = found[1].to_i
          hours << found[0].to_s
          @at += 1
          break unless separated? { |next_word| clock(next_word)[0].to_i >= 0 }
        end
        @hour = hours.join(",")
        @minute = minute.to_s
        nil
      end

      def read_minutes
        unknown if @minute.start_with?("*")
        found = Array.new(0) { "" }
        while true
          unknown unless word.match?(/\A[0-5]?\d\z/)
          found << word.to_i.to_s
          @at += 1
          break unless separated? { |next_word| next_word.match?(/\A\d+\z/) }
        end
        @minute = found.join(",")
        nil
      end

      def read_on
        return read_minutes if accept("minute", "minutes")

        accept("the")
        if weekday?(word)
          @wday = weekdays
        elsif accept("day", "days")
          @day = monthdays
        elsif monthday(word) > 0
          @day = monthdays
        else
          unknown
        end
        nil
      end

      # Goes past "," and "and" when a further value follows.
      def separated?
        k = @at
        k += 1 while @words[k] == "," || @words[k] == "and"
        return false if k == @at || !yield(@words[k].to_s)

        @at = k
        true
      end

      # [hour, minute] of "9am", "17:30", "noon"; [-1, 0] for no time.
      def clock(text)
        return [12, 0] if text == "noon"
        return [0, 0] if text == "midnight"

        m = text.match(CLOCK)
        return [-1, 0] if m.nil?

        hour = m[1].to_i
        half = m[3].to_s
        hour = 0 if half == "am" && hour == 12
        hour += 12 if half == "pm" && hour < 12
        hour = 0 if hour == 24
        hour > 23 || m[2].to_i > 59 ? [-1, 0] : [hour, m[2].to_i]
      end

      def weekday?(text) = weekday(text) >= 0

      def weekday(text)
        return -1 unless text.match?(WEEKDAY)

        Cron::WDAY_NAMES.index(text[0, 3].to_s) || -1
      end

      def weekdays
        found = Array.new(0) { "" }
        while true
          first = weekday(word)
          unknown if first < 0
          @at += 1
          if accept("to", "through", "-")
            last = weekday(word)
            unknown if last < 0
            @at += 1
            found << "#{first}-#{last == 0 ? 7 : last}"
          else
            found << first.to_s
          end
          break unless separated? { |next_word| weekday?(next_word) }
        end
        found.join(",")
      end

      # 15 for "15th" and "15", 0 for no day of a month.
      def monthday(text)
        m = text.match(/\A(\d{1,2})(?:st|nd|rd|th)\z/)
        return 1 if text == "first"
        return 0 if m.nil? || m[1].to_i > 31

        m[1].to_i
      end

      def monthdays
        found = Array.new(0) { "" }
        while true
          day = word.match?(/\A\d{1,2}\z/) ? word.to_i : monthday(word)
          unknown if day < 1 || day > 31
          found << day.to_s
          @at += 1
          break unless separated? { |next_word| next_word.match?(/\A\d{1,2}\z/) || monthday(next_word) > 0 }
        end
        found.join(",")
      end
    end
  end
end
