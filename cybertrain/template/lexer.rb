# Cybertrain::Template::Lexer -- splits an ERB-syntax template into tokens.
#
#   <% code %>   <%= escaped output %>   <%== raw output %>   <%# comment %>
#
# Blanks and line ends are Rails': a <% %> or <%# %> tag that stands alone on
# its line takes its indentation and the line end with it, so control flow
# does not leave blank lines in the HTML; any other prints what is around it.
# `<%-` and `-%>` change nothing there. `<%= x -%>` drops the line end behind
# it. A line end of the text is "\n" in the page, "\r\n" in the source or not.
# `<%% x %>` is the text `<% x %>`, and %%> a literal "%>" inside a tag.
require "cybertrain/template/ast"
require "cybertrain/ident"

module Cybertrain
  module Template
    class Token
      # kind: :text :code :output :output_raw :comment
      # src_at: the character offset in the source where text starts, for a
      # tag its code after the blanks (see the top of ast.rb).
      # blank_lines: how many lines those blanks end.
      # names_locals: whether it is the comment that says which locals the
      # template takes.
      attr_reader :kind, :text, :line, :src_at, :names_locals

      def initialize(kind, text, line, src_at = -1, blank_lines = 0, names_locals = false)
        @kind = kind
        @text = text
        @line = line
        @src_at = src_at
        @blank_lines = blank_lines
        @names_locals = names_locals
      end

      # The line text starts on, where `line` is the one of the `<%`.
      def code_line = @line + @blank_lines

      # The framework reads a tag's source through tag_text: a `t.text` call
      # also matches Schema::Table#text (the `t.text :body` DSL) once both
      # files are in one program, which widened every tag's source to an
      # untyped value and silently dropped keyword arguments such as
      # `render "form", post: @post` (spikes/NOTES.md rule 41).
      def tag_text = @text
    end

    module Lexer
      def self.tokenize(source, name)
        tokens = Array.new(0) { Token.new(:text, "", 0) }
        text = +""
        text_line = 1
        text_at = 0
        line = 1
        pos = 0
        n = source.length
        # Whether the tag before, when nothing stands between, ended its line.
        fresh_line = true
        while pos < n
          open = source.index("<%", pos)
          if open.nil?
            text << source[pos, n - pos]
            break
          end
          chunk = source[pos, open - pos]
          text << chunk
          line += chunk.count("\n")
          if source[open + 2] == "%"
            close = source.index("%>", open + 3)
            stop = close.nil? ? open + 3 : close + 2
            text << (close.nil? ? "<%%" : "<%#{source[open + 3, stop - open - 3]}")
            line += source[open, stop - open].count("\n")
            pos = stop
            next
          end

          tag_line = line
          kind = :code
          start = open + 2
          c = source[start]
          if c == "="
            if source[start + 1] == "="
              kind = :output_raw
              start += 2
            else
              kind = :output
              start += 1
            end
          elsif c == "#"
            kind = :comment
            start += 1
          elsif c == "-"
            start += 1
          end

          # Find the closing %>, turning each %%> on the way into a literal %>.
          code = +""
          close = -1
          j = start
          while close < 0
            k = source.index("%>", j)
            raise SyntaxError.new("#{name}:#{tag_line}: unterminated <% tag", open) if k.nil?
            if k > j && source[k - 1] == "%"
              code << source[j, k - 1 - j] << "%>"
              j = k + 2
            else
              code << source[j, k - j]
              close = k
            end
          end
          line += source[open, close - open].count("\n")
          pos = close + 2

          dashed = code.end_with?("-")
          code = code[0, code.length - 1] if dashed

          line_end = line_end_after(source, pos)
          indent = indentation(text, fresh_line)
          fresh_line = line_end >= 0
          prints = kind == :output || kind == :output_raw
          if fresh_line && (prints ? dashed : indent >= 0)
            text = text[0, text.length - indent] unless prints
            pos = line_end
            line += 1
          end

          # Locals, rooted: a String made in the argument itself can be freed
          # by the collection inside `new` (see SafeString.of).
          unless text.empty?
            literal = line_ends(text)
            tokens << Token.new(:text, literal, text_line, text_at)
          end
          stripped = code.strip
          blanks = leading_blanks(code)
          names_locals = kind == :comment && blanks > 0 && stripped.match?(LOCALS)
          tokens << Token.new(kind, stripped, tag_line, start + blanks, code[0, blanks].to_s.count("\n"), names_locals)
          text = +""
          text_line = line
          text_at = pos
        end
        unless text.empty?
          literal = line_ends(text)
          tokens << Token.new(:text, literal, text_line, text_at)
        end
        tokens
      end

      # Text as the page has it.
      def self.line_ends(text)
        text.include?("\r") ? text.gsub("\r\n", "\n") : "#{text}"
      end

      # How many characters `strip` takes off the front of text.
      def self.leading_blanks(text)
        text.length - text.lstrip.length
      end

      # How many spaces and tabs text, which stands before a tag, has at its
      # end, -1 when the line has more than those before the tag. fresh_line:
      # whether text starts at the beginning of a line.
      def self.indentation(text, fresh_line)
        i = text.length - 1
        while i >= 0
          c = text[i]
          return text.length - 1 - i if c == "\n"
          return -1 unless c == " " || c == "\t"
          i -= 1
        end
        fresh_line ? text.length : -1
      end

      # Just past the line end that follows pos, but for blanks at once; -1
      # without one.
      def self.line_end_after(source, pos)
        i = pos
        i += 1 while source[i] == " " || source[i] == "\t"
        i += 1 if source[i] == "\r" && source[i + 1] == "\n"
        source[i] == "\n" ? i + 1 : -1
      end

      # Rails' strict locals, `<%# locals: (post:, title:) %>`. With no blank
      # before `locals:` or before the `(`, or over several lines, it is a
      # comment like any other, as in Rails.
      LOCALS = /\Alocals:\s+\(.*\)/

      # Whether such a comment says which locals a partial takes
      # (Parser.strict_locals reads it).
      def self.strict_locals?(tokens) = locals_comment_index(tokens) >= 0

      # Which token is that comment, -1 without one.
      def self.locals_comment_index(tokens)
        i = 0
        while i < tokens.size
          t = tokens[i]
          return i if t.names_locals

          i += 1
        end
        -1
      end

      # A template-language identifier (a `locals:` name, a block parameter):
      # the lowercase subset of Ident.column?, leading `_` allowed.
      def self.identifier?(s)
        Ident.snake_case?(s)
      end
    end
  end
end
