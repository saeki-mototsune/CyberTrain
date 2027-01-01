require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/closure_lift"

module Cybertrain
  module Gen
    # A model file with each declaration on the line it starts on
    # (docs/design.md D267): ModelScan and the scans it calls read a line at
    # a time, and Rails code writes a scope or a validation over several.
    #
    #   has_many(
    #     :comments, # newest first
    #     dependent: :destroy,
    #   )
    #
    # reads as `has_many :comments, dependent: :destroy` and three blank
    # lines, so that every line keeps its number. For the scanners alone:
    # the application's file is loaded as it is written.
    #
    # Beside the line ends this settles spellings that mean the same: a
    # call's parentheses and a comma after the last argument go, `*%i[a b]`
    # and `*[:a, :b]` become the names, `:only => x` and `"only": x` become
    # `only: x`, `-> do ... end` becomes `-> { ... }`, and a heredoc a
    # quoted String. A block after the arguments (`validates_each :a do |r,
    # a, v|`) stays on its lines. A declaration that needs none of this is
    # left as it is.
    class DeclarationLines
      # @param file [String] the path refusals name
      # @param source [String]
      # @param macros [Array<String>] the declarations to settle
      # @return [String] of as many lines as source
      # @raise [ArgumentError] "<file>:<line>: ..."
      def self.of(file, source, macros)
        view = SourceView.of(file, source)
        found = -1
        view.codes.each_with_index do |code, i|
          found = i if found < 0 && unsettled?(view, code.strip, i, macros)
        end
        return source if found < 0

        lines = DeclarationLines.new(file, source, macros)
        lines.settle
        lines.settled_text
      end

      # The source with the lines of each declaration of `macros` blank, but
      # for the names of a validates_with's classes (ModelBases::MODEL_ONLY).
      def self.without(file, source, macros)
        view = SourceView.of(file, source)
        return source if view.codes.none? { |code| Unread.macro_at(code.strip, macros) != "" }

        lines = DeclarationLines.new(file, source, macros)
        lines.blank
        lines.settled_text
      end

      # Whether the declaration that line i starts (if it does) is written
      # in one of the ways settle rewrites.
      def self.unsettled?(view, code, i, macros)
        macro = SourceText.word_at(code, 0)
        return false if macro == "" || !macros.include?(macro)

        rest = code[macro.size, code.size - macro.size].to_s
        return true if rest.match?(/\A\s+\*[%\[]/)
        return false if Unread.macro_at(code, macros) == ""
        return true if ["%", "=>", "*", "<<~", "<<-"].any? { |mark| rest.include?(mark) } || rest.start_with?("(")
        return true if rest.match?(/[(,=\[{]\s*<<[A-Z"']/)
        return true if rest.match?(/["']:(?!:)/) || rest.include?(" do") || rest.match?(/,\s*[)\]}]/)
        return true if view.statement_end(i) > i || rest.count("{") != rest.count("}")

        # `scope :x, -> { ... }` with `.order` below it is none; an argument
        # may go on there: `where_clause` / `&& other`.
        k = i + 1
        k += 1 while k < view.codes.size && view.codes[k].to_s.strip == ""
        after = view.codes[k].to_s.strip
        after.start_with?(".") || after.start_with?("&") || after.start_with?("||") || rest.match?(/[?:+\-|&=]\z/)
      end

      attr_reader :settled_text

      def initialize(file, source, macros)
        @file = file
        @macros = macros
        @source = source
        @view = CodeView.of(source)
        @lines = SourceView.of(file, source)
        @tokens = LiftTokens.of(file, source)
        @settled_text = source
        # The heredocs whose text the current declaration has taken in.
        @heredoc_line = 0
      end

      def settle
        lines = @source.lines
        i = 0
        while i < @tokens.token_words.size
          if @macros.include?(word(i)) && @tokens.starts_line?(i) && declaration?(i)
            i = settle_at(i, lines)
          else
            i += 1
          end
        end
        @settled_text = lines.join
        nil
      end

      # Leaves the declarations out.
      def blank
        lines = @source.lines
        i = 0
        while i < @tokens.token_words.size
          n = line_at(i)
          unless @macros.include?(word(i)) && @tokens.starts_line?(i) &&
                 Unread.macro_at(@lines.codes[n - 1].to_s.strip, @macros) != ""
            i += 1
            next
          end
          at = i
          i = statement_end(i)
          tail = i - 1
          tail -= 1 while word(tail) == "\n"
          text = @tokens.plain_chars[@tokens.from_of(at), @tokens.to_of(tail) - @tokens.from_of(at)].join
          last = heredocs_end(@tokens.line_of(@tokens.to_of(tail) - 1))
          first = n
          while n <= last
            lines[n - 1] = "\n"
            n += 1
          end
          lines[first - 1] = named_validators(text) if text.start_with?("validates_with")
        end
        @settled_text = lines.join
        nil
      end

      # `validates_with "GoodnessValidator"` of a validates_with declaration.
      def named_validators(text)
        classes = text.match(/\Avalidates_with[\s(]+((?:::)?[A-Z][\w:]*(?:\s*,\s*(?:::)?[A-Z][\w:]*)*)/)
        return "\n" if classes.nil?

        names = classes[1].to_s.split(",").map { |name| "\"#{name.strip}\"" }
        "validates_with #{names.join(", ")}\n"
      end

      private

      def refuse(line, why)
        raise ArgumentError, "#{@file}:#{line}: #{why}"
      end

      def word(i) = @tokens.word(i)

      def line_at(i) = @tokens.line_of(@tokens.from_of(i))

      # Whether the declaration token i starts needs settling.
      def declaration?(i)
        n = line_at(i) - 1
        DeclarationLines.unsettled?(@lines, @lines.codes[n].to_s.strip, n, @macros)
      end

      # Settles the declaration whose name is token i; answers the token
      # after it.
      def settle_at(i, lines)
        first = line_at(i)
        head = i + 1
        stop = statement_end(i)
        refuse_unmatched(i, stop)
        tail = stop - 1
        tail -= 1 while tail > i && word(tail) == "\n"
        last = @tokens.line_of(@tokens.to_of(tail) - 1)
        # The parentheses of a call that nothing follows.
        if word(head) == "(" && @tokens.joined?(i) && @tokens.close_of(head) == tail && !block_after?(stop)
          head += 1
          tail -= 1
        end
        tail -= 1 while tail > i && (word(tail) == "\n" || word(tail) == ",")
        return stop if tail < head

        indent = @source.lines[first - 1].to_s[0, @tokens.indent_on(first)].to_s
        gap = head == i + 1 && word(head) == "(" && @tokens.joined?(i) ? "" : " "
        text = "#{indent}#{word(i)}#{gap}#{flat(word(i), head, tail).strip}"
        # What stands after the statement on its last line (`; x`, `do |r|`).
        after = line_rest(stop, last)
        after = " #{after}" unless after == "" || after.start_with?(";")
        last = heredocs_end(last)
        lines[first - 1] = "#{text}#{after}\n"
        k = first
        while k < last
          lines[k] = "\n"
          k += 1
        end
        i = stop
        i += 1 while i < @tokens.token_words.size && line_at(i) <= last
        i
      end

      # Refuses a declaration of tokens i...stop with a bracket that gen does
      # not find closed.
      def refuse_unmatched(i, stop)
        k = i
        while k < stop
          if ["(", "[", "{"].include?(word(k)) && @tokens.close_of(k) < 0
            refuse(line_at(i), "gen cannot read this declaration: what line #{@tokens.fault_line} opens or closes has " \
                               "no counterpart it finds")
          end
          k += 1
        end
        nil
      end

      def block_after?(stop) = word(stop) == "do" || word(stop) == "{"

      # The token after the arguments of the declaration at i: its
      # statement's end or its own block.
      def statement_end(i)
        k = i + 1
        while k < @tokens.token_words.size
          w = word(k)
          return k if w == ";" || (w == "\n" && ends_here?(k))
          return k if w == "do" && @tokens.keyword?(k) && !lambda_opener?(k)
          return k if w == "{" && word(k - 1) == ")" && @tokens.close_of(i + 1) == k - 1 && @tokens.joined?(i)

          k = @tokens.close_of(k) > k ? @tokens.close_of(k) + 1 : k + 1
        end
        k
      end

      # Whether the `do` or `{` token k opens the body of a `->`.
      def lambda_opener?(k)
        at = k - 1
        if word(at) == ")"
          at -= 1 while at > 0 && @tokens.close_of(at) != k - 1
          return word(at - 1) == "->"
        end
        at -= 1 while at > 0 && (word(at) == "," || (SourceText.word_char?(word(at)[0, 1].to_s) && !@tokens.label?(at)))
        word(at) == "->"
      end

      # The code of the line `last` from token stop on, without its comment.
      def line_rest(stop, last)
        return "" if stop >= @tokens.token_words.size || word(stop) == "\n" || line_at(stop) != last

        from = @tokens.from_of(stop)
        to = from
        to += 1 while to < @tokens.plain_chars.size && @tokens.plain_chars[to] != "\n"
        @tokens.plain_chars[from, to - from].join.strip
      end

      # Whether the line after the "\n" token k starts inside a literal of
      # several lines or is a heredoc's text.
      def text_below?(k)
        n = line_at(k)
        n < @view.code_start.size && !@view.code_start[n] && !@view.commented[n]
      end

      # Whether the "\n" token k ends the statement it is in.
      def ends_here?(k)
        return false if text_below?(k) || !@tokens.ends_statement?(k)

        # Below a heredoc's text the line that opened it may go on.
        i = k
        i -= 1 while word(i) == "\n"
        i == k - 1 || !LiftTokens::OPEN_ENDS.include?(word(i))
      end

      # The last line of the heredocs opened on lines up to `last`.
      def heredocs_end(last)
        n = last
        n += 1 while n < @view.code_start.size && !@view.code_start[n] && @view.codes[n].to_s.strip == ""
        n
      end

      # Tokens from..to as one line of code.
      def flat(macro, from, to)
        out = +""
        # What is open: "(", "[", "{" (a Hash) or "do" (a block's body).
        open = Array.new(0) { "" }
        # The closers of the splats taken apart, whose brackets go.
        dropped = Array.new(0) { 0 }
        @heredoc_line = 0
        k = from
        while k <= to
          w = word(k)
          if w == "\n"
            k = line_end(k, to, open, out)
            next
          end
          if w == "\\" && word(k + 1) == "\n"
            k += 1
            next
          end
          if w == "," && closer?(after_breaks(k + 1))
            k += 1
            next
          end
          if heredoc?(k)
            k = heredoc_at(k, out)
            next
          end
          if w == "*" && splat?(k, open) && splat_list?(k + 1)
            k = open_splat(k, dropped)
            next
          end
          if w == "%" && @tokens.joined?(k) && listed_names?(k, macro)
            k = symbols_at(k, out)
            next
          end
          if w == ":" && word(k + 2) == "=>" && @tokens.joined?(k) && macro != "enum" && macro != "scope"
            out << word(k + 1) << ": "
            k += 3
            next
          end
          name = macro == "scope" ? "" : quoted_key(k)
          if name != ""
            out << name << ":"
            out << gap_after(k + 2)
            k += 3
            next
          end
          if dropped.include?(k)
            k += 1
            next
          end
          out << text_of_token(k, open)
          out << gap_after(k) if k < to
          k += 1
        end
        out
      end

      # The option `"if":` names at token k, "" for no such spelling.
      def quoted_key(k)
        w = word(k)
        return "" unless (w == "\"" || w == "'") && word(k + 1) == w && word(k + 2) == ":" && @tokens.joined?(k + 1)
        return "" unless [",", "{", "(", "\n"].include?(word(k - 1))

        from = @tokens.to_of(k)
        name = @tokens.raw_chars[from, @tokens.from_of(k + 1) - from].join
        name != "" && SourceText.word_at(name, 0) == name ? name : ""
      end

      # Token k's text, noted in `open` when it opens or closes something.
      def text_of_token(k, open)
        w = word(k)
        if w == "(" || w == "["
          open << w
        elsif w == "{" || (w == "do" && @tokens.keyword?(k))
          block = w == "do" || block_brace?(k)
          open << (block ? "do" : "{")
          return "{" if w == "do" && lambda_opener?(k)
        elsif @tokens.close_of(k) > k
          open << "do"
        elsif w == ")" || w == "]" || w == "}" || (w == "end" && @tokens.keyword?(k))
          open.pop
          return "}" if w == "end" && lambda_opener?(opener_of(k))
        end
        w
      end

      def opener_of(k)
        i = k - 1
        i -= 1 while i > 0 && @tokens.close_of(i) != k
        i
      end

      # Whether the `{` token k is a block's, not a Hash's.
      def block_brace?(k)
        before = word(k - 1)
        return true if before == ")" || before == "->" || lambda_opener?(k)

        SourceText.word_char?(before[0, 1].to_s) && !%w[return if unless and or not when].include?(before)
      end

      # What stands between token k and the next one on its line: spaces, or
      # the text of a String.
      def gap_after(k)
        from = @tokens.to_of(k)
        to = @tokens.from_of(k + 1)
        return "" if to <= from || word(k + 1) == "\n"

        line = @tokens.line_of(from)
        chars = @view.code_start[line - 1] ? @tokens.plain_chars : @tokens.raw_chars
        chars[from, to - from].join
      end

      def after_breaks(k)
        k += 1 while word(k) == "\n"
        k
      end

      def closer?(k) = [")", "]", "}"].include?(word(k))

      # Writes what the line ends from token k on stand for; answers the
      # token after them.
      def line_end(k, to, open, out)
        return literal_end(k, out) if in_literal?(k)

        nxt = after_breaks(k)
        return nxt if nxt > to

        before = word(k - 1)
        inside = open.empty? ? "" : open.last.to_s
        out.replace(out.rstrip)
        after = word(nxt)
        after = "}" if after == "end" && @tokens.keyword?(nxt) && lambda_opener?(opener_of(nxt))
        if after == "." || after == "&." || before == "(" || before == "[" || after == ")" || after == "]" ||
           before == "::" || before == "."
          return nxt
        end
        ends = (inside == "do" || inside == "(") && @tokens.ends_statement?(k) && !opens_body?(k - 1) && after != "}"
        # `where(a: 1) if` goes on below.
        ends = false if %w[if unless while until].include?(before) && @tokens.keyword?(k - 1)
        out << (ends ? "; " : " ")
        nxt
      end

      # Whether token k opens a block's body: `{`, `do` or the `|` closing
      # its parameters.
      def opens_body?(k)
        return true if word(k) == "{" || word(k) == "do"
        return false unless word(k) == "|"

        i = k - 1
        i -= 1 while i > 0 && word(i) != "|" && word(i) != "\n"
        word(i) == "|" && (word(i - 1) == "{" || word(i - 1) == "do")
      end

      # Whether the "\n" token k is inside a String, a regexp or a list of
      # words that goes on below (not at the end of a heredoc's opening line
      # or in its text).
      def in_literal?(k)
        return false unless text_below?(k)

        i = opener_token(k)
        while i >= 0 && word(i) != "\n"
          return false if heredoc?(i)

          i -= 1
        end
        true
      end

      # The last token of the line the literal around the "\n" token k opens
      # on.
      def opener_token(k)
        n = line_at(k)
        n -= 1 while n > 1 && !@view.code_start[n - 1]
        i = k
        i -= 1 while i > 0 && line_at(i) > n
        i -= 1 while i > 0 && word(i) == "\n"
        i
      end

      # What the literal whose opening delimiter is token o is: "\"", "'",
      # "/" or "w" (a list of words); "" for none gen reads.
      def kind_of(o)
        w = word(o)
        if word(o - 2) == "%" && @tokens.joined?(o - 1)
          return "w" if %w[w W i I].include?(word(o - 1))
          return "/" if word(o - 1) == "r"
          return "\"" if word(o - 1) == "Q"

          return "'" if word(o - 1) == "q"
        end
        return "\"" if word(o - 1) == "%" && @tokens.joined?(o - 1) && closer_of(w) != ""

        ["\"", "'", "/"].include?(w) ? w : ""
      end

      def closer_of(w) = { "(" => ")", "[" => "]", "{" => "}", "|" => "|", "!" => "!" }.fetch(w, "")

      # Writes a literal's text around the "\n" token k: the rest of its
      # line, the line end, and what the next line starts with.
      def literal_end(k, out)
        o = opener_token(k)
        raw = @tokens.raw_chars
        text = raw[@tokens.to_of(k - 1), @tokens.from_of(k) - @tokens.to_of(k - 1)].join
        # A `#{` that the line ends in is no literal gen reads.
        kind = text.match?(/(?:\A|[^\\])\#\{\s*\z/) ? "" : kind_of(o)
        nxt = @tokens.from_of(k + 1)
        # A line of text alone holds no token but its end.
        lead = word(k + 1) == "\n" ? "" : raw[@tokens.to_of(k), nxt - @tokens.to_of(k)].join
        case kind
        when "w"
          words = "#{text.strip} #{lead.strip}".strip
          out << " " unless words == "" || out.end_with?(word(o))
          out << words
        when "\""
          slashes = text.size - text.gsub(/\\+\z/, "").size
          out << (slashes.odd? ? text[0, text.size - 1].to_s : "#{text}\\n") << lead
        when "/"
          if spaced?(k)
            out << text.sub(/(\A|\s)#(?!\{).*\z/, "").rstrip << " " << lead.sub(/(\A|\s)#(?!\{).*\z/, "").lstrip
          else
            out << text << "\\n" << lead
          end
        when "'"
          refuse(line_at(k), "gen does not read a String in single quotes over several lines in a declaration; use " \
                             "double quotes or a heredoc")
        else
          refuse(line_at(k), "gen cannot put the literal that goes on below this line on one line; end a \#{ } on the " \
                             "line it starts on, or write the value in a method")
        end
        k + 1
      end

      # Whether the regexp around the "\n" token k has the flag x, under
      # which its line ends and comments are no part of it.
      def spaced?(k)
        n = line_at(k)
        n += 1 while n < @view.code_start.size && !@view.code_start[n]
        i = k
        i += 1 while i + 1 < @tokens.token_words.size && line_at(i) < n
        SourceText.word_char?(word(i + 1)[0, 1].to_s) && @tokens.joined?(i) && word(i + 1).include?("x")
      end

      # Whether the `*` token k is a splat among the declaration's own
      # arguments.
      def splat?(k, open)
        open.empty? && (word(k - 1) == "," || word(k - 1) == "\n" || @macros.include?(word(k - 1)) ||
                        (word(k - 1) == "(" && @macros.include?(word(k - 2))))
      end

      def splat_list?(k)
        return true if word(k) == "["

        word(k) == "%" && (word(k + 1) == "i" || word(k + 1) == "w") && @tokens.joined?(k)
      end

      # Takes a splat of a literal list apart; answers the token to go on
      # with, its closing bracket noted in `dropped`.
      def open_splat(k, dropped)
        return k + 1 if word(k + 1) == "%"

        dropped << @tokens.close_of(k + 1)
        after_breaks(k + 2)
      end

      # Whether the `%` token k opens a list the scanners take as an Array:
      # `%i[]`, and `%w[]` after a splat.
      def listed_names?(k, macro)
        return false if macro == "enum" || macro == "scope"

        word(k + 1) == "i" || (word(k + 1) == "w" && word(k - 1) == "*")
      end

      # Writes `%i[a b]` at token k as `[:a, :b]`, and what a splat stands
      # before as `:a, :b` (`"a", "b"` for `%w`); answers the token after
      # the list.
      def symbols_at(k, out)
        close = @tokens.close_of(k + 2)
        close = k + 3 if close < 0
        from = @tokens.to_of(k + 2)
        words = @tokens.raw_chars[from, @tokens.from_of(close) - from].join.split
        text = words.map { |name| word(k + 1) == "i" ? ":#{name}" : "\"#{name}\"" }.join(", ")
        out << (word(k - 1) == "*" ? text : "[#{text}]")
        out << gap_after(close)
        close + 1
      end

      # Whether token k opens a heredoc: `<<~SQL`, `<<-"SQL"`, `(<<SQL`.
      def heredoc?(k)
        w = word(k)
        return false unless (w == "<<~" || w == "<<-" || w == "<<") && @tokens.joined?(k)

        first = word(k + 1)[0, 1].to_s
        return true if ["\"", "'", "`"].include?(first)
        return SourceText.word_char?(first) && !(first >= "0" && first <= "9") if w != "<<"

        first >= "A" && first <= "Z" && ["(", ",", "=", "[", "{", "=>"].include?(word(k - 1))
      end

      # Writes the heredoc that token k opens as a String in double quotes;
      # answers the token after its tag.
      def heredoc_at(k, out)
        quote = SourceText.word_char?(word(k + 1)[0, 1].to_s) ? "" : word(k + 1)
        refuse(line_at(k), "gen does not read a heredoc that runs a command in a declaration") if quote == "`"
        last = k + 1
        unless quote == ""
          last += 1
          last += 1 until word(last) == quote || word(last) == "\n" || word(last) == ""
        end
        from = @tokens.to_of(k) + quote.size
        tag = @tokens.raw_chars[from, @tokens.to_of(last) - quote.size - from].join
        lines = @source.lines
        n = [@heredoc_line, line_at(k)].max
        body = Array.new(0) { "" }
        until heredoc_ends?(lines[n].to_s.chomp, tag, word(k))
          refuse(line_at(k), "gen finds no end of the heredoc #{tag}") if n >= lines.size

          body << lines[n].to_s.chomp
          n += 1
        end
        @heredoc_line = n + 1
        cut = 0
        if word(k) == "<<~"
          full = body.reject { |line| line.strip == "" }
          cut = full.map { |line| SourceText.indent_of(line) }.min.to_i
        end
        text = body.map { |line| "#{line[cut, line.size]}\n" }.join
        out << "\"" << (quote == "'" ? raw_text(text) : quoted_text(text, line_at(k))) << "\"" << gap_after(last)
        last + 1
      end

      def heredoc_ends?(line, tag, opener) = (opener == "<<" ? line : line.strip) == tag

      # The text of a <<~'SQL' as the inside of a "...".
      def raw_text(text)
        out = +""
        text.each_char do |ch|
          if ch == "\n"
            out << "\\n"
          else
            out << (["\\", "\"", "#"].include?(ch) ? "\\#{ch}" : ch)
          end
        end
        out
      end

      # Another heredoc's, its #{ } left alone.
      def quoted_text(text, line)
        out = +""
        i = 0
        while i < text.size
          ch = text[i, 1].to_s
          two = text[i, 2].to_s
          if two == "\\\n"
            # The line goes on below.
            i += 2
          elsif ch == "\\"
            out << two
            i += 2
          elsif two == "\#{"
            stop = SourceText.code_end(text, i + 2)
            code = text[i, stop - i].to_s
            if stop > text.size || code.include?("\n")
              refuse(line, "gen does not read a \#{ } over several lines in a heredoc of a declaration; write the value " \
                           "in a method")
            end
            out << code
            i = stop
          else
            out << (ch == "\n" ? "\\n" : ch == "\"" ? "\\\"" : ch)
            i += 1
          end
        end
        out
      end
    end
  end
end
