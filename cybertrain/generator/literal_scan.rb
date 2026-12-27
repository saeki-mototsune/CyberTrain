require "cybertrain/generator/closure_lift"
require "cybertrain/generator/controller_scan"

module Cybertrain
  module Gen
    # A value gen reads in a declaration's text without running it.
    # literal_kind: :string, :symbol, :integer, :float, :true, :false, :nil,
    # :list or :hash; literal_text: a String's or a Symbol's text, a number's
    # digits; literal_items: a list's items or a Hash's values, literal_keys
    # the Hash's keys.
    class LiteralValue
      attr_reader :literal_kind, :literal_text, :literal_items, :literal_keys

      def initialize(kind, text)
        @literal_kind = kind
        @literal_text = text
        @literal_items = Array.new(0) { LiteralValue.new(:nil, "") }
        @literal_keys = Array.new(0) { LiteralValue.new(:nil, "") }
      end

      def self.none = Array.new(0) { LiteralValue.new(:nil, "") }

      # A String or a Symbol, which name the same thing in a declaration.
      def names? = @literal_kind == :string || @literal_kind == :symbol

      def pair(key, value)
        k = 0
        k += 1 while k < @literal_keys.size && !@literal_keys[k].same?(key)
        if k < @literal_keys.size
          @literal_items[k] = value
        else
          @literal_keys << key
          @literal_items << value
        end
        nil
      end

      def same?(other) = @literal_kind == other.literal_kind && @literal_text == other.literal_text

      # The value as Ruby, for the generated files.
      def to_ruby
        case @literal_kind
        when :string then LiteralValue.quoted(@literal_text)
        when :symbol then @literal_text.match?(/\A[A-Za-z_]\w*[?!]?\z/) ? ":#{@literal_text}" : ":#{LiteralValue.quoted(@literal_text)}"
        when :true, :false, :nil then @literal_kind.to_s
        when :list then "[#{@literal_items.map { |item| item.to_ruby }.join(", ")}]"
        when :hash
          pairs = Array.new(0) { "" }
          @literal_keys.each_with_index { |key, k| pairs << "#{key.to_ruby} => #{@literal_items[k].to_ruby}" }
          pairs.empty? ? "{}" : "{ #{pairs.join(", ")} }"
        else @literal_text
        end
      end

      def self.quoted(text) = "\"#{text.gsub(/["\\]|#(?=[{$@])/) { |found| "\\#{found}" }}\""
    end

    # Reads the literals of a model file: Symbols, Strings, numbers, lists,
    # Hashes, the constants of the class, of its concerns and of the classes
    # they name (`Device::ANDROID`), and the calls a declaration writes them
    # with, which answer the same whenever they run (`.freeze`,
    # `.index_by(&:itself)`, `.map(&:to_s)`, ...).
    class LiteralReader
      # file, source: where the text is from; others: [path, source] pairs in
      # which a constant is looked for after it (concerns, classes above).
      def initialize(file, source, others = Array.new(0) { ["", ""] })
        @file = file
        @source = source
        @others = others
        # The constants being read, for one that names itself.
        @open = Array.new(0) { "" }
      end

      # The value of tokens from...to; nil for what gen cannot read, whose
      # text is then in `unread`.
      def value_at(tokens, from, to)
        @unread = ""
        value_of(tokens, from, to)
      end

      # The value of a text of its own.
      def value_in(text)
        tokens = LiftTokens.new(@file, text)
        value_at(tokens, 0, tokens.token_words.size)
      end

      attr_reader :unread

      private

      def no_value(tokens, from, to)
        @unread = text_of(tokens, from, to) if @unread == ""
        nil
      end

      def text_of(tokens, from, to)
        return "" if to <= from

        a = tokens.from_of(from)
        tokens.plain_chars[a, tokens.to_of(to - 1) - a].join.gsub(/\s+/, " ").strip
      end

      def value_of(tokens, from, to)
        from += 1 while from < to && tokens.word(from) == "\n"
        to -= 1 while to > from && tokens.word(to - 1) == "\n"
        return no_value(tokens, from, to) if from >= to

        stop = primary_end(tokens, from, to)
        value = stop < 0 ? nil : primary(tokens, from, stop)
        return no_value(tokens, from, to) if value.nil?

        k = stop
        while k < to
          if tokens.word(k) == "\n"
            k += 1
            next
          end
          if tokens.word(k) == "+" || tokens.word(k) == "|"
            other = value_of(tokens, k + 1, to)
            lists = !other.nil? && value.literal_kind == :list && other.literal_kind == :list
            return no_value(tokens, from, to) unless lists

            return joined(value, other, tokens.word(k) == "|")
          end
          return no_value(tokens, from, to) unless tokens.word(k) == "." && k + 1 < to

          name = tokens.word(k + 1)
          k += 2
          given = -1
          if name == "to_h" && tokens.word(k) == "{" && value.literal_kind == :list
            value = pairs_of(value, tokens, k)
            return no_value(tokens, from, to) if value.nil?

            k = tokens.close_of(k) + 1
            next
          end
          if tokens.word(k) == "(" && tokens.joined?(k - 1)
            given = k + 1
            k = tokens.close_of(k)
            return no_value(tokens, from, to) if k < 0

            k += 1
          end
          value = called(value, name, tokens, given, k - 1)
          return no_value(tokens, from, to) if value.nil?
        end
        value
      end

      def joined(value, other, once)
        out = LiteralValue.new(:list, "")
        (value.literal_items + other.literal_items).each do |item|
          out.literal_items << item unless once && out.literal_items.any? { |x| x.same?(item) }
        end
        out
      end

      # What the call `.name(...)` answers, its argument the tokens
      # given...stop (given -1 for none); nil for one gen does not read.
      def called(value, name, tokens, given, stop)
        same = %w[freeze dup itself to_a].include?(name) || (name == "to_h" && value.literal_kind == :hash)
        return value if given < 0 && same
        return converted(value, name) if given < 0 && (name == "to_s" || name == "to_sym")

        by = ""
        if given >= 0
          return nil unless tokens.word(given) == "&" && tokens.word(given + 1) == ":" && stop == given + 3

          by = tokens.word(given + 2)
          return nil unless %w[itself to_s to_sym].include?(by)
        end
        if value.literal_kind == :hash
          return nil if by != ""

          out = LiteralValue.new(:list, "")
          return nil unless name == "keys" || name == "values"

          (name == "keys" ? value.literal_keys : value.literal_items).each { |item| out.literal_items << item }
          return out
        end
        return nil unless value.literal_kind == :list && by != "" && %w[map index_by index_with].include?(name)

        out = LiteralValue.new(name == "map" ? :list : :hash, "")
        value.literal_items.each do |item|
          made = by == "itself" ? item : converted(item, by)
          return nil if made.nil?

          if name == "map"
            out.literal_items << made
          else
            out.pair(name == "index_by" ? made : item, name == "index_by" ? item : made)
          end
        end
        out
      end

      # The list as the Hash of `.to_h { |x| [x, x.to_s] }`, token k its `{`.
      def pairs_of(list, tokens, k)
        name = tokens.word(k + 2)
        return nil unless tokens.word(k + 1) == "|" && tokens.word(k + 3) == "|" && tokens.word(k + 4) == "["

        stop = tokens.close_of(k + 4)
        parts = each_part(tokens, k + 5, stop)
        return nil unless parts.size == 2 && tokens.close_of(k) == stop + 1

        out = LiteralValue.new(:hash, "")
        list.literal_items.each do |item|
          two = parts.map do |part|
            by = part[1] == part[0] + 3 && tokens.word(part[0] + 1) == "." ? tokens.word(part[0] + 2) : ""
            by = "itself" if part[1] == part[0] + 1
            made = nil
            made = by == "itself" ? item : converted(item, by) if tokens.word(part[0]) == name && by != ""
            made
          end
          a = two[0]
          b = two[1]
          return nil if a.nil? || b.nil?

          out.pair(a, b)
        end
        out
      end

      def converted(value, name)
        return nil unless name == "to_s" || name == "to_sym"
        return nil unless value.names? || (value.literal_kind == :integer && name == "to_s")

        LiteralValue.new(name == "to_s" ? :string : :symbol, value.literal_text)
      end

      # The token after the value that starts at `from`, before its calls;
      # -1 for none gen reads.
      def primary_end(tokens, from, to)
        w = tokens.word(from)
        return tokens.close_of(from) + 1 if ["[", "{", "("].include?(w)
        return tokens.close_of(from + 2) + 1 if w == "%" && tokens.close_of(from + 2) > from
        return from + (tokens.word(from + 3) == "." && digits?(tokens.word(from + 2)) ? 4 : 2) if w == "-"
        return from + (string_at?(tokens, from + 1) ? 3 : 2) if w == ":"
        return string_at?(tokens, from) ? from + 2 : -1 if w == "\"" || w == "'"

        k = from
        k += 1 if w == "::"
        return -1 if k >= to

        if constant?(tokens.word(k))
          k += 2 while tokens.word(k + 1) == "::" && constant?(tokens.word(k + 2))
        elsif digits?(w) && tokens.word(k + 1) == "." && digits?(tokens.word(k + 2))
          k += 2
        end
        k + 1
      end

      # Whether tokens k and k + 1 are the quotes of a String without an
      # escape or a `#{...}`.
      def string_at?(tokens, k)
        quote = tokens.word(k)
        return false unless (quote == "\"" || quote == "'") && tokens.word(k + 1) == quote

        text = quoted_text(tokens, k)
        !text.include?("\\") && !text.include?("\#{")
      end

      def quoted_text(tokens, k)
        a = tokens.to_of(k)
        tokens.raw_chars[a, tokens.from_of(k + 1) - a].join
      end

      def constant?(word) = word != "" && word[0, 1].to_s >= "A" && word[0, 1].to_s <= "Z"

      def digits?(word) = word.match?(/\A\d[\d_]*\z/)

      def primary(tokens, from, stop)
        w = tokens.word(from)
        case w
        when "[" then list_of(tokens, from + 1, stop - 1)
        when "{" then hash_of(tokens, from + 1, stop - 1)
        when "(" then value_of(tokens, from + 1, stop - 1)
        when "%" then words_of(tokens, from, stop)
        when "\"", "'" then LiteralValue.new(:string, quoted_text(tokens, from))
        when ":"
          return nil unless tokens.joined?(from)

          LiteralValue.new(:symbol, stop == from + 3 ? quoted_text(tokens, from + 1) : tokens.word(from + 1))
        when "true" then LiteralValue.new(:true, "")
        when "false" then LiteralValue.new(:false, "")
        when "nil" then LiteralValue.new(:nil, "")
        else
          return constant_value(text_of(tokens, from, stop)) if constant?(w) || w == "::"

          number(text_of(tokens, from, stop))
        end
      end

      def number(text)
        digits = text.delete(" ").delete("_")
        return LiteralValue.new(:integer, digits.to_i.to_s) if digits.match?(/\A-?(?:0|[1-9]\d*)\z/)
        return LiteralValue.new(:integer, digits.delete_prefix("0x").to_i(16).to_s) if digits.match?(/\A0x\h+\z/)
        return LiteralValue.new(:integer, digits.delete_prefix("0b").to_i(2).to_s) if digits.match?(/\A0b[01]+\z/)
        return LiteralValue.new(:float, digits) if digits.match?(/\A-?\d+\.\d+\z/)

        nil
      end

      def words_of(tokens, from, stop)
        kind = tokens.word(from + 1)
        return nil unless kind == "w" || kind == "i"

        out = LiteralValue.new(:list, "")
        a = tokens.to_of(from + 2)
        tokens.raw_chars[a, tokens.from_of(stop - 1) - a].join.split.each do |word|
          return nil if word.include?("\\")

          out.literal_items << LiteralValue.new(kind == "w" ? :string : :symbol, word)
        end
        out
      end

      def list_of(tokens, from, to)
        out = LiteralValue.new(:list, "")
        each_part(tokens, from, to).each do |part|
          splat = tokens.word(part[0]) == "*"
          item = value_of(tokens, splat ? part[0] + 1 : part[0], part[1])
          return nil if item.nil? || (splat && item.literal_kind != :list)

          if splat
            item.literal_items.each { |x| out.literal_items << x }
          else
            out.literal_items << item
          end
        end
        out
      end

      def hash_of(tokens, from, to)
        out = LiteralValue.new(:hash, "")
        each_part(tokens, from, to).each do |part|
          a = part[0]
          if tokens.word(a) == "**"
            other = value_of(tokens, a + 1, part[1])
            return nil if other.nil? || other.literal_kind != :hash

            other.literal_keys.each_with_index { |key, k| out.pair(key, other.literal_items[k]) }
            next
          end
          at = a
          key = LiteralValue.new(:symbol, tokens.word(a))
          if tokens.label?(a)
            at = a + 2
          elsif string_at?(tokens, a) && tokens.word(a + 2) == ":" && tokens.joined?(a + 1)
            key = LiteralValue.new(:symbol, quoted_text(tokens, a))
            at = a + 3
          else
            at += 1 while at < part[1] && tokens.word(at) != "=>"
            found = value_of(tokens, a, at)
            return nil if found.nil?

            key = found
            at += 1
          end
          item = value_of(tokens, at, part[1])
          return nil if item.nil?

          out.pair(key, item)
        end
        out
      end

      # The [from, to] tokens of the parts between the commas.
      def each_part(tokens, from, to)
        parts = Array.new(0) { [0, 0] }
        k = from
        start = from
        while k <= to
          if k == to || tokens.word(k) == ","
            a = start
            a += 1 while a < k && tokens.word(a) == "\n"
            parts << [a, k] if a < k
            start = k + 1
          end
          k = k < to && tokens.close_of(k) > k ? tokens.close_of(k) + 1 : k + 1
        end
        parts
      end

      # The value the constant `name` is set to; nil when gen finds none.
      def constant_value(name)
        return nil if @open.include?(name)

        @open << name
        last = name.split("::").last.to_s
        value = nil
        places_of(name).each do |place|
          tokens = LiftTokens.new(place[0], place[1])
          k = assignment(tokens, last)
          next if k < 0

          stop = k + 2
          stop += 1 while stop < tokens.token_words.size && tokens.word(stop) == "\n"
          while stop < tokens.token_words.size
            break if tokens.word(stop) == ";" || (tokens.word(stop) == "\n" && tokens.ends_statement?(stop))

            stop = tokens.close_of(stop) > stop ? tokens.close_of(stop) + 1 : stop + 1
          end
          value = value_of(tokens, k + 2, stop)
          break
        end
        @open.pop
        value
      end

      # Where `name` may be set: the files of the class, or that of the class
      # the name starts with.
      def places_of(name)
        own = Array.new(0) { ["", ""] }
        words = name.delete_prefix("::").split("::")
        if words.size == 1
          own << [@file, @source]
          @others.each { |other| own << other }
          return own
        end
        path = ControllerScan.app_path(@file)
        root = @file[0, @file.size - path.size].to_s
        found = ModelLift.file_of(root, path, words[0, words.size - 1].join("::"))
        own << [found, File.read("#{root}#{found}")] if found != ""
        own
      end

      # The token of `NAME = ` least far to the right (a nested class's own
      # is further in), -1 for none, and for a constant whose value gen
      # cannot tell: set twice or in a branch, or changed in place.
      def assignment(tokens, name)
        return -1 if changed?(tokens, name, Array.new(0) { "" })

        best = -1
        indent = 0
        twice = false
        tokens.token_words.each_with_index do |w, k|
          next unless w == name && tokens.word(k - 1) != "::"
          next unless tokens.word(k + 1) == "=" && tokens.starts_line?(k)

          at = tokens.indent_on(tokens.line_of(tokens.from_of(k)))
          twice = true if best >= 0 && at == indent
          next if best >= 0 && at >= indent

          best = k
          indent = at
          twice = false
        end
        twice || (best >= 0 && !in_class_body?(tokens, best)) ? -1 : best
      end

      # Whether the class body changes what `name` holds, under that name
      # (`Post::KINDS` too) or another it gives it (`ALL = KINDS`).
      def changed?(tokens, name, seen)
        return false if seen.include?(name)

        seen << name
        tokens.token_words.each_with_index do |w, k|
          next unless w == name && (tokens.word(k - 1) != "::" || of_file?(tokens, tokens.word(k - 2)))
          return true if changed_at?(tokens, k) && !in_method?(tokens, k)

          from = k
          from -= 2 while tokens.word(from - 1) == "::"
          other = tokens.word(from - 2)
          alone = ["", "\n", ";"].include?(tokens.word(k + 1))
          next unless alone && tokens.word(from - 1) == "=" && SourceText.word_char?(other[0, 1].to_s)
          return true if changed?(tokens, other, seen)
        end
        false
      end

      # Whether the file opens a class or module of that name.
      def of_file?(tokens, name)
        tokens.token_words.each_with_index do |w, k|
          next unless (w == "class" || w == "module") && tokens.keyword?(k)

          i = k + 1
          i += 2 while tokens.word(i + 1) == "::"
          return true if tokens.word(i) == name
        end
        false
      end

      # The methods that change their receiver, beside those with a `!`.
      CHANGERS = %w[push append unshift prepend insert concat pop shift delete delete_at delete_if keep_if
                    clear replace fill store update compare_by_identity force_encoding].freeze

      # Whether the calls on the constant at token k change it, or what it
      # holds: `KINDS << :a`, `KINDS.reverse!`, `KINDS.each { |x| x.upcase! }`.
      def changed_at?(tokens, k)
        i = k + 1
        while i < tokens.token_words.size
          w = tokens.word(i)
          return true if w == "<<"

          close = tokens.close_of(i)
          if w == "[" && tokens.joined?(i - 1) && close > i
            return true if tokens.word(close + 1) == "=" || tokens.word(close + 1) == "||="
          elsif (w == "(" && tokens.joined?(i - 1)) || w == "{" || w == "do"
            return false if close < i
            return true if changes_item?(tokens, i, close)
          elsif w == "." || w == "&."
            return true if changer?(tokens.word(i + 1))
            return false if %w[dup clone].include?(tokens.word(i + 1))

            i += 2
            next
          else
            return false
          end
          i = close + 1
        end
        false
      end

      def changer?(word) = CHANGERS.include?(word) || (word.size > 1 && word.end_with?("!"))

      # Whether the block or the `(&:upcase!)` between the tokens changes what
      # it is given.
      def changes_item?(tokens, open, close)
        item = tokens.word(open + 1) == "|" ? tokens.word(open + 2) : ""
        (open + 2...close).any? do |n|
          before = tokens.word(n - 1)
          given = (before == ":" && tokens.word(n - 2) == "&") ||
                  (item != "" && before == "." && tokens.word(n - 2) == item)
          given && changer?(tokens.word(n))
        end
      end

      # The innermost of what is open at token k, -1 for nothing.
      def opener_around(tokens, k)
        i = k - 1
        i -= 1 while i >= 0 && tokens.close_of(i) < k
        i
      end

      def in_class_body?(tokens, k)
        i = opener_around(tokens, k)
        i < 0 || %w[class module].include?(tokens.word(i)) || tokens.word(i - 1) == "included"
      end

      # Whether token k is in a method, which runs after the class body.
      def in_method?(tokens, k)
        i = opener_around(tokens, k)
        i = opener_around(tokens, i) while i >= 0 && tokens.word(i) != "def"
        return true if i >= 0

        from = k
        from -= 1 until tokens.starts_line?(from) || tokens.word(from) == ";"
        tokens.word(from) == "def"
      end
    end
  end
end
