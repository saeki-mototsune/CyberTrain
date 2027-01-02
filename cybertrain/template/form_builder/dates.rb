# Cybertrain::FormBuilder's f.date_select, f.datetime_select and f.time_select:
# one <select> for each part of a date or a time, named <attr>(1i) (year) to
# (6i) (second), as Rails names them. Params#permit puts the parts together
# again (D150).
require "cybertrain/template/form_builder"
require "cybertrain/i18n"

module Cybertrain
  class FormBuilder
    # The parts in the order of their numbers.
    DATE_PARTS = %w[year month day hour minute second].freeze
    DATE_SELECT_KEYS = %w[
      start_year end_year max_years_allowed include_blank prompt selected default order disabled use_hidden
      discard_year discard_month discard_day discard_hour discard_minute include_seconds ignore_date
      use_month_numbers use_two_digit_numbers use_short_month add_month_numbers use_month_names
      minute_step start_hour end_hour ampm with_css_classes date_separator datetime_separator time_separator
    ].freeze

    # What those of Rails read and these do not.
    DATE_REFUSED_KEYS = %w[year_format day_format month_format_string discard_second discard_type field_name
                           include_position prefix locale tag].freeze

    # [year, month, day, hour, minute, second] of a Date, a Time or a
    # "YYYY-MM-DD[ HH:MM[:SS]]" String, six times -1 for anything else (nil,
    # or a String that is not one).
    def self.date_numbers(value)
      case value
      when Time then return [value.year, value.month, value.day, value.hour, value.min, value.sec]
      when Date then return [value.year, value.month, value.day, 0, 0, 0]
      when String
        whole = FormBuilder.whole_time(value)
        time = whole.empty? ? nil : Cast.parse_time(whole)
        return FormBuilder.date_numbers(time) unless time.nil?
      end
      [-1, -1, -1, -1, -1, -1]
    end

    # The names of the parts in the Hash of `selected:`, as Rails reads it.
    CHOSEN_PARTS = %w[year month day hour min sec].freeze

    # `selected:` as such numbers: a date, a Hash of its parts by their names
    # as Symbols, or a number that every part has.
    def self.chosen_numbers(given)
      out = [-1, -1, -1, -1, -1, -1]
      case given
      when nil then return out
      when Time, Date, String, SafeString then return FormBuilder.date_numbers(given)
      when Integer, Float
        number = FormBuilder.whole_number(given)
        CHOSEN_PARTS.each_with_index { |_name, i| out[i] = number }
        # There is no year 0.
        out[0] = -1 if number == 0
        return out
      when Hash
        given.each_key do |key|
          next unless key.is_a?(Symbol)

          at = CHOSEN_PARTS.index("#{key}")
          out[at] = FormBuilder.whole_number(given[key]) unless at.nil?
          if at == 0 && FormBuilder.text?(given[key])
            raise ArgumentError, "selected: takes year as a whole number, not #{given[key]}"
          end
        end
        return out
      end
      raise ArgumentError, "selected: takes a date, a time, a Hash of its parts or a number"
    end

    # A number that a part can have, -1 for a fraction or what is no number,
    # which select nothing.
    def self.whole_number(given)
      case given
      when Integer then return given
      when Float
        number = given.to_i
        return number if given == number.to_f
      end
      -1
    end

    def self.text?(given)
      case given
      when String, SafeString then true
      else false
      end
    end

    # 7 -> "07".
    def self.two_digits(n)
      n < 10 ? "0#{n}" : n.to_s
    end

    # 13 -> "01 PM".
    def self.twelve_hours(n)
      hour = n % 12
      "#{FormBuilder.two_digits(hour == 0 ? 12 : hour)} #{n < 12 ? "AM" : "PM"}"
    end

    private

    # f.date_select(:born_on, options, attributes) and the other two. The
    # parts selected are the attribute's, or those of `selected:`; of an empty
    # one now, or `default:`, and none with `include_blank:` or `prompt:`.
    # time_select keeps the date in hidden fields, unless `ignore_date: true`.
    def date_time_select(method, date, time, args, kwargs)
      none = Cast.empty_hash
      raise ArgumentError, "wrong number of arguments for '#{method}' (given 0, expected 1)" if args.empty?
      raise ArgumentError, "#{method} takes the attribute, its options and its attributes" if args.size > 3
      raise ArgumentError, "#{method} takes its attributes once" if args.size == 3 && !kwargs.empty?

      options = kwargs
      attributes = none
      if args.size > 1
        options = Template::HelperOptions.named(args[1])
        attributes = args.size == 3 ? args[2] : kwargs
      end
      DATE_REFUSED_KEYS.each { |key| raise ArgumentError, "#{method} does not take #{key}:" if options.key?(key) }
      parts = FormBuilder.choice_parts(options, attributes, DATE_SELECT_KEYS)
      read = parts[0]
      attrs = parts[1]
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      refuse_attrs!(method, attrs)
      settle_id!(attrs, "id", "")
      numbers = date_shown(read, sym)
      return marked(time_parts(attr, read, attrs, numbers), sym) unless date

      marked(date_parts(attr, read, attrs, numbers, time), sym)
    end

    # The numbers of the parts that are selected.
    def date_shown(read, sym)
      return FormBuilder.chosen_numbers(read["selected"]) if read.key?("selected")

      numbers = FormBuilder.date_numbers(read_value(sym))
      return numbers if numbers[0] >= 0 || FormBuilder.on?(read["include_blank"]) || FormBuilder.on?(read["prompt"])

      now = FormBuilder.date_numbers(Clock.now)
      given = read["default"]
      case given
      when nil then return now
      when Hash
        named = Template::HelperOptions.named(given)
        named["minute"] = named["min"] if named.key?("min")
        named["second"] = named["sec"] if named.key?("sec")
        DATE_PARTS.each_with_index do |name, i|
          now[i] = FormBuilder.value_text(named[name]).to_i unless named[name].nil?
        end
        return now
      end
      FormBuilder.date_numbers(given)
    end

    # The selects of a date, and of its time where time says so.
    def date_parts(attr, read, attrs, numbers, time)
      order = date_order(read)
      gone = { "" => false }
      DATE_PARTS.each { |name| gone[name] = FormBuilder.on?(read["discard_#{name}"]) }
      gone["year"] = true unless order.include?("year")
      gone["month"] = true unless order.include?("month")
      gone["day"] = true if gone["month"] || !order.include?("day")
      gone["minute"] = true if gone["hour"]
      gone["second"] = true if gone["minute"] || !FormBuilder.on?(read["include_seconds"])
      numbers[2] = 1 if gone["day"] && numbers[2] >= 0
      %w[day month year].each { |name| order.unshift(name) unless order.include?(name) }
      order.concat(%w[hour minute second]) if time && !gone["hour"]
      parts_html(attr, read, attrs, numbers, order, gone)
    end

    # The selects of a time, behind its date in hidden fields.
    def time_parts(attr, read, attrs, numbers)
      gone = { "year" => true, "month" => true, "day" => true, "hour" => FormBuilder.on?(read["discard_hour"]),
               "minute" => FormBuilder.on?(read["discard_minute"]),
               "second" => !FormBuilder.on?(read["include_seconds"]) }
      order = Array.new(0) { "" }
      order.concat(%w[year month day]) unless FormBuilder.on?(read["ignore_date"])
      order.concat(%w[hour minute])
      order << "second" unless gone["second"]
      parts_html(attr, read, attrs, numbers, order, gone)
    end

    # The order of `order:`, else the locale's.
    def date_order(read)
      given = read["order"]
      given = I18n.translate_list("date.order") if given.nil?
      FormBuilder.text_list(given)
    end

    def parts_html(attr, read, attrs, numbers, order, gone)
      first = order.find { |name| !gone[name] }.to_s
      out = +""
      order.each do |name|
        out << date_separator(name, read, gone) unless name == first
        out << date_part(attr, name, read, attrs, numbers, gone[name])
      end
      out
    end

    # What stands before a part that is not the first to be seen.
    def date_separator(name, read, gone)
      return "" if FormBuilder.on?(read["use_hidden"]) || gone[name]
      return FormBuilder.separator_html(read["date_separator"], "") if %w[year month day].include?(name)
      return FormBuilder.separator_html(read["time_separator"], " : ") unless name == "hour"

      gone["year"] && gone["day"] ? "" : FormBuilder.separator_html(read["datetime_separator"], " &mdash; ")
    end

    def self.separator_html(given, usual) = given.nil? ? usual : FormBuilder.html_text(given)

    # One part: its select, or a hidden field where it is left out.
    def date_part(attr, name, read, attrs, numbers, left_out)
      at = DATE_PARTS.index(name) || 0
      number = numbers[at]
      own = Cast.empty_hash
      field = "#{attr}(#{at + 1}i)"
      own["id"] = id_of__field("#{attr}_#{at + 1}i", attrs)
      own["name"] = name_of__field(field, attrs, false)
      if left_out || FormBuilder.on?(read["use_hidden"])
        return "" if name == "second" && !FormBuilder.on?(read["include_seconds"])

        number = 1 if number < 0 && at < 3
        own["type"] = "hidden"
        own["value"] = number < 0 ? nil : number
        own["autocomplete"] = "off"
        own["disabled"] = attrs["disabled"]
        own["disabled"] = true if FormBuilder.on?(read["disabled"])
        return "<input#{Html.tag_attributes(own)}>\n"
      end

      given = Template::HelperOptions.named(attrs)
      given["disabled"] = true if FormBuilder.on?(read["disabled"])
      given["class"] = part_class(name, read["with_css_classes"], given["class"]) if FormBuilder.on?(read["with_css_classes"])
      first = +""
      first << "<option value=\"\" label=\" \"></option>\n" if FormBuilder.on?(read["include_blank"])
      first << part_prompt(name, read["prompt"])
      "<select#{Html.tag_attributes_over(own, given, NAME_KEYS)}>\n#{first}#{part_options(name, read, number)}</select>\n"
    end

    # The classes of a part, behind those of the attributes: `with_css_classes:
    # true` is the part's name, a Hash has its own for each.
    def part_class(name, given, others)
      own = FormBuilder.spaced_text(name)
      case given
      when Hash
        mine = Template::HelperOptions.named(given)[name]
        return FormBuilder.spaced_text(others) if mine.nil?

        own = FormBuilder.spaced_text(mine)
      end
      others.nil? ? own : "#{FormBuilder.spaced_text(others)} #{own}"
    end

    # A value, or the items of a list with a space between them.
    def self.spaced_text(given)
      case given
      when Time then nil
      when Array
        texts = given.map { |item| FormBuilder.spaced_text(item) }
        return texts.join(" ")
      end
      FormBuilder.value_text(given)
    end

    # The prompt of a part: a text, a Hash of texts by part, or `true` for
    # datetime.prompts of the locale.
    def part_prompt(name, given)
      return "" unless FormBuilder.on?(given)

      text = given
      case given
      when Hash
        text = Template::HelperOptions.named(given)[name]
        return "\n" unless FormBuilder.on?(text)
      end
      case text
      when String, SafeString then nil
      else text = I18n.find_translation("datetime.prompts.#{name}") || name
      end
      "<option value=\"\">#{FormBuilder.html_text(text)}</option>\n"
    end

    def part_options(name, read, number)
      case "#{name}"
      when "year" then year_options(read, number)
      when "month" then month_options(read, number)
      when "day"
        two = FormBuilder.on?(read["use_two_digit_numbers"])
        day_options(two, number)
      when "hour"
        ampm = FormBuilder.on?(read["ampm"])
        clock_options(part_number(read["start_hour"], 0), part_number(read["end_hour"], 23), 1, number, ampm)
      when "minute" then clock_options(0, 59, part_number(read["minute_step"], 1), number, false)
      else clock_options(0, 59, 1, number, false)
      end
    end

    def part_number(given, usual) = given.nil? ? usual : FormBuilder.value_text(given).to_i

    def option_html(value, text, on)
      "<option value=\"#{value}\"#{" selected=\"selected\"" if on}>#{Html.escape(text)}</option>\n"
    end

    def day_options(two, number)
      out = +""
      (1..31).each { |day| out << option_html(day, two ? FormBuilder.two_digits(day) : day.to_s, day == number) }
      out
    end

    # Two digits in the value too.
    def clock_options(low, high, step, number, ampm)
      raise ArgumentError, "minute_step: must be 1 or more" if step < 1

      out = +""
      n = low
      while n <= high
        two = FormBuilder.two_digits(n)
        out << option_html(two, ampm ? FormBuilder.twelve_hours(n) : two, n == number)
        n += step
      end
      out
    end

    # Five years before the one selected to five after it, unless
    # `start_year:` and `end_year:` say others; downwards where the start is
    # the later one.
    def year_options(read, number)
      middle = number < 0 ? Clock.now.year : number
      first = part_number(read["start_year"], middle - 5)
      last = part_number(read["end_year"], middle + 5)
      if (last - first).abs > part_number(read["max_years_allowed"], 1000)
        raise ArgumentError, "start_year: and end_year: are too many years apart: max_years_allowed: takes more"
      end

      out = +""
      step = first < last ? 1 : -1
      year = first
      while step == 1 ? year <= last : year >= last
        out << option_html(year, year.to_s, year == number)
        year += step
      end
      out
    end

    def month_options(read, number)
      numbers = FormBuilder.on?(read["use_month_numbers"])
      two = FormBuilder.on?(read["use_two_digit_numbers"])
      both = FormBuilder.on?(read["add_month_numbers"])
      names = month_names(read)
      out = +""
      (1..12).each do |month|
        text = names[month].to_s
        if numbers then text = month.to_s
        elsif two then text = FormBuilder.two_digits(month)
        elsif both then text = "#{month} - #{text}"
        end
        out << option_html(month, text, month == number)
      end
      out
    end

    # The names of the months from the second place on.
    def month_names(read)
      given = read["use_month_names"]
      if FormBuilder.on?(given)
        names = FormBuilder.text_list(given)
        names.unshift("") if names.size < 13
        return names
      end
      I18n.translate_list(FormBuilder.on?(read["use_short_month"]) ? "date.abbr_month_names" : "date.month_names")
    end
  end
end
