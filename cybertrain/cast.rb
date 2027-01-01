require "date"
require "json"
require "cybertrain/db/blob"
require "cybertrain/number_helper"

module Cybertrain
  # Converts loosely typed values (SQLite cells, form strings) into the one
  # concrete type each model attribute holds. Generated models call these from
  # load_row/write_attribute; nullable attributes go through the *_or_nil
  # variants because Spinel needs a nullable ivar assigned through a helper
  # that can return nil (spikes/NOTES.md rule 7).
  module Cast
    TRUE_STRINGS = ["1", "true", "t", "on", "yes"]

    # `v` as an Integer: an Integer as it is, a Float truncated, a String
    # through `to_i`, true as 1; false, nil and anything else 0.
    # @param v [Object]
    # @return [Integer]
    # @api public
    def self.int(v)
      case v
      when Integer then v
      when Float then v.to_i
      when String then v.to_i
      when true then 1
      else 0
      end
    end

    # Whether {Cast.int} can read `v`: `to_i` of a number past 2**63 - 1
    # raises RangeError (NOTES rule 25), and a request can send one as an id.
    # -2**63 itself, which no row has as its id, counts as past it.
    # @param v [Object]
    # @return [Boolean]
    # @api private
    def self.int_fits?(v)
      case v
      when Integer then v >= -9_223_372_036_854_775_807 && v <= 9_223_372_036_854_775_807
      # False for NaN too. 2**63 is the first Float too large.
      when Float then v > -9_223_372_036_854_775_808.0 && v < 9_223_372_036_854_775_808.0
      when String then int_text_fits?(v.to_s)
      else true
      end
    end

    # int_fits? of the number `text` starts with, as `to_i` reads it: after
    # space and a sign, with `_` between digits.
    def self.int_text_fits?(text)
      s = text.to_s # NOTES rule 62
      n = s.bytesize
      i = 0
      i += 1 while i < n && (s.getbyte(i) == 32 || (s.getbyte(i) >= 9 && s.getbyte(i) <= 13))
      i += 1 if i < n && (s.getbyte(i) == 43 || s.getbyte(i) == 45)
      i += 1 while i < n && (s.getbyte(i) == 48 || s.getbyte(i) == 95)
      digits = +""
      while i < n && digits.bytesize <= MAX_INTEGER_TEXT.bytesize
        byte = s.getbyte(i)
        break unless byte == 95 || (byte >= 48 && byte <= 57)

        digits << (byte - 48).to_s unless byte == 95
        i += 1
      end
      return digits <= MAX_INTEGER_TEXT if digits.bytesize == MAX_INTEGER_TEXT.bytesize

      digits.bytesize < MAX_INTEGER_TEXT.bytesize
    end

    # {Cast.int} for a nullable column: nil and "" (an empty form field)
    # mean "no value" and are nil; an Integer as it is, a Float truncated
    # (NaN and Infinity are nil), any other String through `to_i`, true/false
    # as 1/0; anything else nil.
    # @param v [Object]
    # @return [Integer, nil]
    # @api public
    def self.int_or_nil(v)
      case v
      when nil then nil
      when Integer then v
      when Float then v.finite? ? v.to_i : nil
      when String then blank_text?(v) ? nil : v.to_i
      when true then 1
      when false then 0
      else nil
      end
    end

    # `v` as a String: nil is `""`, a String itself, a Time its ISO 8601
    # text ({Cast.iso8601}), anything else `to_s`.
    # @param v [Object]
    # @return [String]
    # @api public
    def self.str(v)
      case v
      when nil then ""
      when String then v
      when Time then iso8601(v)
      else v.to_s
      end
    end

    # {Cast.str} for a nullable column: nil stays nil; `""` stays `""`.
    # @param v [Object]
    # @return [String, nil]
    # @api public
    def self.str_or_nil(v)
      case v
      when nil then nil
      when String then v
      when Time then iso8601(v)
      else v.to_s
      end
    end

    # A binary (BLOB) cell or attribute as its bytes: the String itself (a
    # BLOB cell from `Connection#execute` is a String of the exact bytes),
    # a {DB::Blob}'s bytes, "" for nil.
    # @param v [String, DB::Blob, nil]
    # @return [String]
    # @api public
    def self.binary(v)
      case v
      when nil then ""
      when String then v
      when DB::Blob then v.blob_bytes
      else v.to_s
      end
    end

    # {Cast.binary} for a nullable binary column: nil stays nil (NULL); a
    # String is its bytes, a {DB::Blob} its blob_bytes (so an assigned Blob
    # binds its bytes, never its inspect text), anything else `to_s`.
    # @param v [String, DB::Blob, nil]
    # @return [String, nil]
    # @api public
    def self.binary_or_nil(v)
      case v
      when nil then nil
      when String then v
      when DB::Blob then v.blob_bytes
      else v.to_s
      end
    end

    # `v` as a Float: a Float as it is, an Integer or a String through
    # `to_f`; nil and anything else 0.0.
    # @param v [Object]
    # @return [Float]
    # @api public
    def self.float(v)
      case v
      when Float then v
      when Integer then v.to_f
      when String then v.to_f
      else 0.0
      end
    end

    # {Cast.float} for a nullable column: nil and "" are nil; a Float as it
    # is, an Integer or any other String through `to_f`; anything else nil.
    # @param v [Object]
    # @return [Float, nil]
    # @api public
    def self.float_or_nil(v)
      case v
      when nil then nil
      when Float then v
      when Integer then v.to_f
      when String then blank_text?(v) ? nil : v.to_f
      else nil
      end
    end

    # `v` as true or false: true/false as they are; an Integer is true
    # unless it is 0 (SQLite stores 1/0); a String is true when it is "1",
    # "true", "t", "on" (a checkbox) or "yes" in any letter case, and false
    # otherwise ("0", "false", ""); nil and anything else false.
    #
    # The letter case is folded on ASCII only (`downcase(:ascii)`): every
    # TRUE_STRINGS entry is ASCII, so nothing else could match, and CRuby's
    # full `downcase` raises ArgumentError on bytes that are not valid
    # UTF-8 (a header or cookie value; issue #310), where this answers false.
    # @param v [Object]
    # @return [Boolean]
    # @api public
    def self.bool(v)
      case v
      when true then true
      when false then false
      when Integer then v != 0
      when String then TRUE_STRINGS.include?(v.downcase(:ascii))
      else false
      end
    end

    # {Cast.bool} for a nullable column: nil and "" are nil.
    # @param v [Object]
    # @return [Boolean, nil]
    # @api public
    def self.bool_or_nil(v)
      case v
      when nil then nil
      when String then v.empty? ? nil : bool(v)
      else bool(v)
      end
    end

    # Time as is; Integer as epoch seconds, nil outside {EPOCH_MIN} ..
    # {EPOCH_MAX} (years 0 to 9999, what the storage format holds; compiled,
    # Time.at of 2**62 answered a garbage `1900-01-00`); a String through
    # {Cast.parse_time} (ISO 8601 with `T` or a space, a fraction, `Z` or an
    # offset; RFC 2822), or one that ends at the minute or the day, as a
    # form's datetime-local and date inputs send it; a Date its midnight
    # (UTC), a DateTime its instant; anything else is nil.
    # @param v [Time, Integer, String, Date, DateTime, nil]
    # @return [Time, nil]
    # @api public
    def self.time_or_nil(v)
      case v
      when Time then v
      when Integer then v < EPOCH_MIN || v > EPOCH_MAX ? nil : Time.at(v).utc
      # v.to_s so parse_time's parameter is a String, not the polymorphic
      # v: its byte reads are then plain C (see Html.escape).
      when String then parse_time(full_datetime(v.to_s))
      # Before Date, its superclass.
      when DateTime then v.to_time
      when Date then Time.utc(v.year, v.month, v.day)
      else nil
      end
    end

    # A datetime text that ends at the minute or the day, with its seconds:
    # a browser's datetime-local input sends `2026-10-05T09:00` when the
    # seconds are zero, and a date input on a datetime column `2026-10-05`
    # (both UTC, as every text without an offset is). Any other text comes
    # back as it is; {Cast.parse_time} judges the result (D188).
    def self.full_datetime(text)
      s = text.to_s # NOTES rule 62, as in parse_time
      n = s.bytesize
      return s + ":00" if n == 16 && s.getbyte(4) == 45 && s.getbyte(13) == 58
      return s + " 00:00:00" if n == 10 && s.getbyte(4) == 45 && s.getbyte(7) == 45

      s
    end

    # --- malformed input versus absent input (docs/design.md D188) ----------

    # Whether an assigned value stands for "no value" in a date, datetime,
    # json or exact_decimal column: nil, `""`, and text of ASCII whitespace only. Bytes, so
    # text that is not valid UTF-8 answers false instead of raising.
    # @api private
    def self.absent?(v)
      case v
      when nil then true
      when String then blank_text?(v.to_s)
      else false
      end
    end

    def self.blank_text?(text)
      s = text.to_s # NOTES rule 62
      i = 0
      n = s.bytesize
      while i < n
        b = s.getbyte(i)
        return false unless b == 32 || (b >= 9 && b <= 13)
        i += 1
      end
      true
    end

    # Whether an assigned value was given and is no date
    # ({Cast.date_or_nil} answers nil for it).
    # @api private
    def self.malformed_date?(v) = !absent?(v) && date_or_nil(v).nil?

    # Whether an assigned value was given and is no time
    # ({Cast.time_or_nil} answers nil for it).
    # @api private
    def self.malformed_time?(v) = !absent?(v) && time_or_nil(v).nil?

    # Whether an assigned value was given and is no JSON object: text that
    # does not parse or whose root is something else (`[1]`, `null`), or a
    # value that is not a Hash.
    # @api private
    def self.malformed_json?(v)
      case v
      when Hash then false
      when String then !blank_text?(v.to_s) && !object_text?(v.to_s)
      else !v.nil?
      end
    end

    # Whether `text` is a JSON object.
    def self.object_text?(text)
      case parse_json(text)
      when Hash then true
      else false
      end
    end

    # {Cast.time_or_nil} for a NOT NULL value: the Time it answers, or the
    # epoch (`1970-01-01 00:00:00 UTC`) where it answers nil (nil, a String
    # that is not a time, an Integer out of range), as {Cast.date} falls
    # back to 1970-01-01 and {Cast.hash} to `{}`.
    # @example
    #   at = Cybertrain::Cast.time(args["at"])
    # @param v [Time, Integer, String, nil]
    # @return [Time]
    # @api public
    def self.time(v)
      t = time_or_nil(v)
      t.nil? ? Time.at(0).utc : t
    end

    # The value to bind for a column: a Time in the storage format
    # ({Cast.sql_datetime}), a Date as `YYYY-MM-DD`, a Hash as its JSON
    # text ({Cast.json_text}), booleans as 1/0; nil, Integer, Float and
    # String pass through.
    # @param v [Object]
    # @return [Object]
    # @api public
    def self.to_sql(v)
      case v
      when Time then sql_datetime(v)
      # Before Date, its superclass: its text is that of its instant.
      when DateTime then sql_datetime(v.to_time)
      when Date then v.to_s
      when Hash then json_text(v)
      when true then 1
      when false then 0
      else v
      end
    end

    # The storage format of a datetime, the one Rails writes (its
    # `quoted_date`): UTC, a space, no suffix, and a fraction only when
    # the instant has one, then always six digits
    # (`2026-10-05 09:00:00`, `2026-10-05 09:00:00.123456`). Every writer
    # of a DATETIME column and every bind of a Time is this text, so a
    # comparison in SQLite, which compares the stored text, agrees with a
    # row Rails wrote. The two widths sort as text in time order: a whole
    # second is a prefix of every later instant of that second, and two
    # different seconds differ before the fraction (D42).
    # @param time [Time]
    # @return [String]
    # @api public
    def self.sql_datetime(time)
      utc = time.getutc
      fraction = utc.strftime("%6N")
      return utc.strftime("%Y-%m-%d %H:%M:%S") if fraction == "000000"

      utc.strftime("%Y-%m-%d %H:%M:%S.") + fraction
    end

    # The display format of a datetime, Rails' `as_json`: UTC, `T`,
    # milliseconds, `Z` (`2026-10-05T09:00:00.123Z`). `as_json`, `to_json`
    # and {Cast.str} use it; storage uses {Cast.sql_datetime}.
    # @param time [Time]
    # @return [String]
    # @api public
    def self.iso8601(time)
      time.getutc.strftime("%Y-%m-%dT%H:%M:%S.%LZ")
    end

    # `YYYY-MM-DD[T ]HH:MM:SS`, then an optional `.` and 1 to 9 fraction
    # digits (the first six kept: microseconds), then an optional `Z`,
    # `+HH:MM`, `-HH:MM`, `+HHMM` or `-HHMM` (applied: the answer is the
    # same instant in UTC), and nothing after it. A String whose fourth byte
    # is `,` is read as RFC 2822 instead ({Cast.parse_rfc2822}). Anything
    # else is nil. The C reader `cybertrain_sqlite_column_epoch`
    # (db/sqlite_ffi.rb) accepts the same shapes.
    #
    # Checks the shape and the ranges (month, day of that month, hour,
    # minute, second) before calling Time.utc, which raises on out-of-range
    # fields: a bad cell or form value must read as nil, not crash.
    #
    # Reads bytes, not substrings: every datetime column of every loaded row
    # comes through here, and slicing out six fields (plus a one-character
    # String per digit for the check) was a tenth of an article page's time.
    # The bytes it accepts are all ASCII, so a multibyte String is refused
    # exactly as the character-indexed version refused it.
    #
    # The argument is read through a `to_s` local: it is often boxed (a
    # value out of JSON.parse or a Hash of mixed values, or what Cast.str
    # hands back: `when String then v` returns the boxed v), and a boxed
    # `getbyte` raises NoMethodError in a program that requires the openssl
    # package (spikes/NOTES.md rule 62). For a String, `to_s` is no copy.
    # @param text [String]
    # @return [Time, nil]
    # @api public
    def self.parse_time(text)
      s = text.to_s
      n = s.bytesize
      return parse_rfc2822(s) if n > 3 && s.getbyte(3) == 44
      return nil if n < 19
      return nil unless s.getbyte(4) == 45 && s.getbyte(7) == 45 && s.getbyte(13) == 58 && s.getbyte(16) == 58
      sep = s.getbyte(10)
      return nil unless sep == 84 || sep == 32

      i = 19
      usec = 0
      if i < n && s.getbyte(i) == 46
        start = i + 1
        i = start
        i += 1 while i < n && i - start < 10 && s.getbyte(i) >= 48 && s.getbyte(i) <= 57
        digits = i - start
        return nil if digits == 0 || digits > 9
        kept = digits < 6 ? digits : 6
        # A table, not a `usec *= 10` loop: Spinel types an Integer
        # multiplied in an unbounded loop as a Bigint.
        usec = number_at(s, start, kept) * FRACTION_SCALE[kept]
      end
      offset = 0
      if i < n
        offset = offset_at(s, i)
        return nil if offset == OFFSET_INVALID
      end
      utc_time(number_at(s, 0, 4), number_at(s, 5, 2), number_at(s, 8, 2),
               number_at(s, 11, 2), number_at(s, 14, 2), number_at(s, 17, 2), usec, offset)
    end

    # FRACTION_SCALE[k]: what k fraction digits are multiplied by to make
    # microseconds.
    FRACTION_SCALE = [1_000_000, 100_000, 10_000, 1_000, 100, 10, 1]

    # What {Cast.offset_at} answers for a suffix it does not accept (no
    # real offset is this many seconds).
    OFFSET_INVALID = -1_000_000

    # The UTC offset in seconds of the zone suffix that starts at byte
    # `from` and runs to the end of `text`: `Z` is 0, `+HH:MM` / `+HHMM`
    # east, `-HH:MM` / `-HHMM` west; {OFFSET_INVALID} for anything else.
    def self.offset_at(text, from)
      s = text.to_s # NOTES rule 62, as in parse_time
      rest = s.bytesize - from
      sign = s.getbyte(from)
      return(rest == 1 ? 0 : OFFSET_INVALID) if sign == 90
      return OFFSET_INVALID unless sign == 43 || sign == 45
      # The length first: number_at reads every byte it is asked for.
      return OFFSET_INVALID unless rest == 5 || rest == 6
      hours = number_at(s, from + 1, 2)
      if rest == 6 && s.getbyte(from + 3) == 58
        minutes = number_at(s, from + 4, 2)
      elsif rest == 5
        minutes = number_at(s, from + 3, 2)
      else
        return OFFSET_INVALID
      end
      return OFFSET_INVALID if hours < 0 || hours > 23 || minutes < 0 || minutes > 59
      seconds = hours * 3600 + minutes * 60
      sign == 45 ? -seconds : seconds
    end

    RFC2822_DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    RFC2822_MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    # RFC 2822 (`Thu, 05 Nov 2026 09:00:00 +0000`): the English day name and
    # a comma, a one- or two-digit day, the English month name, a four-digit
    # year, `HH:MM:SS`, and a `+HHMM` / `-HHMM` offset (or `GMT` / `UT`),
    # single spaces between. The answer is in UTC; anything else is nil.
    # Bytes, as in {Cast.parse_time}.
    # @param text [String]
    # @return [Time, nil]
    # @api public
    def self.parse_rfc2822(text)
      s = text.to_s # NOTES rule 62, as in parse_time
      n = s.bytesize
      return nil if n < 26
      return nil unless RFC2822_DAYS.include?(s.byteslice(0, 3)) && s.getbyte(3) == 44 && s.getbyte(4) == 32
      i = 5
      day_len = s.getbyte(6) == 32 ? 1 : 2
      day = number_at(s, i, day_len)
      i += day_len
      return nil unless s.getbyte(i) == 32
      month = month_at(s, i + 1)
      return nil if month < 0
      i += 4
      return nil unless s.getbyte(i) == 32 && s.getbyte(i + 5) == 32
      year = number_at(s, i + 1, 4)
      i += 6
      return nil if n < i + 9
      return nil unless s.getbyte(i + 2) == 58 && s.getbyte(i + 5) == 58 && s.getbyte(i + 8) == 32
      hour = number_at(s, i, 2)
      minute = number_at(s, i + 3, 2)
      second = number_at(s, i + 6, 2)
      i += 9
      zone = s.byteslice(i, n - i)
      offset = if zone == "GMT" || zone == "UT"
                 0
               elsif n - i == 5
                 offset_at(s, i)
               else
                 OFFSET_INVALID
               end
      return nil if offset == OFFSET_INVALID
      utc_time(year, month, day, hour, minute, second, 0, offset)
    end

    # The month (1 to 12) whose English three-letter name starts at byte
    # `from`, -1 for none (an Integer sentinel, not `index`'s nil: NOTES
    # rule 11).
    def self.month_at(text, from)
      name = text.to_s.byteslice(from, 3)
      m = 0
      while m < 12
        return m + 1 if RFC2822_MONTHS[m] == name
        m += 1
      end
      -1
    end

    # Time.utc of the fields, less `offset` seconds (the fields were local
    # to that offset), or nil when a field is out of range (-1 from
    # {Cast.number_at} included): Time.utc raises on those. Also nil when
    # the offset carries the instant out of years 0 to 9999
    # (`9999-12-31T23:59:59-01:00`): {Cast.sql_datetime} would write a
    # five-digit or negative year that no reader takes back (issue #310).
    def self.utc_time(year, month, day, hour, minute, second, usec, offset)
      return nil if year < 0 || day < 0 || hour < 0 || minute < 0 || second < 0
      return nil if month < 1 || month > 12
      return nil if day < 1 || day > days_in_month(year, month)
      return nil if hour > 23 || minute > 59 || second > 59

      time = Time.utc(year, month, day, hour, minute, second, usec)
      return time if offset == 0

      shifted = (time - offset).utc
      y = shifted.year
      y < 0 || y > 9999 ? nil : shifted
    end

    # The epoch seconds of 0000-01-01T00:00:00Z and 9999-12-31T23:59:59Z:
    # the instants the storage format (four-digit years) can hold.
    EPOCH_MIN = -62_167_219_200
    EPOCH_MAX = 253_402_300_799

    # A DATE cell or attribute: a Date as is, `YYYY-MM-DD` text (or a
    # datetime's) as that Date, and `Date.new(1970, 1, 1)` for anything else, so a NOT NULL
    # column holding a corrupt cell does not take the row down.
    # @param v [Date, String, nil]
    # @return [Date]
    # @api public
    def self.date(v)
      d = date_or_nil(v)
      d.nil? ? Date.new(1970, 1, 1) : d
    end

    # {Cast.date} for a nullable column: a Date as is, `YYYY-MM-DD` text
    # (strict: a valid month and day) as that Date, a datetime's text as the
    # day written in it, whatever its offset, as Rails, a Time or
    # DateTime its day (in its own zone, as Rails), nil for anything else.
    # @param v [Date, Time, DateTime, String, nil]
    # @return [Date, nil]
    # @api public
    def self.date_or_nil(v)
      case v
      when Time, DateTime then Date.new(v.year, v.month, v.day)
      when Date then v
      when String then parse_day(v.to_s)
      else nil
      end
    end

    # The day of a date's or a datetime's text, nil for any other.
    def self.parse_day(text)
      s = text.to_s # NOTES rule 62
      return parse_date(s) if s.bytesize <= 10
      return nil if parse_time(full_datetime(s)).nil?

      parse_date(s.byteslice(0, 10))
    end

    # `YYYY-MM-DD` as a Date, nil for any other text (bytes, NOTES rule 62).
    def self.parse_date(text)
      s = text.to_s
      return nil unless s.bytesize == 10 && s.getbyte(4) == 45 && s.getbyte(7) == 45
      year = number_at(s, 0, 4)
      month = number_at(s, 5, 2)
      day = number_at(s, 8, 2)
      return nil if year < 0 || month < 1 || month > 12
      return nil if day < 1 || day > days_in_month(year, month)
      Date.new(year, month, day)
    end

    def self.days_in_month(year, month)
      case month
      when 4, 6, 9, 11 then 30
      when 2 then leap_year?(year) ? 29 : 28
      else 31
      end
    end

    def self.leap_year?(year)
      (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    end

    def self.digits?(text)
      s = text.to_s # NOTES rule 62, as in parse_time
      i = 0
      n = s.bytesize
      while i < n
        b = s.getbyte(i)
        return false if b < 48 || b > 57
        i += 1
      end
      true
    end

    # The decimal number in s's bytes [from, from + len), or -1 when one of
    # them is not an ASCII digit.
    def self.number_at(text, from, len)
      s = text.to_s # NOTES rule 62, as in parse_time
      value = 0
      i = from
      stop = from + len
      while i < stop
        b = s.getbyte(i)
        return -1 if b < 48 || b > 57
        value = value * 10 + (b - 48)
        i += 1
      end
      value
    end

    # --- binds, LIKE patterns, JSON containers (issue #74) ------------------

    # The bind Array `Connection#execute` takes, each value through
    # {Cast.to_sql} (a Time in the storage format, a Date as its text, a
    # Hash as JSON, booleans as 1/0).
    # A splat compiles under Spinel (Params#permit takes one too); the
    # result is the polymorphic Array, seeded so it stays one when every
    # argument has the same type.
    # @example
    #   sql = "SELECT COUNT(*) AS n FROM stats WHERE project_id = ? AND at >= ?"
    #   Cybertrain::DB.with { |c| c.execute(sql, Cybertrain::Cast.binds(project.id, since)) }
    # A {DB::Blob} passes through and binds as a BLOB.
    # @param values [Array<Object>] nil, Integer, Float, String, true/false,
    #   Time, Date, Hash or DB::Blob
    # @return [Array<Object>]
    # @api public
    def self.binds(*values)
      out = empty_binds
      values.each { |v| out << to_sql(v) }
      out
    end

    # A fresh empty bind Array, typed for every value a bind holds (nil,
    # Integer, Float, String, DB::Blob): seeded with one of each and
    # cleared, so it is the polymorphic Array even when every value pushed
    # later has the same type (NOTES rule 9). What Relation, Model and the
    # migration DSL start their bind lists from.
    # @return [Array<Object>]
    # @api private
    def self.empty_binds
      out = [nil, 0, 0.0, "", DB::Blob.new("")]
      out.clear
      out
    end

    # `text` with `\`, `%` and `_` escaped by a backslash, for a LIKE
    # pattern written with `ESCAPE '\'`. Relation#where_like wraps it in
    # `%...%`; a prefix search writes its own pattern:
    # @example
    #   pattern = Cybertrain::Cast.like_escape(params[:q]) + "%"
    #   Article.all.where_sql("title LIKE ? ESCAPE '\\'", [pattern])
    # @param text [String]
    # @return [String]
    # @api public
    def self.like_escape(text)
      s = text.to_s # NOTES rule 62: a boxed String argument (request data)
      out = +""
      i = 0
      n = s.bytesize
      start = 0
      while i < n
        b = s.getbyte(i)
        # 92 `\`, 37 `%`, 95 `_`: ASCII bytes, so the byteslice boundaries
        # around them are character boundaries.
        if b == 92 || b == 37 || b == 95
          out << s.byteslice(start, i - start) if i > start
          out << "\\"
          start = i
        end
        i += 1
      end
      out << s.byteslice(start, n - start) if n > start
      out
    end

    # A fresh empty Hash typed String => any value, what {Cast.hash}
    # returns for a value that is not a Hash. Seeded with a value of every
    # scalar type (NOTES rules 9 and 46), so `spinel --emit-rbs` reads it as
    # `Hash[String, untyped]` rather than an empty literal's guess.
    # @return [Hash{String => Object}]
    # @api public
    def self.empty_hash
      h = { "" => [nil, 0, 0.0, "", true][0] }
      h.delete("")
      h
    end

    # What a generated model's json attribute ivar holds between load_row
    # and the first read of the column: that read parses the stored text
    # (docs/design.md D42, amended for issue #358). Compared by identity
    # (`equal?`), so an assigned `{}` is never taken for it; nothing writes
    # into it.
    # @api private
    JSON_PENDING = empty_hash

    # A fresh empty Array of any values ({Cast.array}'s fallback), seeded
    # like {Cast.empty_hash}.
    # @return [Array<Object>]
    # @api public
    def self.empty_array
      a = [[nil, 0, 0.0, "", true][0]]
      a.clear
      a
    end

    # Narrows a parsed JSON value (or any polymorphic one) to a Hash: its
    # pairs, keys through to_s, copied into a fresh {Cast.empty_hash}, or
    # that empty Hash when `v` is not a Hash. A copy, not `v` itself: the
    # copy is typed `Hash[String, untyped]` for the compiler, where handing
    # back the boxed `v` leaves every later call on it on the slow path.
    # It is shallow (nested containers are shared).
    # @example
    #   doc = Cybertrain::Cast.hash(JSON.parse(body))
    #   tags = Cybertrain::Cast.array(doc["tags"])
    # @param v [Object]
    # @return [Hash{String => Object}]
    # @api public
    def self.hash(v)
      out = empty_hash
      case v
      when Hash then v.each { |k, x| out[k.to_s] = x }
      end
      out
    end

    # {Cast.hash} for a nullable json column: nil for nil and blank text; a
    # String is JSON text, parsed and then narrowed by {Cast.hash} (a
    # non-object root or invalid JSON is `{}`, no exception); any other
    # value goes to {Cast.hash} as it is.
    # @example
    #   meta = Cybertrain::Cast.hash_or_nil(row["meta"])
    # @param v [String, Hash, nil]
    # @return [Hash{String => Object}, nil]
    # @api public
    def self.hash_or_nil(v)
      case v
      when nil then nil
      when String
        text = v.to_s
        blank_text?(text) ? nil : hash(parse_json(text))
      else hash(v)
      end
    end

    # The JSON value `text` holds, whatever its root: a Hash, an Array, a
    # String, an Integer, a Float, true, false or nil (JSON `null`); nil
    # too for nil, `""` and text that is not JSON. The value is boxed, as
    # every parsed JSON value is: narrow it with {Cast.array}, {Cast.hash},
    # {Cast.int} or {Cast.str}. With a json column's `<column>_before_type_cast`
    # it reads a stored value whose root is not an object (D160).
    # @example
    #   tags = Cybertrain::Cast.array(Cybertrain::Cast.json_value(event.meta_before_type_cast))
    # @param text [String, nil]
    # @return [Object]
    # @api public
    def self.json_value(text)
      return nil if text.nil?

      s = text.to_s
      s.empty? ? nil : parse_json(s)
    end

    # What a json column's reader parses its stored text into (D160): the
    # object's Hash ({Cast.hash}), `{}` for nil or `""`, and {JSON_PENDING}
    # for text whose root is not an object (an Array, a scalar, text that
    # is not JSON). The reader keeps such a column unread, so `save` writes
    # its text back and `<column>_before_type_cast` answers it.
    # @param text [String, nil]
    # @return [Hash{String => Object}]
    # @api private
    def self.lazy_json_hash(text)
      return empty_hash if text.nil?

      s = text.to_s
      return empty_hash if s.empty?

      object_or_pending(parse_json(s))
    end

    # {Cast.lazy_json_hash} for a nullable column: nil for nil and `""`.
    # @param text [String, nil]
    # @return [Hash{String => Object}, nil]
    # @api private
    def self.lazy_json_hash_or_nil(text)
      return nil if text.nil?

      s = text.to_s
      return nil if s.empty?

      object_or_pending(parse_json(s))
    end

    # A parsed JSON value's Hash ({Cast.hash}), or {JSON_PENDING} when it
    # is not a Hash.
    def self.object_or_pending(v)
      case v
      when Hash then hash(v)
      else JSON_PENDING
      end
    end

    # JSON.parse of `text`, nil when it is not JSON or is nested too
    # deeply: StandardError includes JSON::ParserError and
    # JSON::NestingError (test/cast_types.rb sends both through).
    def self.parse_json(text)
      JSON.parse(text)
    rescue StandardError
      nil
    end

    # A json column's stored text: `JSON.generate` of a Hash, nil for nil
    # (SQL NULL); any other value is narrowed by {Cast.hash} first (`{}`).
    # @param v [Hash, nil]
    # @return [String, nil]
    # @api public
    def self.json_text(v)
      case v
      when nil then nil
      when Hash then JSON.generate(v)
      else JSON.generate(hash(v))
      end
    end

    # What a generated model's to_row writes for a json column: `text`,
    # the cell as it was read, while the column has not been read since
    # (`v` is {JSON_PENDING}), so saving a record never parses a column
    # nobody read; else {Cast.json_text} of `v`.
    # @param v [Hash, nil]
    # @param text [String, nil]
    # @return [String, nil]
    # @api private
    def self.pending_json_text(v, text)
      return text if v.equal?(JSON_PENDING)

      json_text(v)
    end

    # A decimal value rounded to the column's scale: `v` as a Float, rounded
    # half away from zero on its decimal digits; a negative scale (none
    # declared) and a non-finite value (`"1e999"`) are left as they are.
    # The contract of a decimal column is docs/design.md D73.
    # @example
    #   Cast.round_scale("1.005", 2)  # => 1.01
    #   Cast.round_scale(2.6, 0)      # => 3.0
    # @param v [Float, Integer, String]
    # @param scale [Integer]
    # @return [Float]
    # @api public
    def self.round_scale(v, scale)
      f = float(v)
      (scale < 0 || !f.finite?) ? f : round_digits(f, scale)
    end

    # {Cast.round_scale} for a nullable decimal column: nil (and `""`, an
    # empty form field) stay nil, so an unset value is stored as NULL,
    # never 0.0; anything else is {Cast.float_or_nil}'s Float rounded to
    # `scale`.
    # @param v [Float, Integer, String, nil]
    # @param scale [Integer]
    # @return [Float, nil]
    # @api public
    def self.round_scale_or_nil(v, scale)
      f = float_or_nil(v)
      return nil if f.nil?

      (scale < 0 || !f.finite?) ? f : round_digits(f, scale)
    end

    # A finite Float rounded to `scale` fractional digits on the digits of
    # its shortest decimal text (`Float#to_s`), half away from zero, as the
    # number helpers round and as Rails' `BigDecimal(float.to_s).round`
    # does. Not `Float#round`: it rounds the binary product, and under
    # Spinel 2026.11.04 that sent 1.005 to 1.0 where CRuby answers 1.01
    # (spikes/NOTES.md rule 100); beyond 15 significant digits it also
    # moved a value that already had `scale` digits (123456789012345.67
    # became ...69 under both). A value with no more than `scale`
    # fractional digits comes back as it is.
    # @api private
    def self.round_digits(f, scale)
      d = NumberHelper.parse_text(f.to_s)
      return f if d.nil? || d.places <= scale

      NumberHelper.render_fixed(NumberHelper.round_places(d, scale), scale, "", ".", false).to_f
    end

    # The longest text {Cast.minor_units} reads, in bytes: far above any
    # amount, and a bound on the work a request's text can ask for.
    MAX_AMOUNT_BYTES = 100

    # 2**63 - 1, the largest amount {Cast.minor_units} answers, as text.
    MAX_INTEGER_TEXT = "9223372036854775807"

    # An amount as an Integer of minor units, `scale` decimal digits below
    # the major unit (dollars 2, yen 0, dinars 3): what a form field holds
    # for an integer money column. It works on the decimal digits of the
    # text (a Float's or an Integer's `to_s`), never on a Float, and rounds
    # as {Cast.round_scale} does, half away from zero.
    #
    # nil when `v` is no such amount, so that request input never raises and
    # never becomes a wrong one: nil, `""`, text that is not one number as a
    # whole (`"abc"`, `"1,999"`, `"12.5 dollars"`; ASCII space around it and
    # an exponent are accepted) or is longer than 100 bytes, NaN,
    # Infinity, any other type, and an amount whose minor units do not fit
    # in 64 bits (docs/design.md D224).
    # @example
    #   Cast.minor_units("19.99", 2)  # => 1999
    #   Cast.minor_units("1980", 0)   # => 1980
    #   Cast.minor_units("1,999", 2)  # => nil
    # @param v [String, Integer, Float, nil]
    # @param scale [Integer] 0 to 100
    # @return [Integer, nil]
    # @raise [ArgumentError] when scale is out of range (a programmer error)
    # @api public
    def self.minor_units(v, scale)
      NumberHelper.check_places("scale", scale)
      text = ""
      case v
      when Integer then text = v.to_s
      when Float then text = v.to_s
      when String then text = trim_ascii_space(v.to_s)
      end
      return nil if text.empty? || text.bytesize > MAX_AMOUNT_BYTES

      d = NumberHelper.parse_text(text)
      return nil if d.nil?

      minor_units_integer(NumberHelper.round_places(d, scale), scale)
    end

    # The Integer `d` is once its decimal point is moved `scale` digits to
    # the right (`d` has no digit beyond that), nil past 2**63 - 1 either
    # side of zero: `to_i` raises there (NOTES rule 25).
    def self.minor_units_integer(d, scale)
      return 0 if d.digits.empty?

      width = d.point + scale
      return nil if width > MAX_INTEGER_TEXT.length

      text = d.digits.ljust(width, "0")
      return nil if width == MAX_INTEGER_TEXT.length && text > MAX_INTEGER_TEXT

      n = text.to_i
      d.negative ? -n : n
    end

    # `text` without the ASCII space, tab, CR and LF around it, on bytes:
    # CRuby's `strip` raises on some text that is not valid UTF-8.
    def self.trim_ascii_space(text)
      first = 0
      last = text.bytesize
      first += 1 while first < last && ascii_space?(text.getbyte(first))
      last -= 1 while last > first && ascii_space?(text.getbyte(last - 1))
      text.byteslice(first, last - first)
    end

    def self.ascii_space?(byte)
      byte == 32 || byte == 9 || byte == 10 || byte == 13
    end

    # A NOT NULL json column's value as a Hash: a Hash's pairs (keys
    # through to_s, {Cast.hash}'s typed copy); a String is the stored JSON
    # text, parsed and then narrowed by {Cast.hash}, so an object root is
    # its Hash and an array or scalar root, invalid JSON or `""` is `{}`
    # (a corrupt cell does not take the row down); anything else is `{}`.
    # {Cast.hash} alone would read the stored text as `{}`.
    # @example
    #   meta = Cybertrain::Cast.json_hash(row["meta"])
    # @param v [String, Hash, nil]
    # @return [Hash{String => Object}]
    # @api public
    def self.json_hash(v)
      case v
      when String
        text = v.to_s
        text.empty? ? empty_hash : hash(parse_json(text))
      else hash(v)
      end
    end

    # {Cast.hash} for Arrays: `v`'s elements in a fresh {Cast.empty_array},
    # or that empty Array when `v` is not an Array.
    # @param v [Object]
    # @return [Array<Object>]
    # @api public
    def self.array(v)
      out = empty_array
      case v
      when Array then v.each { |x| out << x }
      end
      out
    end
  end
end
