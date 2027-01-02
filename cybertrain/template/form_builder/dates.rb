# Cybertrain::FormBuilder's f.date_select, f.datetime_select and f.time_select.
require "cybertrain/template/form_builder"

module Cybertrain
  class FormBuilder
    # Rails' month names, January first (date_select without
    # use_month_numbers:).
    MONTH_NAMES = %w[January February March April May June July August September October November December].freeze
    DATE_SELECT_KEYS = %w[start_year end_year include_blank discard_day use_month_numbers minute_step].freeze

    # [year, month, day, hour, minute] of a Date, a Time or a
    # "YYYY-MM-DD[ HH:MM]" / "YYYY-MM-DDTHH:MM" String; `now`'s for
    # anything else (nil, or a String that is not one).
    def self.date_parts(value, now)
      case value
      when Time then return [value.year, value.month, value.day, value.hour, value.min]
      when Date then return [value.year, value.month, value.day, 0, 0]
      when String
        if value.bytesize >= 10 && value.getbyte(4) == 45 && value.getbyte(7) == 45
          hour = value.bytesize >= 16 ? value.byteslice(11, 2).to_s.to_i : 0
          minute = value.bytesize >= 16 ? value.byteslice(14, 2).to_s.to_i : 0
          return [value.byteslice(0, 4).to_s.to_i, value.byteslice(5, 2).to_s.to_i, value.byteslice(8, 2).to_s.to_i,
                  hour, minute]
        end
      end
      [now.year, now.month, now.day, now.hour, now.min]
    end

    # 7 -> "07".
    def self.two_digits(n)
      n < 10 ? "0#{n}" : n.to_s
    end

    private

    # date_select / datetime_select / time_select: one select per part,
    # named <attr>(1i) (year) to (5i) (minute), as Rails names them;
    # Params#permit puts the parts back together (D150). time_select keeps
    # the date in hidden fields. The parts selected are the attribute's
    # (a Date, a Time or a "YYYY-MM-DD[ HH:MM]" String), else now.
    def date_time_select(method, date, time, args, kwargs)
      arity!(args, method, 1)
      bad = Array.new(0) { "" }
      kwargs.each_key { |k| bad << "#{k}:" unless DATE_SELECT_KEYS.include?(k) }
      raise ArgumentError, "#{method} does not take #{bad.join(", ")}" unless bad.empty?

      attr = FormBuilder.value_text(args[0])
      parts = FormBuilder.date_parts(read_value(attribute_sym(args, attr)), Clock.now)
      blank = kwargs["include_blank"] == true
      out = +""
      if date
        year = parts[0]
        first = kwargs["start_year"].nil? ? year - 5 : FormBuilder.value_text(kwargs["start_year"]).to_i
        last = kwargs["end_year"].nil? ? year + 5 : FormBuilder.value_text(kwargs["end_year"]).to_i
        years = Array.new(0) { ["", ""] }
        step = first <= last ? 1 : -1
        y = first
        loop do
          years << [y.to_s, y.to_s]
          break if y == last

          y += step
        end
        out << part_select(attr, 1, years, year.to_s, blank)
        out << "\n"
        months = Array.new(0) { ["", ""] }
        names = kwargs["use_month_numbers"] == true
        (1..12).each { |m| months << [names ? m.to_s : MONTH_NAMES[m - 1], m.to_s] }
        out << part_select(attr, 2, months, parts[1].to_s, blank)
        if kwargs["discard_day"] == true
          out << "\n<input type=\"hidden\" name=\"#{Html.escape(field_name("#{attr}(3i)"))}\" id=\"#{Html.escape(field_id(attr))}_3i\" value=\"1\" autocomplete=\"off\">"
        else
          days = Array.new(0) { ["", ""] }
          (1..31).each { |d| days << [d.to_s, d.to_s] }
          out << "\n" << part_select(attr, 3, days, parts[2].to_s, blank)
        end
      else
        (1..3).each do |i|
          out << "<input type=\"hidden\" name=\"#{Html.escape(field_name("#{attr}(#{i}i)"))}\" id=\"#{Html.escape(field_id(attr))}_#{i}i\" value=\"#{parts[i - 1]}\" autocomplete=\"off\">\n"
        end
      end
      if time
        out << "\n &mdash; " if date
        hours = Array.new(0) { ["", ""] }
        (0..23).each { |h| hours << [FormBuilder.two_digits(h), FormBuilder.two_digits(h)] }
        out << part_select(attr, 4, hours, FormBuilder.two_digits(parts[3]), blank)
        out << "\n : "
        step = kwargs["minute_step"].nil? ? 1 : FormBuilder.value_text(kwargs["minute_step"]).to_i
        step = 1 if step < 1
        minutes = Array.new(0) { ["", ""] }
        m = 0
        while m < 60
          minutes << [FormBuilder.two_digits(m), FormBuilder.two_digits(m)]
          m += step
        end
        out << part_select(attr, 5, minutes, FormBuilder.two_digits(parts[4]), blank)
      end
      SafeString.of(out)
    end

    # One part's <select>: options are [text, value] pairs.
    def part_select(attr, index, options, selected, blank)
      id = Html.escape("#{field_id(attr)}_#{index}i")
      out = +"<select id=\"#{id}\" name=\"#{Html.escape(field_name("#{attr}(#{index}i)"))}\">\n"
      out << "<option value=\"\" label=\" \"></option>\n" if blank
      options.each do |pair|
        sel = pair[1] == selected ? " selected=\"selected\"" : ""
        out << "<option value=\"#{Html.escape(pair[1])}\"#{sel}>#{Html.escape(pair[0])}</option>\n"
      end
      out << "</select>"
      out
    end
  end
end
