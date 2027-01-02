# The methods of Ranges, regular expressions and their matches that
# Cybertrain::Template::Interpreter answers, and those of a String that take
# one (docs/guide/template-language.md).
module Cybertrain
  module Template
    class Interpreter
      private

      # --- ranges ---------------------------------------------------------------------

      # The items `each` and the Array methods go over.
      def range_items(r, node)
        low = r.begin
        high = r.end
        out = []
        case low
        when Integer
          fail_at(node, "cannot convert endless range to an array") if high.nil?
          last = range_last(high, r.exclude_end?, node)
          i = low
          while i <= last
            out << i
            i += 1
          end
          return out
        when String
          case high
          when String
            low.upto(high, r.exclude_end?) { |text| out << text }
            return out
          end
          fail_at(node, "cannot convert endless range to an array")
        end
        fail_at(node, "can't iterate from #{type_name(low)}")
        out
      end

      # The last Integer of a Range that starts with one.
      def range_last(high, exclusive, node)
        case high
        when Integer then return exclusive ? high - 1 : high
        when Float
          fail_at(node, "cannot convert endless range to an array") if high.infinite? || high.nan?
          whole = high.floor
          return exclusive && whole.to_f == high ? whole - 1 : whole
        end
        fail_at(node, "can't iterate to #{type_name(high)}")
        0
      end

      def range_cover?(r, value)
        low = r.begin
        high = r.end
        unless low.nil?
          c = order(low, value)
          return false if c.nil? || c > 0
        end
        return true if high.nil?

        c = order(value, high)
        return false if c.nil?

        r.exclude_end? ? c < 0 : c <= 0
      end

      # A Range of text includes what `each` would give: "bb" is not in
      # "a".."z", though it lies between the two.
      def range_include?(r, value, node)
        low = r.begin
        high = r.end
        case low
        when String
          fail_at(node, "cannot determine inclusion in beginless/endless ranges") if high.nil?
          return array_method(range_items(r, node), :include?, "include?", list_of(value), node)
        when nil
          case high
          when String then fail_at(node, "cannot determine inclusion in beginless/endless ranges")
          end
        end
        range_cover?(r, value)
      end

      def range_method(r, sym, name, args, node)
        unless args.empty?
          case sym
          when :begin, :end, :exclude_end?, :to_s, :to_a, :entries then no_args(args, node, name)
          when :include?, :member?, :cover?, :===, :step, :% then most_args(args, 1, node, name)
          end
        end
        case sym
        when :begin then r.begin
        when :end then r.end
        when :exclude_end? then r.exclude_end?
        when :include?, :member?, :cover?, :===
          fail_at(node, "wrong number of arguments for '#{name}'") if args.empty?
          sym == :include? || sym == :member? ? range_include?(r, args[0], node) : range_cover?(r, args[0])
        when :to_s then to_s_value(r)
        when :first
          return r.begin if args.empty? && !r.begin.nil?

          range_start(r, size_arg(args, node, name), node)
        when :last
          return r.end if args.empty? && !r.end.nil?
          return counted_range(r, sym, name, args, node) if integer_range?(r)

          array_method(range_items(r, node), sym, name, args, node)
        when :step, :% then range_step(r, args, node, name)
        when :each, :find_each, :size, :length, :count, :empty?, :any?, :none?, :min, :max, :sum, :take
          return counted_range(r, sym, name, args, node) if integer_range?(r)

          array_method(range_items(r, node), sym, name, args, node)
        else
          items = range_items(r, node)
          return items if sym == :to_a || sym == :entries

          array_method(items, sym, name, args, node)
        end
      end

      # The first count items, of an endless Range too.
      def range_start(r, count, node)
        return counted_range(r, :first, "first", list_of(count), node) if integer_range?(r)

        array_method(range_items(r, node), :take, "first", list_of(count), node)
      end

      # Every n-th of a Range, as an Array.
      def range_step(r, args, node, name)
        fail_at(node, "wrong number of arguments for '#{name}'") if args.empty?
        by = args[0]
        low = r.begin
        high = r.end
        case low
        when Integer
          case by
          when Integer
            count = step_count(r, by, node)
            fail_at(node, "cannot convert endless range to an array") if count < 0
            return numbers(count, low, by)
          end
        end
        float_step(r, low, high, by, node)
      end

      # How many steps of by a Range of Integers has, -1 for no end.
      def step_count(r, by, node)
        fail_at(node, "step can't be 0") if by == 0
        fail_at(node, "step can't be negative") if by < 0
        count = range_count(r, node)
        count < 0 ? -1 : (count + by - 1) / by
      end

      # As Ruby: the number of steps is worked out once, so that the last is not
      # lost to rounding.
      def float_step(r, low, high, by, node)
        from = float_of(low, node)
        to = float_of(high, node)
        unit = float_of(by, node)
        fail_at(node, "step can't be 0") if unit == 0.0
        fail_at(node, "step can't be negative") if unit < 0.0
        n = (to - from) / unit
        err = (from.abs + to.abs + (to - from).abs) / unit.abs * 2.220446049250313e-16
        err = 0.5 if err > 0.5
        out = []
        return out if to < from

        count = (n + err).floor
        count -= 1 if r.exclude_end? && count.to_f * unit + from >= to
        i = 0
        while i <= count
          value = i.to_f * unit + from
          out << (value > to ? to : value)
          i += 1
        end
        out
      end

      def float_of(value, node)
        case value
        when Integer then return value.to_f
        when Float then return value
        end
        fail_at(node, "can't iterate from #{type_name(value)}")
        0.0
      end

      # A block on a Range is one on the Array of its items.
      def range_block_method(r, sym, name, args, block, env, node)
        return number_loop(r, sym, args, block, env, node) if NUMBER_LOOPS.include?(sym) && integer_range?(r)

        case sym
        when :step, :%
          step_loop(r, args, block, env, node, name)
          r
        when :each, :each_with_index, :each_slice, :each_cons, :reverse_each
          array_block_method(range_items(r, node), sym, name, args, block, env, node, @no_args)
          r
        else array_block_method(range_items(r, node), sym, name, args, block, env, node, @no_args)
        end
      end

      def step_loop(r, args, block, env, node, name)
        by = args[0] if args.size == 1
        if integer_range?(r) && by.is_a?(Integer)
          return block_numbers(block, env, first_integer(r), by, step_count(r, by, node), false, 0, WANT_NONE)
        end
        most_args(args, 1, node, name)
        block_values(block, env, range_step(r, args, node, name), @no_args, WANT_NONE)
      end

      # --- regular expressions --------------------------------------------------------

      # `l =~ r`: where the match starts, or nil.
      def match_at(l, r, node)
        case l
        when nil then return nil
        when Regexp
          case r
          when nil then return nil
          when Symbol then return l =~ r.name
          when SafeString, String then return l =~ r.to_s
          end
          fail_at(node, "no implicit conversion of #{type_name(r)} into String")
        when SafeString, String
          case r
          when Regexp then return r =~ l.to_s
          end
          fail_at(node, "wrong argument type #{type_name(r)} (expected Regexp)")
        when Symbol
          case r
          when Regexp then return r =~ l.name
          end
        end
        undefined(node, "=~", type_name(l))
      end

      # Whether a regular expression matches value, as `===` and `when` ask.
      def regex_matches?(re, value)
        case value
        when SafeString, String then re.match?(value.to_s)
        when Symbol then re.match?(value.name)
        else false
        end
      end

      def regexp_method(re, sym, name, args, node)
        unless args.empty?
          case sym
          when :match?, :match then most_args(args, 1, node, name)
          when :source, :to_s, :options then no_args(args, node, name)
          end
        end
        case sym
        when :match?
          fail_at(node, "wrong number of arguments for 'match?'") if args.empty?
          return false if args[0].nil?

          re.match?(text_of(args, 0, node, name))
        when :match
          fail_at(node, "wrong number of arguments for 'match'") if args.empty?
          return nil if args[0].nil?

          re.match(text_of(args, 0, node, name))
        when :source then re.source
        when :to_s then re.to_s
        when :options then re.options
        else undefined(node, name, "Regexp")
        end
      end

      # string_arg, which a Symbol will do for too.
      def text_of(args, i, node, name)
        a = args.size > i ? args[i] : nil
        case a
        when Symbol then return a.name
        end
        string_arg(args, i, node, name)
      end

      def match_method(m, sym, name, args, node)
        unless args.empty?
          case sym
          when :[], :begin, :end then most_args(args, 1, node, name)
          when :to_a, :captures, :named_captures, :names, :pre_match, :post_match, :to_s, :size, :length
            no_args(args, node, name)
          end
        end
        case sym
        when :[]
          fail_at(node, "wrong number of arguments for '[]'") if args.empty?
          match_group(m, args[0], node)
        when :to_a then value_list(m.to_a)
        when :captures then value_list(m.captures)
        when :named_captures
          out = {}
          m.names.each { |group| out[group] = m[group] }
          out
        when :names then m.names
        when :pre_match then m.pre_match
        when :post_match then m.post_match
        when :to_s then m[0].to_s
        when :begin then m.begin(int_arg(args, 0, node, name))
        when :end then m.end(int_arg(args, 0, node, name))
        when :size, :length then m.to_a.size
        else undefined(node, name, "MatchData")
        end
      end

      def value_list(list)
        out = []
        list.each { |item| out << item }
        out
      end

      def match_group(m, key, node)
        case key
        when Integer then return m[key]
        when String, Symbol
          group = hash_key(key)
          fail_at(node, "undefined group name reference: #{group}") unless m.names.include?(group)
          return m[group]
        end
        fail_at(node, "no implicit conversion of #{type_name(key)} into Integer")
      end

      # --- Strings --------------------------------------------------------------------

      # The String methods whose argument may be a regular expression.
      def string_pattern_method(s, sym, name, args, node)
        case sym
        when :split
          most_args(args, 2, node, name)
          return string_split(s, args, node)
        when :[]
          return index(s, args[0], node) if args.size == 1
          return index_pair(s, args[0], args[1], node) if args.size == 2
        when :sub, :gsub
          unknown_call(node, "wrong number of arguments for '#{name}'") unless args.size == 2
          return string_replace(s, args[0], string_arg(args, 1, node, name), sym == :gsub, node, name)
        end
        unknown_call(node, "wrong number of arguments for '#{name}'") unless args.size == 1
        pattern = args[0]
        return match_at(s, pattern, node) if sym == :=~
        return s == to_s_value(pattern) if sym == :===

        case pattern
        when Regexp
          return s.match?(pattern) if sym == :match?
          return s.match(pattern) if sym == :match

          return scan_items(s, pattern)
        end
        text = string_arg(args, 0, node, name)
        return literal_scan(s, text) if sym == :scan

        made = pattern_of(text, node)
        sym == :match? ? s.match?(made) : s.match(made)
      end

      # `"a.c".match?("a.")`: the text is a regular expression.
      def pattern_of(text, node)
        made = INode::NO_REGEX
        message = ""
        begin
          made = Regexp.new(text)
        rescue RegexpError => e
          message = e.message
        end
        fail_at(node, "bad regular expression: #{message}") unless message.empty?
        made
      end

      def scan_items(s, pattern)
        out = []
        s.scan(pattern).each do |found|
          case found
          when Array then out << value_list(found)
          else out << found
          end
        end
        out
      end

      def literal_scan(s, text)
        out = []
        s.scan(text).each { |found| out << found }
        out
      end

      def string_replace(s, pattern, text, all, node, name)
        case pattern
        when Regexp then return all ? s.gsub(pattern, text) : s.sub(pattern, text)
        end
        what = string_arg(list_of(pattern), 0, node, name)
        all ? s.gsub(what, text) : s.sub(what, text)
      end

      def string_split(s, args, node)
        limit = args.size > 1 ? int_arg(args, 1, node, "split") : 0
        return s.split(" ", limit) if args.empty? || args[0].nil?

        pattern = args[0]
        case pattern
        when Regexp then return s.split(pattern, limit)
        end
        s.split(string_arg(args, 0, node, "split"), limit)
      end

      # Only `sub` and `gsub` take a block.
      def string_block_method(recv, sym, name, args, block, env, node)
        case sym
        when :sub, :gsub
          return replace_matches(recv.to_s, sym, name, args, block, env, node) if args.size == 1
        end
        call_method(recv, sym, name, args, @no_kwargs, nil, env, node)
        no_block(node, type_name(recv), name)
      end

      # `s.gsub(/o/) { |m| m.upcase }`: the block gets each match, and its value
      # takes the match's place.
      def replace_matches(s, sym, name, args, block, env, node)
        given = args[0]
        pattern = INode::NO_REGEX
        case given
        when Regexp then pattern = given
        else pattern = Regexp.new(Regexp.escape(string_arg(args, 0, node, name)))
        end
        found = []
        starts = Array.new(0) { 0 }
        at = 0
        while at <= s.length
          m = pattern.match(s, at)
          break if m.nil?

          found << m[0].to_s
          starts << m.begin(0)
          at = m.end(0) > m.begin(0) ? m.end(0) : m.end(0) + 1
          break if sym == :sub
        end
        replaced(s, found, starts, block_values(block, env, found, @no_args, WANT_VALUES))
      end

      def replaced(s, found, starts, values)
        out = +""
        at = 0
        i = 0
        while i < found.size
          from = starts[i]
          out << s[at, from - at].to_s
          out << to_s_value(values[i])
          at = from + to_s_value(found[i]).length
          i += 1
        end
        out << s[at, s.length - at].to_s
        "#{out}"
      end

      # `s[key]` of a String.
      def string_index(s, key, node)
        case key
        when Integer then return s[key]
        when SafeString, String then return s.include?(key.to_s) ? key.to_s : nil
        when Regexp then return s[key]
        when Range
          from = range_bound(key.begin, 0, node)
          to = range_bound(key.end, -1, node)
          return key.exclude_end? && !key.end.nil? ? s[from...to] : s[from..to]
        end
        fail_at(node, "no implicit conversion of #{type_name(key)} into Integer")
      end

      def array_slice(list, range, node)
        from = range_bound(range.begin, 0, node)
        to = range_bound(range.end, -1, node)
        range.exclude_end? && !range.end.nil? ? list[from...to] : list[from..to]
      end

      def range_bound(value, open, node)
        case value
        when nil then return open
        when Integer then return value
        end
        fail_at(node, "no implicit conversion of #{type_name(value)} into Integer")
        0
      end

      def index_number(value, node)
        fail_at(node, "no implicit conversion of nil into Integer") if value.nil?
        range_bound(value, 0, node)
      end

      # recv[first, second]
      def index_pair(recv, first, second, node)
        case recv
        when Closure
          args = []
          args << first
          args << second
          return call_closure(recv, args, node)
        when Array then return recv[index_number(first, node), index_number(second, node)]
        when SafeString, String
          case first
          when Regexp
            case second
            when Integer then return recv.to_s[first, second]
            when String, Symbol
              m = first.match(recv.to_s)
              return m.nil? ? nil : match_group(m, second, node)
            end
          end
          return recv.to_s[index_number(first, node), index_number(second, node)]
        end
        undefined(node, "[]", type_name(recv))
      end
    end
  end
end
