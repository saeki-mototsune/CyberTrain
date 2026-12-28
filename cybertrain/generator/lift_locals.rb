require "cybertrain/generator/source_text"

module Cybertrain
  module Gen
    # The local variables Ruby code makes, read off its LiftTokens: by an
    # assignment (`a, (b, *c) = LIST`), `for a in LIST`, `rescue Gone => e`,
    # a pattern (`in { id:, tags: [first, *] }`, `row => { id: }`) and the
    # named groups of a Regexp (`/(?<year>\d+)/ =~ text`). A block's
    # parameters are the caller's to read.
    module LiftLocals
      ASSIGNS = %w[= ||= &&= += -= *= /= |= **=].freeze
      OPENERS = ["(", "[", "{"].freeze
      CLOSERS = [")", "]", "}", "end"].freeze
      # Words before a statement on the same line.
      BEFORE_STATEMENT = ["", ";", "|", "||", "do", "{", "then", "else", "begin", "ensure"].freeze
      PATTERN_ENDS = ["then", "if", "unless", "and", "or", "do"].freeze
      # What follows a key of a Hash pattern that is a local of that name.
      KEY_ENDS = [",", "}", ")", "]", "|", ";", "\n", "&&", "||", "?", ""].freeze
      # Values and words that are no name in a pattern.
      NO_NAMES = %w[nil true false self not __FILE__ __LINE__ __ENCODING__].freeze

      # The names that become locals at token k.
      def self.bound_at(tokens, k)
        w = tokens.word(k)
        if w == "for" && tokens.keyword?(k)
          return targets(tokens, k + 1, "in")
        elsif w == "in" && tokens.keyword?(k)
          return of_for?(tokens, k) ? no_names : pattern(tokens, k + 1)
        elsif w == "=>"
          return pattern(tokens, k + 1) if of_rescue?(tokens, k) || rightward?(tokens, k)

          return no_names
        elsif w == "=~"
          return groups(tokens, k)
        end
        found = starts_statement?(tokens, k) ? targets(tokens, k, "=") : no_names
        return found if !found.empty? || !name?(w) || of_receiver?(tokens, k)

        found << w if ASSIGNS.include?(tokens.word(k + 1)) || listed?(tokens, k)
        found
      end

      def self.no_names = Array.new(0) { "" }

      def self.name?(w) = (w >= "a" && w < "{") || w.start_with?("_")

      # Whether token k is the flags after a Regexp's end, `/a/i` (a division,
      # `a/i`, has a value right before its `/`).
      def self.flags?(tokens, k)
        close = tokens.word(k - 1)
        return false unless tokens.joined?(k - 1) && tokens.word(k).delete("imxounse") == ""
        return true if close == "}" || close == ")" || close == "]"
        return false if close != "/" || k < 2
        return true if tokens.word(k - 2) == "/" || ends_text?(tokens, k - 2)

        !tokens.joined?(k - 2) && ![" ", "\n"].include?(tokens.raw_chars[tokens.from_of(k - 1) - 1].to_s)
      end

      # Whether token k is the `}` of a `#{...}`.
      def self.ends_text?(tokens, k)
        open = tokens.word(k) == "}" ? opener_of(tokens, k) : -1
        open >= 0 && tokens.from_of(open) > 0 && tokens.raw_chars[tokens.from_of(open) - 1] == "#"
      end

      # The token that opens what token `close` closes, -1 for none.
      def self.opener_of(tokens, close)
        i = close - 1
        i -= 1 while i >= 0 && tokens.close_of(i) != close
        i
      end

      # `post.name`, `:name`.
      def self.of_receiver?(tokens, k)
        before = tokens.word(k - 1)
        before == "." || before == "&." || (before == ":" && tokens.joined?(k - 1))
      end

      # Whether token k is a name of `a, b = pair`.
      def self.listed?(tokens, k)
        i = k
        i += 2 while tokens.word(i + 1) == "," && name?(tokens.word(i + 2))
        i > k && tokens.word(i + 1) == "="
      end

      def self.starts_statement?(tokens, k)
        before = tokens.word(k - 1)
        return true if BEFORE_STATEMENT.include?(before) || tokens.starts_line?(k)

        # `(a, b = pair)`, no call's arguments.
        before == "(" && !(tokens.joined?(k - 2) && SourceText.word_char?(tokens.word(k - 2)[0, 1].to_s))
      end

      # The locals among the targets from token i up to `stop`; none when
      # anything but targets comes before it.
      def self.targets(tokens, i, stop)
        found = no_names
        k = i
        until tokens.word(k) == stop
          w = tokens.word(k)
          if name?(w)
            return no_names unless k == i || ["(", ",", "*"].include?(tokens.word(k - 1))

            after = tokens.word(k + 1)
            if after == "." || after == "&."
              k += 3
              next
            elsif after == "[" && tokens.joined?(k) && tokens.close_of(k + 1) > k
              k = tokens.close_of(k + 1) + 1
              next
            end
            found << w
          elsif !["(", ")", ",", "*"].include?(w) && !w.start_with?("@")
            return no_names
          end
          k += 1
        end
        found
      end

      # Whether the `in` at token k is one of `for a, b in LIST`.
      def self.of_for?(tokens, k)
        i = k - 1
        i -= 1 while ["(", ")", ",", "*"].include?(tokens.word(i)) || (tokens.word(i) != "for" && name?(tokens.word(i)))
        tokens.word(i) == "for"
      end

      # Whether the `=>` at token k is one of `rescue Gone => e`.
      def self.of_rescue?(tokens, k)
        i = k
        i -= 1 until ["", "\n", ";", "rescue"].include?(tokens.word(i))
        tokens.word(i) == "rescue"
      end

      # Whether the `=>` at token k is one of `value => pattern`, no pair of
      # a Hash and no option of a call without parentheses.
      def self.rightward?(tokens, k)
        i = k - 1
        while i >= 0
          w = tokens.word(i)
          break if [";", "|", "do", "then", "else", "begin"].include?(w) || (w == "\n" && tokens.ends_statement?(i))

          opener = CLOSERS.include?(w) ? opener_of(tokens, i) : -1
          if opener >= 0
            i = opener
          elsif OPENERS.include?(w) || CLOSERS.include?(w)
            break if tokens.branch?(i) || (w == "(" && starts_statement?(tokens, i + 1)) ||
                     (w == "{" && i > 0 && tokens.raw_chars[tokens.from_of(i) - 1] == "#")

            return false
          end
          i -= 1
        end
        i + 1 < k && one_value?(tokens, i + 1, k)
      end

      # Whether tokens from...to are one value: no `call value` and no comma.
      def self.one_value?(tokens, from, to)
        i = from
        while i < to
          w = tokens.word(i)
          return false if w == ","

          after = tokens.word(i + 1)
          word = SourceText.word_char?(w[0, 1].to_s) && w != "not" && i + 1 < to && !tokens.joined?(i)
          first = after[0, 1].to_s
          return false if word && (SourceText.word_char?(first) || ["\"", "'", ":", "[", "@"].include?(first))

          i = tokens.close_of(i) > i ? tokens.close_of(i) + 1 : i + 1
        end
        true
      end

      # The locals of the pattern that starts at token i.
      def self.pattern(tokens, i)
        found = no_names
        depth = 0
        k = i
        until tokens.word(k) == ""
          w = tokens.word(k)
          if OPENERS.include?(w)
            depth += 1
          elsif [")", "]", "}"].include?(w)
            depth -= 1
            break if depth < 0
          elsif depth.zero? && ends_pattern?(tokens, k)
            break
          elsif w == "^"
            # `^x` and `^(x + 1)` are values.
            k = tokens.word(k + 1) == "(" ? tokens.close_of(k + 1) : k + 1
          elsif w == "%" && OPENERS.include?(tokens.word(k + 2)) && tokens.close_of(k + 2) > k
            k = tokens.close_of(k + 2)
          elsif tokens.close_of(k) > k
            k = tokens.close_of(k)
          elsif tokens.label?(k)
            found << w if name?(w) && (KEY_ENDS + PATTERN_ENDS).include?(tokens.word(k + 2))
            k += 1
          elsif name?(w) && tokens.keyword?(k) && !NO_NAMES.include?(w) && !flags?(tokens, k)
            found << w
          end
          k += 1
        end
        found
      end

      def self.ends_pattern?(tokens, k)
        w = tokens.word(k)
        return true if [";", "&&", "||", "?"].include?(w) || (w == "\n" && tokens.ends_statement?(k))

        PATTERN_ENDS.include?(w) && tokens.keyword?(k)
      end

      # The named groups of the Regexp before the `=~` at token k.
      def self.groups(tokens, k)
        found = no_names
        close = flags?(tokens, k - 1) ? k - 2 : k - 1
        slashes = tokens.word(close) == "/"
        open = slashes ? close - 1 : opener_of(tokens, close)
        return found if open < 0 || (slashes && tokens.word(open) != "/")
        return found unless slashes || (tokens.word(open - 1) == "r" && tokens.word(open - 2) == "%")

        text = tokens.raw_chars[tokens.from_of(open), tokens.from_of(close) - tokens.from_of(open)].join
        return found if text.include?("\#{")

        text.split("(?<").drop(1).each do |part|
          name = SourceText.word_at(part, 0)
          found << name if name?(name) && part[name.size, 1] == ">"
        end
        found
      end
    end
  end
end
