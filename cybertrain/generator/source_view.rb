require "cybertrain/generator/source_text"
require "cybertrain/generator/code_view"

module Cybertrain
  module Gen
    # An application file as the declaration scanners read it (docs/design.md
    # D190): two Strings per line of the source, so line numbers hold.
    #
    # `lines`: the line without its comment, "\n"-ended; blank for a line of
    # an =begin ... =end block, of a heredoc's body or after __END__. A
    # declaration's String arguments are still in it.
    #
    # `codes`: the same line with the inside of every string, regexp,
    # %-literal and heredoc blanked too (CodeView), so `@x = 1`, `end` or a
    # bracket found there is code. A line that starts inside a literal of
    # several lines is in this form in `lines` as well.
    #
    # Both have the same length, character for character.
    class SourceView
      attr_reader :lines, :codes, :view_source

      # A line's end inside a list of words it opens.
      OPEN_LIST = /%[iIwW][^\w\s]\z/

      # Raises ArgumentError ("<file>:<line>: the heredoc <<~X is not
      # closed ...") when a literal does not close: the rest of the file
      # would read as its text, and every declaration there would be lost.
      def initialize(file, source)
        view = CodeView.of(source)
        unless view.unclosed.empty?
          msg = "#{file}:#{view.unclosed_line}: #{view.unclosed}; gen cannot read the declarations after it"
          raise ArgumentError, msg
        end
        @view_source = source
        @origins = Array.new(0) { 0 }
        @lines = Array.new(0) { "" }
        @codes = Array.new(0) { "" }
        # The lines with a part of a %i[...] or %w[...] of several lines
        # (index => text), and those that start inside one.
        @words = { -1 => "" }
        @in_words = { -1 => true }
        listing = false
        source.lines.each_with_index do |raw, n|
          if view.misread.include?(n + 1)
            # A division read as a regexp (`a /b`): only the quoted Strings
            # are blanked here.
            text = SourceText.strip_comment(raw.chomp).rstrip
            @lines << "#{text}\n"
            @codes << "#{SourceText.blank_quoted(text)}\n"
            next
          end
          code = view.codes[n].to_s.rstrip
          @codes << "#{code}\n"
          if listing && !view.code_start[n]
            @words[n] = code == "" ? raw.rstrip : raw[0, code.size].to_s
            @in_words[n] = true
          end
          listing = code.match?(OPEN_LIST) if code != ""
          # What follows the opener on its line is words too, no comment.
          @words[n] = raw.rstrip if listing && code != ""
          text = view.code_start[n] ? raw[0, code.size].to_s : code
          @lines << "#{text}\n"
        end
      end

      # The view of `source`, built once, as CodeView.of. Only a refusal
      # depends on the file, and a refused view is not kept.
      def self.of(file, source)
        found = @read[source]
        return found unless found.nil?

        view = SourceView.new(file, source)
        @read[source] = view
        view
      end

      # Notes where the lines come from, when the source is a file's
      # rewritten copy (ClosureLift): per line, the line of the file.
      def number_lines(origins)
        @origins = origins
        nil
      end

      # The line of the application's file that line n (1-based) is.
      def origin_of(n)
        n < 1 || n > @origins.size ? n : @origins[n - 1]
      end

      # The index of the last line of the statement that starts on line
      # `from` (an index): it runs on while it ends in a comma or a
      # backslash, or leaves a ( or a [ open. A block's `{` or `do` does not
      # carry it on; a list of words (`%i[`) does.
      def statement_end(from)
        i = from
        code = @codes[from].to_s.rstrip
        depth = SourceView.open_brackets(code)
        while i + 1 < @codes.size &&
              (depth > 0 || code.end_with?(",") || code.end_with?("\\") || @in_words.key?(i + 1))
          i += 1
          nxt = @codes[i].to_s.strip
          next if nxt == ""

          code = nxt
          depth += SourceView.open_brackets(nxt)
        end
        i
      end

      # Lines from..to (indexes) as one stripped line of `lines`, the words
      # of a list over several lines (`%i[`) in it.
      def text_of(from, to) = join(@lines, from, to, false)

      # The same of `codes`: as long as text_of, character for character.
      def code_of(from, to) = join(@codes, from, to, true)

      # Line n (an index) with its words, when it starts inside a list.
      def words_on(n) = @words.key?(n) ? "#{@words[n]}\n" : @lines[n].to_s

      def join(list, from, to, blank)
        out = +""
        i = from
        while i <= to
          part = list[i].to_s.strip
          part = words_part(i, blank) if @words.key?(i)
          part = part[0, part.size - 1].to_s.rstrip if part.end_with?("\\") && i < to
          out << " " unless out.empty? || part.empty?
          out << part
          i += 1
        end
        out
      end

      # Line i of a list of words, stripped, or the code in its place.
      def words_part(i, blank)
        text = @words[i].to_s
        words = text.strip
        return words unless blank

        code = @codes[i].to_s.rstrip
        code = "#{code}#{" " * (text.size - code.size)}" if code.size < text.size
        code[SourceText.indent_of(text), words.size].to_s
      end

      # The code a statement on line `at` (an index) needs for its
      # assignment targets: the lines above it that end in a comma or an
      # open bracket (`@a,` / `@b = 1, 2`), then the line itself; "" when it
      # assigns no instance variable.
      def assignment_code(at)
        code = @codes[at].to_s.strip
        return "" unless code.include?("@") || code.include?("=")

        i = at
        while i > 0
          above = @codes[i - 1].to_s.rstrip
          last = above == "" ? "" : above[above.size - 1, 1].to_s
          break unless last == "," || last == "(" || last == "[" || last == "{"

          i -= 1
          code = "#{above.strip} #{code}"
        end
        code
      end

      # The ( and [ `code` opens, less those it closes.
      def self.open_brackets(code)
        depth = 0
        code.each_char do |ch|
          if ch == "(" || ch == "["
            depth += 1
          elsif ch == ")" || ch == "]"
            depth -= 1
          end
        end
        depth
      end

      # SourceView.of's views by their source.
      @read = { "" => SourceView.new("", "") }
    end

    # What every declaration scan refuses for want of reading it
    # (docs/design.md D190): a macro name used where, or as, the scan does
    # not see a declaration. Each answers the message's text without its
    # "<file>:<line>: ", or "" (0 for a line number) when there is none.
    module Unread
      # A word after a macro's name that makes it a value, not a call
      # (`layout if x`; `protect_from_forgery if: :x` is a call).
      NOT_ARGUMENTS = %w[if unless while until and or rescue then do].freeze

      # The macro of `words` that the stripped line `code` calls: its name,
      # then an argument or a line's end inside `(` or after a backslash.
      # "" for a local or a method of that name (`scope = x`, `layout ||= x`,
      # `scope.where(y)`, `layout, b = x`, `attribute`).
      def self.macro_at(code, words)
        text = code.start_with?("self.") ? code[5, code.size - 5].to_s : code
        name = SourceText.word_at(text, 0)
        return "" if name == "" || !words.include?(name)

        rest = text[name.size, text.size - name.size].to_s
        return name if rest.start_with?("(")
        return "" unless rest.start_with?(" ") || rest.start_with?("\t")

        rest = rest.strip
        ch = rest[0, 1].to_s
        return "" if rest == ""
        return name if ":\"'[%\\".include?(ch) && !rest.start_with?("% ") && !rest.start_with?("%=")
        return name if rest.start_with?("->")
        # `*NAMES`, `**opts` and `&block`, not `scope * 2`, `scope && x`.
        return name if (ch == "*" || ch == "&") && SourceText.word_char?(rest.delete("*&")[0, 1].to_s) && rest[1, 1] != "&"
        return "" unless SourceText.word_char?(ch) || rest.start_with?("::")

        word = SourceText.word_at(rest, 0)
        NOT_ARGUMENTS.include?(word) && rest[word.size, 1] != ":" ? "" : name
      end

      # Whether the stripped line `code` calls `include`, on it alone or
      # after a `;` (ControllerScan::INCLUDE_LINE reads the plain form).
      def self.include_line?(code)
        code.include?("include") && (macro_at(code, ["include"]) != "" || hidden_macro(code, ["include"], true) != "")
      end

      # A macro written after another statement or inside a one-line block
      # (`has_many :a; has_many :b`, `%w[a b].each { |n| scope n, ... }`), ""
      # for none. `code` is the stripped line; `blocks` says whether what
      # follows a `{`, a `do` or a block's parameters counts too (not in a
      # declaration's own block or lambda).
      def self.hidden_macro(code, words, blocks)
        i = 0
        while i < code.size
          ch = code[i, 1].to_s
          start = ch == ";" || (blocks && (ch == "{" || ch == "|"))
          if blocks && code[i, 4] == " do "
            start = true
            i += 3
          end
          if start
            name = macro_at(code[i + 1, code.size - i - 1].to_s.strip, words)
            return name if name != ""
          end
          i += 1
        end
        ""
      end

      # A call of one of `words` that does not start the stripped statement
      # `code` (`FOO && before_action(:a)`, `if x then before_action :a end`,
      # `y = before_action :a`), "" for none.
      def self.buried_macro(code, words)
        i = 0
        while i < code.size
          name = SourceText.word_at(code, i)
          if name == ""
            i += 1
            next
          end
          before = i.zero? ? "" : code[i - 1, 1].to_s
          after = code[i + name.size, 1].to_s
          own = i >= 5 && code[i - 5, 5] == "self." && (i == 5 || !SourceText.word_char?(code[i - 6, 1].to_s))
          if words.include?(name) && i > 0 && !(i == 5 && own) && (own || !":.@$".include?(before)) &&
             !(after == ":" && code[i + name.size + 1, 1] != ":") && !code[0, own ? i - 5 : i].to_s.rstrip.end_with?("def")
            return name
          end
          i += name.size
        end
        ""
      end

      def self.hidden_text(name)
        "gen reads #{name} only at the start of a line of its own in the class body"
      end

      # A macro at or left of the indentation of the `def` (or the nested
      # class) gen still has open: that one's `end` is not aligned with it.
      def self.swallowed_text(name)
        "gen reads this #{name} as part of the method or class above it, whose `end` is not at the indentation " \
          "of its first line; align the two"
      end

      # The classes of `view` that no other class encloses, in order.
      def self.class_spans(view)
        spans = no_class_spans
        i = 0
        while i < view.codes.size
          code = view.codes[i].to_s
          line = code.strip
          i += 1
          next unless line.start_with?("class ") && !line.start_with?("class <<")

          name = SourceText.class_name_in(line)
          rest = line[6, line.size - 6].to_s.lstrip
          rest = rest[name.size, rest.size - name.size].to_s.lstrip
          parent = rest.start_with?("<") ? SourceText.constant_path_at(rest[1, rest.size - 1].to_s.lstrip) : ""
          first = i
          unless SourceText.one_line_block?(line)
            indent = SourceText.indent_of(code)
            while i < view.codes.size
              inner = view.codes[i].to_s
              i += 1
              break if SourceText.indent_of(inner) <= indent && SourceText.closing_end?(inner.strip)
            end
          end
          spans << ClassSpan.new(name, parent, first, i)
        end
        spans
      end

      # An empty list of class spans (a new Array each call).
      def self.no_class_spans
        Array.new(0) { ClassSpan.new("", "", 0, 0) }
      end

      # The first line (1-based) that calls a macro of `words` outside every
      # class of `spans` and every method: what follows an `end` that closed
      # the class early, or a concern's `included` block in a file gen does
      # not read concerns from. 0 for none.
      def self.outside_line(view, words, spans)
        def_indent = -1
        i = 0
        while i < view.codes.size
          code = view.codes[i].to_s
          line = code.strip
          i += 1
          next if line == "" || in_span?(spans, i)

          indent = SourceText.indent_of(code)
          if def_indent >= 0
            def_indent = -1 if indent <= def_indent && SourceText.closing_end?(line)
            next
          end
          def_indent = indent if SourceText.def_opens_body?(line)
          return i if macro_at(line, words) != ""
        end
        0
      end

      def self.in_span?(spans, line)
        spans.each { |s| return true if line >= s.span_first && line <= s.span_last }
        false
      end

      def self.outside_text(view, name)
        text = "gen reads #{name} in a class body only, and reads this line as outside one: a class ends at the first " \
               "`end` at the indentation of its `class` line (or left of it), so indent the body. "
        concern = view.codes.any? { |code| code.match?(/\A\s*extend\b.*ActiveSupport::Concern\b/) }
        text + (concern ? "Of a concern in this file gen reads nothing: write the line in the class" :
                          "In a module, it is a concern's: write `extend ActiveSupport::Concern` and `included do` around it")
      end
    end

    # A class of a file: its name and superclass as written ("" without
    # one), its first and last lines (1-based).
    class ClassSpan
      attr_reader :span_name, :span_super, :span_first, :span_last

      def initialize(span_name, span_super, span_first, span_last)
        @span_name = span_name
        @span_super = span_super
        @span_first = span_first
        @span_last = span_last
      end
    end
  end
end
