# Cybertrain::Template::ExprLexer -- the tokens of the Ruby inside one tag.
#
# Ruby's tokens depend on what stands before them: `/` divides after a value
# and opens a regular expression elsewhere, and after a method's name the
# blanks decide (`a.b /2/`, `a.b / 2`). So the lexer keeps a state, and
# ExprParser asks it for one token at a time, as the names it has declared by
# then (LocalNames) tell a local from a method:
#
#   :begin  a value starts here (after an operator, `(`, `,`, a keyword)
#   :end    a value ended (a literal, a local, `)`)
#   :arg    a method's name: what follows after a blank may be its argument
#   :name   a name nothing declared: a helper, or a local the partial is given
#
# At :name only what cannot follow a local opens an argument: a literal, a
# name, `[`, `&x`, `%w[...]`. `count -1`, `count *2` and `count /2` stay
# operators, as the name may be a local.
#
# A newline is a token where it ends a statement: not after an operator or a
# comma, not inside `( )` of a call or `[ ]`, not before a line that starts
# with `.` or `&.`.
#
# A template's tags are read by one lexer, which starts each anew and keeps the
# brackets and blocks that are open: one may end in a later tag.
require "cybertrain/template/ast"
require "cybertrain/template/local_names"

module Cybertrain
  module Template
    class ExprToken
      # tok_kind: :int :float :str :sym :ivar :ident :label :op :eof
      #   :term            a `;` or a newline that ends a statement, or "%>",
      #                    the end of a `<% %>` tag
      #   :text :out :close  a template's text, the start of a `<%= %>` (its text
      #                    "==" for `<%== %>`) and its end (ExprParser#tag_token)
      #   :dstr            a "..." with its escapes and interpolations as written
      #   :dsym :dlabel    :"..." and "...": likewise
      #   :words :symbols  %w[ ] and %i[ ], :dwords and :dsymbols %W[ ] and %I[ ]
      #   :regex           /.../, its options in tok_flags
      # spaced: whitespace before it. tok_at: its first character (a quote,
      # `@` or `:` included), as src_at; body_at: where tok_text starts.
      # opens: of an operator, that a value starts with it (`-1`, `[1]`, `*a`)
      # rather than that it joins two. tok_line, tok_code: the line its tag
      # starts on and the code of the tag, for error messages.
      attr_reader :tok_kind, :tok_text, :spaced, :tok_at, :body_at, :tok_flags, :opens, :tok_line, :tok_code

      def initialize(tok_kind, tok_text, spaced, tok_at, body_at, tok_flags, opens, tok_line, tok_code)
        @tok_kind = tok_kind
        @tok_text = tok_text
        @spaced = spaced
        @tok_at = tok_at
        @body_at = body_at
        @tok_flags = tok_flags
        @opens = opens
        @tok_line = tok_line
        @tok_code = tok_code
      end
    end

    class ExprLexer
      # Keywords no template expression has.
      UNSUPPORTED = %w[def class module rescue ensure return redo retry in self super undef alias __FILE__ __LINE__
                       __method__ BEGIN END].freeze
      # Those a value never starts with.
      INFIX = %w[and or then do end if unless elsif else when while until rescue ensure in].freeze
      KEYWORDS = (UNSUPPORTED + INFIX + %w[not case begin defined? for next break]).freeze
      # Those that `end` closes, as `do`, `case` and `begin`, only where a value
      # starts.
      CONDITIONS = %w[if unless].freeze
      LOOPS = %w[while until for].freeze
      VALUES = %w[nil true false end self].freeze

      # Longest first.
      OPERATORS = %w[**= <<= >>= &&= ||= <=> === ... ** == != =~ !~ <= >= += -= *= /= %= &= |= ^= << >> && || &. => -> ..
                     :: < > = + - * / % ! ~ & | ^ ? : . , ( ) [ ] { }].freeze
      ASSIGNMENTS = %w[= += -= *= /= %= **= ||= &&= |= &= ^= <<= >>=].freeze
      SYMBOL_OPERATORS = %w[[]= [] <=> === == =~ != !~ ** +@ -@ << >> <= >= + - * / % < > ! ~ & | ^].freeze

      def initialize(source, name, line, src_at, names)
        @name = name
        @names = names
        # What is open: "(" and "[" and "{" of arguments, an index, a literal
        # (newlines mean nothing there), "s" for what holds statements, "w" for
        # the condition of a loop, whose `do` opens nothing of its own.
        @open = Array.new(0) { "" }
        start(source, line, src_at)
      end

      # Reads source from here on, the code of the next tag.
      def start(source, line, src_at)
        @src = source
        @size = source.length
        @line = line
        # How far the newlines are counted, and the line there (line_at).
        @counted = 0
        @counted_line = line
        @src_at = src_at
        @i = 0
        @state = :begin
        @spaced = false
        @last = ""
        end_condition
      end

      # The next token; :eof again and again at the end.
      def next_token
        @spaced = false
        newline = skip_blanks
        return newline_token(newline) if newline >= 0

        at = @i
        return token(:eof, "", at, at) if at >= @size

        c = @src[at].to_s
        if digit?(c) then number(at)
        elsif ident_start?(c) then word(at)
        elsif c == "\"" then double_quoted(at)
        elsif c == "'" then single_quoted(at)
        elsif c == "@" then instance_variable(at)
        elsif c == ":" then colon(at)
        elsif c == ";"
          @i = at + 1
          ended(:begin, ";")
          end_condition
          token(:term, ";", at, at)
        elsif c == "%" && percent_literal?(at) then percent_literal(at)
        elsif c == "/" && value_opens?(at, 1) then regex(at, at + 1, "/", "/")
        else operator(at)
        end
      end

      # A token that is none of the source's: what stands between the tags, and
      # where a tag ends.
      def mark(kind, text)
        ExprToken.new(kind, text, false, @src_at + @size, @src_at + @size, "", false, line_at(@i), @src)
      end

      # --- quoted text ------------------------------------------------------

      # Just past the "}" that closes an interpolation of text whose code starts
      # at i, or -1. The rest is as initialize's, for what is wrong in the code.
      # It knows no locals: those of the blocks in the code are not read yet.
      def self.interpolation_end(text, i, name, line, src_at)
        ExprLexer.new(text, name, line, src_at, LocalNames.new).code_end(i)
      end

      # Reads from i on, up to just past the "}" that nothing here opened: its
      # end, or -1. Only its tokens say what a brace or a quote in the code is:
      # `s.sub(/'/, "}")`.
      def code_end(i)
        @i = i
        depth = 0
        while depth >= 0
          t = next_token
          return -1 if t.tok_kind == :eof
          next if t.tok_kind != :op

          depth += 1 if t.tok_text == "{"
          depth -= 1 if t.tok_text == "}"
        end
        @i
      end

      private

      # The index of the `close` that ends what was opened before i, or -1.
      # Brackets nest; a backslash hides the next character; with
      # interpolation, a `#{ }` is stepped over.
      def close_of(i, open, close, interpolation)
        n = @size
        depth = 0
        j = i
        while j < n
          c = @src[j]
          if c == "\\"
            j += 2
          elsif c == close
            return j if depth == 0

            depth -= 1
            j += 1
          elsif c == open
            depth += 1
            j += 1
          elsif interpolation && c == "#" && j + 1 < n && @src[j + 1] == "{"
            j = ExprLexer.interpolation_end(@src, j + 2, @name, @line, @src_at)
            return -1 if j < 0
          else
            j += 1
          end
        end
        -1
      end

      def fail_at(at, message)
        raise SyntaxError.new("#{@name}:#{line_at(at)}: #{message}", @src_at + at)
      end

      # The template's line of the character at `at`. The tokens come in order,
      # so each newline is counted once.
      def line_at(at)
        if at < @counted
          @counted = 0
          @counted_line = @line
        end
        while @counted < at && @counted < @size
          @counted_line += 1 if @src[@counted] == "\n"
          @counted += 1
        end
        @counted_line
      end

      def digit?(c) = c >= "0" && c <= "9"
      def ident_start?(c) = (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "_"
      def ident_char?(c) = ident_start?(c) || digit?(c)
      def blank?(c) = c == " " || c == "\t" || c == "\n" || c == "\r"

      # The character at i, a blank past the end.
      def char(i) = i < @size ? @src[i].to_s : " "

      def token(kind, text, at, body, flags = "", opens = false)
        ExprToken.new(kind, text, @spaced, @src_at + at, @src_at + body, flags, opens, line_at(at), @src)
      end

      # Notes what was just read: the state after it, and its text when it is
      # an operator or a keyword ("" for a value).
      def ended(state, last = "")
        @state = state
        @last = last
        nil
      end

      # A literal whose text starts at body; the reading goes on at `after`.
      def literal(kind, text, at, body, after, flags = "")
        @i = after
        ended(:end)
        token(kind, text, at, body, flags)
      end

      # --- blanks, comments, newlines ---------------------------------------

      # Steps over blanks and comments. Where a newline on the way ends a
      # statement: its index; else -1.
      def skip_blanks
        while @i < @size
          c = @src[@i]
          if c == "\n"
            at = @i
            @i += 1
            return at if ends_statement?
          elsif c == "\\" && (char(@i + 1) == "\n" || (char(@i + 1) == "\r" && char(@i + 2) == "\n"))
            @i += 2
          elsif c == "#"
            @i += 1 while @i < @size && @src[@i] != "\n"
            @spaced = true
            return -1 if @i >= @size

            next
          elsif !blank?(c.to_s)
            return -1
          else
            @i += 1
          end
          @spaced = true
        end
        -1
      end

      def ends_statement?
        return false if @state == :begin
        return false unless @open.empty? || @open.last == "s" || @open.last == "w"

        i = @i
        while i < @size && (blank?(@src[i]) || @src[i] == "#")
          if @src[i] == "#"
            i += 1 while i < @size && @src[i] != "\n"
          else
            i += 1
          end
        end
        return false if char(i) == "." && char(i + 1) != "."

        !(char(i) == "&" && char(i + 1) == ".")
      end

      def newline_token(at)
        ended(:begin, "\n")
        end_condition
        token(:term, "\n", at, at)
      end

      # Behind the condition of a loop a `do` is a block's.
      def end_condition
        @open[@open.size - 1] = "s" if @open.last == "w"
        nil
      end

      # --- names -------------------------------------------------------------

      def word(at)
        after_dot = @last == "." || @last == "&."
        stop = name_end(at)
        stop = constant_end(at, stop) if !after_dot && @src[at] >= "A" && @src[at] <= "Z"
        text = @src[at, stop - at].to_s
        @i = stop
        # After a ternary's `?` the colon is the ternary's (`x ? y: z`).
        if char(stop) == ":" && char(stop + 1) != ":" && !after_dot && @last != "?"
          @i = stop + 1
          ended(:begin, ":")
          return token(:label, text, at, at)
        end
        name_read(text, after_dot)
        token(:ident, text, at, at)
      end

      # The state after a name.
      def name_read(text, after_dot)
        return ended(:arg) if after_dot
        return keyword(text) if KEYWORDS.include?(text)
        return ended(:end) if VALUES.include?(text) || @names.local?(text)

        sure = @names.certain? || text == "yield" || text.end_with?("?") || text.end_with?("!")
        ended(sure ? :arg : :name)
      end

      def keyword(text)
        if text == "do"
          @open.last == "w" ? end_condition : @open << "s"
        elsif text == "end"
          @open.pop unless @open.empty?
        elsif LOOPS.include?(text)
          @open << "w" if @state == :begin
        elsif text == "case" || text == "begin" || (@state == :begin && CONDITIONS.include?(text))
          @open << "s"
        end
        # `next if x`, `next [1]`
        return ended(:arg, text) if text == "next" || text == "break"

        ended(VALUES.include?(text) ? :end : :begin, text)
      end

      # The end of a method's or a variable's name that starts at i, with its
      # trailing ? or ! (`empty?`, `save!`) unless that starts `?x`, `!=` and
      # the like.
      def name_end(i)
        j = i
        j += 1 while j < @size && ident_char?(@src[j])
        if char(j) == "?" || char(j) == "!"
          nxt = char(j + 1)
          j += 1 unless ident_char?(nxt) || nxt == "=" || nxt == "\"" || nxt == "'" || nxt == "@"
        end
        j
      end

      # `Foo::Bar` is one name.
      def constant_end(at, stop)
        j = stop
        while char(j) == ":" && char(j + 1) == ":" && char(j + 2) >= "A" && char(j + 2) <= "Z"
          j += 2
          j += 1 while j < @size && ident_char?(@src[j])
        end
        j
      end

      def instance_variable(at)
        j = at + 1
        j += 1 while j < @size && ident_char?(@src[j])
        fail_at(at, "unexpected character '@'") if j == at + 1 || digit?(@src[at + 1])
        literal(:ivar, @src[at + 1, j - at - 1].to_s, at, at + 1, j)
      end

      # --- numbers ------------------------------------------------------------

      def number(at)
        prefix = char(at + 1).downcase
        return based_number(at, prefix) if @src[at] == "0" && (prefix == "x" || prefix == "b" || prefix == "o")

        kind = :int
        j = digits_end(at)
        if char(j) == "." && digit?(char(j + 1))
          kind = :float
          j = digits_end(j + 1)
        end
        if char(j).downcase == "e" && exponent?(j + 1)
          kind = :float
          j += 1 if char(j + 1) == "-" || char(j + 1) == "+"
          j = digits_end(j + 1)
        end
        odd_number(at, j) if ident_char?(char(j))
        text = @src[at, j - at].delete("_")
        if kind == :int && text.length > 1 && text[0] == "0"
          text.each_char { |c| fail_at(at, "'#{text}' is no octal number") if c > "7" }
          text = text.to_i(8).to_s
        end
        in_range(at, text) if kind == :int
        literal(kind, text, at, at, j)
      end

      def exponent?(i) = digit?(char(i)) || ((char(i) == "-" || char(i) == "+") && digit?(char(i + 1)))

      def digits_end(i)
        j = i
        j += 1 while j < @size && (digit?(@src[j]) || (@src[j] == "_" && digit?(char(j + 1))))
        j
      end

      # 0xff, 0b101 and 0o17.
      def based_number(at, prefix)
        base = prefix == "x" ? 16 : (prefix == "b" ? 2 : 8)
        digits = "0123456789abcdef"[0, base].to_s
        j = at + 2
        j += 1 while j < @size && (digits.include?(@src[j].downcase) || (@src[j] == "_" && j > at + 2))
        odd_number(at, j) if j == at + 2 || ident_char?(char(j))
        text = @src[at + 2, j - at - 2].delete("_")
        most = prefix == "x" ? 15 : (prefix == "b" ? 62 : 20)
        fail_at(at, "the number is too large") if text.length > most
        literal(:int, text.to_i(base).to_s, at, at, j)
      end

      def odd_number(at, j)
        fail_at(at, "a number like '#{@src[at, name_end(j) - at]}' is not supported in templates")
      end

      # An Integer has 64 bits in the compiled program.
      def in_range(at, text)
        most = "9223372036854775807"
        return nil if text.length < most.length || (text.length == most.length && text <= most)

        fail_at(at, "the number is too large")
      end

      # --- quotes --------------------------------------------------------------

      def quoted_end(at, body, open, close, interpolation, what = "string")
        j = close_of(body, open, close, interpolation)
        fail_at(at, "unterminated #{what}") if j < 0
        j
      end

      def double_quoted(at)
        j = quoted_end(at, at + 1, "\"", "\"", true)
        text = @src[at + 1, j - at - 1].to_s
        return literal(:dstr, text, at, at + 1, j + 1) unless quoted_label?(j + 1)

        literal(:dlabel, text, at, at + 1, j + 2)
      end

      def single_quoted(at)
        j = quoted_end(at, at + 1, "'", "'", false)
        text = plain(@src[at + 1, j - at - 1].to_s, "'", "'")
        return literal(:str, text, at, at + 1, j + 1) unless quoted_label?(j + 1)

        literal(:label, text, at, at + 1, j + 2)
      end

      # Whether the `:` at i, right after a closing quote, makes the string a
      # key (`"data-id": 1`), and the value starts behind it. A ternary's
      # `"a" : "b"` is spaced, and its `? "a": "b"` is no key.
      def quoted_label?(i)
        return false unless i < @size && @src[i] == ":" && char(i + 1) != ":"

        @last != "?" && (blank?(char(i + 1)) || @last == "{" || @last == "," || @last == "(")
      end

      # Text in which a backslash only hides itself and the delimiters.
      def plain(raw, open, close)
        text = raw.include?("\r") ? raw.gsub("\r\n", "\n") : raw
        return text unless text.include?("\\")

        buf = +""
        i = 0
        while i < text.length
          nxt = i + 1 < text.length ? text[i + 1].to_s : ""
          if text[i] == "\\" && (nxt == "\\" || nxt == open || nxt == close)
            buf << nxt
            i += 2
          else
            buf << text[i]
            i += 1
          end
        end
        "#{buf}"
      end

      def colon(at)
        nxt = char(at + 1)
        opens = @state == :begin || (@spaced && @state != :end)
        return operator(at) if nxt == ":" || !opens
        if nxt == "\""
          j = quoted_end(at, at + 2, "\"", "\"", true)
          return literal(:dsym, @src[at + 2, j - at - 2].to_s, at, at + 2, j + 1)
        elsif nxt == "'"
          j = quoted_end(at, at + 2, "'", "'", false)
          return literal(:sym, plain(@src[at + 2, j - at - 2].to_s, "'", "'"), at, at + 2, j + 1)
        elsif ident_start?(nxt)
          j = name_end(at + 1)
          return literal(:sym, @src[at + 1, j - at - 1].to_s, at, at + 1, j)
        end
        SYMBOL_OPERATORS.each do |op|
          return literal(:sym, op, at, at + 1, at + 1 + op.length) if @src[at + 1, op.length] == op
        end
        operator(at)
      end

      # `?a`, the text "a". Behind a name that may be a local, the `?` is the
      # ternary's.
      def character?(at)
        return false unless value_opens?(at, 1) && at + 1 < @size && !blank?(char(at + 1))

        char(at + 1) == "\\" || !ident_char?(char(at + 1)) || !ident_char?(char(at + 2))
      end

      def character(at)
        nxt = char(at + 1)
        return literal(:str, nxt, at, at + 1, at + 2) unless nxt == "\\"

        # One escape: `?\n`, `?\u{e9}`, `?\x41`.
        stop = at + 3
        if "xu".include?(char(at + 2))
          stop += 1 while stop < @size && (ident_char?(@src[stop]) || @src[stop] == "{" || @src[stop] == "}")
        end
        literal(:dstr, @src[at + 1, stop - at - 1].to_s, at, at + 1, stop)
      end

      # --- percent literals and regular expressions -----------------------------

      # Whether the value that starts with the operator at `at` (of `size`
      # characters) is an argument or an operand, not the operator's right
      # side.
      def value_opens?(at, size)
        return true if @state == :begin

        @state == :arg && @spaced && !blank?(char(at + size)) && char(at + size) != "="
      end

      def percent_literal?(at)
        nxt = char(at + 1)
        typed = "wWiIqQrsx".include?(nxt) && !ident_char?(char(at + 2)) && !blank?(char(at + 2))
        return typed && @spaced && char(at + 2) != "=" if @state == :name
        return false unless value_opens?(at, 1)
        return true if typed

        !ident_char?(nxt) && !blank?(nxt)
      end

      def percent_literal(at)
        type = ident_start?(char(at + 1)) ? char(at + 1) : "Q"
        body = at + (ident_start?(char(at + 1)) ? 3 : 2)
        open = char(body - 1)
        close = closing(open)
        return regex(at, body, open, close) if type == "r"

        fail_at(at, "%x( ) is not supported in templates") if type == "x"
        j = quoted_end(at, body, open, close, type == "Q" || type == "W" || type == "I")
        text = @src[body, j - body].to_s
        case type
        when "q" then literal(:str, plain(text, open, close), at, body, j + 1)
        when "s" then literal(:sym, plain(text, open, close), at, body, j + 1)
        when "w" then literal(:words, text, at, body, j + 1)
        when "i" then literal(:symbols, text, at, body, j + 1)
        when "W" then literal(:dwords, text, at, body, j + 1)
        when "I" then literal(:dsymbols, text, at, body, j + 1)
        else literal(:dstr, text, at, body, j + 1)
        end
      end

      def closing(open)
        case open
        when "(" then ")"
        when "[" then "]"
        when "{" then "}"
        when "<" then ">"
        else open
        end
      end

      def regex(at, body, open, close)
        j = quoted_end(at, body, open, close, true, "regular expression")
        stop = j + 1
        stop += 1 while stop < @size && ident_char?(@src[stop])
        flags = @src[j + 1, stop - j - 1].to_s
        flags.each_char do |c|
          fail_at(at, "the option '#{c}' of a regular expression is not supported") unless "imx".include?(c)
        end
        text = @src[body, j - body].to_s
        text = text.gsub("\\/", "/") if open == "/"
        literal(:regex, text, at, body, stop, flags)
      end

      # --- operators ----------------------------------------------------------

      def operator(at)
        op = operator_at(at)
        fail_at(at, "unexpected character '#{@src[at]}'") if op.empty?
        return character(at) if op == "?" && character?(at)

        heredoc(at) if op == "<<"
        opens = opens?(op, at)
        @i = at + op.length
        bracket(op, opens)
        ended(op == ")" || op == "]" || op == "}" ? :end : :begin, op)
        token(:op, op, at, at, "", opens)
      end

      def operator_at(at)
        OPERATORS.each { |op| return op if @src[at, op.length] == op }
        ""
      end

      def opens?(op, at)
        case op
        when "-", "+", "*", "**" then value_opens?(at, op.length)
        when "&" then @state == :begin || (@state != :end && @spaced && !blank?(char(at + 1)))
        when "[" then starts?
        when "(" then starts? && !(@last == "." || @last == "&." || @last == "->")
        when "{" then @state == :begin && @last != "->"
        when "!", "~", "->" then @state != :end
        when "..", "..." then @state == :begin
        else false
        end
      end

      # Whether a bracket here starts a value and belongs to nothing before it.
      def starts? = @state == :begin || (@state != :end && @spaced)

      def bracket(op, opens)
        case op
        when "(" then @open << (opens ? "s" : "(")
        when "[" then @open << "["
        when "{" then @open << (opens ? "{" : "s")
        when ")", "]", "}" then @open.pop unless @open.empty?
        end
        nil
      end

      def heredoc(at)
        nxt = char(at + 2)
        marked = (nxt == "~" || nxt == "-") && heredoc_name?(char(at + 3))
        bare = @state != :name && value_opens?(at, 2) && heredoc_name?(nxt)
        return nil unless (marked && @state != :end) || bare

        fail_at(at, "a heredoc is not supported in templates")
      end

      def heredoc_name?(c) = ident_start?(c) || c == "\"" || c == "'"
    end
  end
end
