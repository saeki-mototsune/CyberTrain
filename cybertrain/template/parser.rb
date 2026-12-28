# Cybertrain::Template::Parser -- turns lexer tokens into the AST.
#
# Two levels: TreeBuilder nests the template's tags (if/elsif/else/unless,
# each, helper blocks, end) into a node tree, and ExprParser parses the Ruby
# subset inside one tag (docs/guide/template-language.md) with Ruby's precedence:
#
#   ?:  <  ||  <  &&  <  == !=  <  < > <= >=  <  + -  <  * / %  <  ! -  <  . &. []
#
# Anything outside the subset is a SyntaxError "<name>:<line>: <what>".
require "cybertrain/template/ast"
require "cybertrain/template/lexer"

module Cybertrain
  module Template
    module Parser
      def self.parse(tokens, name)
        TreeBuilder.new(name).build(tokens)
      end

      # One statement outside any template: `name = expr` (an AssignNode) or
      # an expression, what the console reads per line. `constants: true`
      # (the console's) parses a capitalised name such as `Article` into a
      # ConstRef, which the interpreter resolves through the helpers'
      # `constant(name)` hook; with the default a constant is the same
      # SyntaxError as in a template.
      def self.parse_statement(source, name, line, constants: false)
        ExprParser.new(source, name, line, constants: constants).parse_statement
      end
    end

    # One token of an expression. `spaced` records whitespace before it,
    # which separates `foo (x)`/`foo [x]` from `foo(x)`/`foo[x]` and marks
    # the start of a parenthesis-free argument list (`link_to "Show", post`).
    class ExprToken
      # tok_kind: :int :float :str :dstr :sym :ivar :ident :label :op :eof
      # tok_at: its first character (a quote, `@` or `:` included), as src_at.
      attr_reader :tok_kind, :tok_text, :spaced, :tok_at

      def initialize(tok_kind, tok_text, spaced, tok_at)
        @tok_kind = tok_kind
        @tok_text = tok_text
        @spaced = spaced
        @tok_at = tok_at
      end
    end

    class ExprParser
      KEYWORDS = %w[and or not do end if unless elsif else then while until case when def class module begin rescue return]

      # constants: true turns a capitalised name into a ConstRef (the
      # console); false, the default, refuses it as templates always have.
      # src_at: where source starts in the template (ast.rb).
      def initialize(source, name, line, src_at: 0, constants: false)
        @src = source
        @src_at = src_at
        # What an error is reported at: the character or token being read.
        @fault_at = src_at
        @name = name
        @line = line
        @constants = constants
        @toks = Array.new(0) { ExprToken.new(:eof, "", false, 0) }
        @pos = 0
        @command_depth = 0
        tokenize_source
      end

      def parse_all
        e = parse_ternary
        unexpected(peek) unless peek.tok_kind == :eof
        e
      end

      # A `when` tag's values: one or more expressions separated by commas.
      def parse_list
        items = Node.list
        items << parse_ternary
        items << parse_ternary while accept_op(",")
        t = peek
        error("'#{t.tok_text}' is not supported in templates") if t.tok_kind == :ident && KEYWORDS.include?(t.tok_text)
        unexpected(t) unless t.tok_kind == :eof
        items
      end

      # A code tag's content: `name = expr` or an expression.
      def parse_statement
        if @toks.size > 2 && @toks[0].tok_kind == :ident && op_token?(@toks[1], "=")
          name = @toks[0].tok_text
          @pos = 2
          return AssignNode.new(name, parse_all)
        end
        parse_all
      end

      private

      def error(message)
        raise SyntaxError.new("#{@name}:#{@line}: #{message}", @fault_at)
      end

      def unexpected(tok)
        @fault_at = tok.tok_at
        if tok.tok_kind == :eof
          error("unexpected end of expression in '#{@src}'")
        else
          error("unexpected '#{tok.tok_text}' in '#{@src}'")
        end
      end

      # --- tokenizer ------------------------------------------------------

      def digit?(c) = c >= "0" && c <= "9"
      def ident_start?(c) = (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "_"
      def ident_char?(c) = ident_start?(c) || digit?(c)

      def push(kind, text, spaced)
        @toks << ExprToken.new(kind, text, spaced, @fault_at)
        nil
      end

      def tokenize_source
        s = @src
        n = s.length
        i = 0
        spaced = false
        while i < n
          c = s[i]
          if c == " " || c == "\t" || c == "\n" || c == "\r"
            spaced = true
            i += 1
            next
          end
          @fault_at = @src_at + i
          if digit?(c)
            j = i
            j += 1 while j < n && (digit?(s[j]) || s[j] == "_")
            kind = :int
            if j + 1 < n && s[j] == "." && digit?(s[j + 1])
              kind = :float
              j += 1
              j += 1 while j < n && (digit?(s[j]) || s[j] == "_")
            end
            push(kind, s[i, j - i].delete("_"), spaced)
            i = j
          elsif c == "\""
            j = skip_double_quoted(s, i + 1)
            text = s[i + 1, j - i - 1].to_s
            if quoted_label?(s, j + 1)
              # `"data-id": 1`, a quoted key as Ruby writes it.
              error("a quoted key takes no interpolation in '#{@src}'") if text.include?("\#{") || text.include?("\\")
              push(:label, text, spaced)
              i = j + 2
            else
              push(:dstr, text, spaced)
              i = j + 1
            end
          elsif c == "'"
            buf = +""
            j = i + 1
            while j < n && s[j] != "'"
              if s[j] == "\\" && j + 1 < n && (s[j + 1] == "'" || s[j + 1] == "\\")
                buf << s[j + 1]
                j += 2
              else
                buf << s[j]
                j += 1
              end
            end
            error("unterminated string") if j >= n
            if quoted_label?(s, j + 1)
              push(:label, buf, spaced)
              i = j + 2
            else
              push(:str, buf, spaced)
              i = j + 1
            end
          elsif c == "@"
            j = i + 1
            j += 1 while j < n && ident_char?(s[j])
            error("unexpected character '@'") if j == i + 1
            push(:ivar, s[i + 1, j - i - 1], spaced)
            i = j
          elsif ident_start?(c)
            j = name_end(s, i)
            word = s[i, j - i]
            if j < n && s[j] == ":" && !(j + 1 < n && s[j + 1] == ":")
              push(:label, word, spaced)
              i = j + 1
            else
              push(:ident, word, spaced)
              i = j
            end
          elsif c == ":" && i + 1 < n && ident_start?(s[i + 1])
            j = name_end(s, i + 1)
            push(:sym, s[i + 1, j - i - 1], spaced)
            i = j
          else
            two = i + 1 < n ? s[i, 2] : ""
            if two == "==" || two == "!=" || two == "<=" || two == ">=" || two == "&&" || two == "||" || two == "&." ||
               two == "=>"
              push(:op, two, spaced)
              i += 2
            elsif "<>+-*/%!?:.,()[]{}=|".index(c)
              push(:op, c, spaced)
              i += 1
            else
              error("unexpected character '#{c}'")
            end
          end
          spaced = false
        end
        @fault_at = @src_at + n
        push(:eof, "", spaced)
        @fault_at = @src_at
      end

      # Whether the `:` at i, right after a closing quote, makes the string
      # a key (`"data-id": 1`): not `::`, a space or the end after it (a
      # ternary's `"a" : "b"` is spaced), and not right after a `?`.
      def quoted_label?(s, i)
        return false unless i < s.length && s[i] == ":"
        # A ternary's branch (`on ? "yes": "no"`), as Ruby reads it.
        return false if !@toks.empty? && op_token?(@toks.last, "?")
        return true if i + 1 >= s.length

        nxt = s[i + 1]
        nxt == " " || nxt == "\t"
      end

      # The end of a method/variable name starting at i, including a trailing
      # ? or ! (`empty?`, `save!`) unless it starts `?x`, `!=` and the like.
      def name_end(s, i)
        n = s.length
        j = i
        j += 1 while j < n && ident_char?(s[j])
        if j < n && (s[j] == "?" || s[j] == "!")
          nxt = j + 1 < n ? s[j + 1] : " "
          j += 1 unless ident_char?(nxt) || nxt == "=" || nxt == "\"" || nxt == "'" || nxt == "@"
        end
        j
      end

      # Index of the closing quote of a "..." literal whose content starts at i.
      def skip_double_quoted(s, i)
        n = s.length
        j = i
        while j < n
          c = s[j]
          if c == "\\"
            j += 2
          elsif c == "\""
            return j
          elsif c == "#" && j + 1 < n && s[j + 1] == "{"
            j = skip_interpolation(s, j + 2)
          else
            j += 1
          end
        end
        error("unterminated string")
        j
      end

      # Index just past the "}" closing an interpolation whose code starts at i.
      def skip_interpolation(s, i)
        n = s.length
        depth = 1
        j = i
        while j < n
          c = s[j]
          if c == "{"
            depth += 1
          elsif c == "}"
            depth -= 1
            return j + 1 if depth == 0
          elsif c == "\"" || c == "'"
            j += 1
            j += (s[j] == "\\" ? 2 : 1) while j < n && s[j] != c
          end
          j += 1
        end
        error("unterminated string")
        j
      end

      # "text #{expr} more" -> StrLit, or Interp of StrLit pieces and expressions.
      # raw starts right after the quote at src_at.
      def string_node(raw, src_at)
        parts = Node.list
        buf = +""
        interpolated = false
        n = raw.length
        i = 0
        while i < n
          c = raw[i]
          if c == "\\" && i + 1 < n
            buf << unescape(raw[i + 1])
            i += 2
          elsif c == "#" && i + 1 < n && raw[i + 1] == "{"
            close = skip_interpolation(raw, i + 2)
            unless buf.empty?
              literal = "#{buf}" # a local, rooted: see SafeString.of
              parts << StrLit.new(literal)
            end
            buf = +""
            inner = raw[i + 2, close - i - 3].to_s
            inner_at = src_at + i + 3
            parts << ExprParser.new(inner, @name, @line, src_at: inner_at, constants: @constants).parse_all
            interpolated = true
            i = close
          else
            buf << c
            i += 1
          end
        end
        tail = "#{buf}"
        return StrLit.new(tail, src_at) unless interpolated

        parts << StrLit.new(tail) unless tail.empty?
        Interp.new(parts, src_at)
      end

      def unescape(c)
        case c
        when "n" then "\n"
        when "t" then "\t"
        when "r" then "\r"
        when "0" then "\0"
        when "e" then "\e"
        when "s" then " "
        else c
        end
      end

      # --- parser ---------------------------------------------------------

      def peek = @toks[@pos]

      def advance
        t = @toks[@pos]
        @fault_at = t.tok_at
        @pos += 1 if @pos < @toks.size - 1
        t
      end

      def op_token?(tok, text) = tok.tok_kind == :op && tok.tok_text == text

      def accept_op(text)
        return false unless op_token?(peek, text)

        advance
        true
      end

      def expect_op(text)
        unexpected(peek) unless accept_op(text)
      end

      def parse_ternary
        cond = parse_or
        return cond unless accept_op("?")

        a = parse_ternary
        expect_op(":")
        Ternary.new(cond, a, parse_ternary)
      end

      def parse_or
        left = parse_and
        left = BinOp.new("||", left, parse_and, @line) while accept_op("||")
        left
      end

      def parse_and
        left = parse_equality
        left = BinOp.new("&&", left, parse_equality, @line) while accept_op("&&")
        left
      end

      def parse_equality
        left = parse_comparison
        while op_token?(peek, "==") || op_token?(peek, "!=")
          op = advance.tok_text
          left = BinOp.new(op, left, parse_comparison, @line)
        end
        left
      end

      def parse_comparison
        left = parse_additive
        while op_token?(peek, "<") || op_token?(peek, ">") || op_token?(peek, "<=") || op_token?(peek, ">=")
          op = advance.tok_text
          left = BinOp.new(op, left, parse_additive, @line)
        end
        left
      end

      def parse_additive
        left = parse_multiplicative
        while op_token?(peek, "+") || op_token?(peek, "-")
          op = advance.tok_text
          left = BinOp.new(op, left, parse_multiplicative, @line)
        end
        left
      end

      def parse_multiplicative
        left = parse_unary
        while op_token?(peek, "*") || op_token?(peek, "/") || op_token?(peek, "%")
          op = advance.tok_text
          left = BinOp.new(op, left, parse_unary, @line)
        end
        left
      end

      def parse_unary
        return NotNode.new(parse_unary) if accept_op("!")
        return parse_postfix(parse_primary) unless accept_op("-")

        minus_at = @fault_at
        t = peek
        if t.tok_kind == :int && !t.spaced
          advance
          return parse_postfix(IntLit.new(-t.tok_text.to_i, minus_at))
        end
        if t.tok_kind == :float && !t.spaced
          advance
          return parse_postfix(FloatLit.new(-t.tok_text.to_f, minus_at))
        end
        BinOp.new("-", IntLit.new(0), parse_unary, @line)
      end

      def parse_postfix(start)
        e = start
        loop do
          if op_token?(peek, ".") || op_token?(peek, "&.")
            safe = advance.tok_text == "&."
            t = advance
            unexpected(t) unless t.tok_kind == :ident
            e = parse_call(e, t.tok_text, safe, t.tok_at)
          elsif op_token?(peek, "[") && !peek.spaced
            advance
            index = parse_ternary
            expect_op("]")
            e = IndexNode.new(e, index, @line)
          else
            break
          end
        end
        e
      end

      def parse_primary
        t = advance
        case t.tok_kind
        when :int then IntLit.new(t.tok_text.to_i, t.tok_at)
        when :float then FloatLit.new(t.tok_text.to_f, t.tok_at)
        when :str then StrLit.new(t.tok_text, t.tok_at)
        when :dstr then string_node(t.tok_text, t.tok_at)
        when :sym then SymLit.new(t.tok_text, t.tok_at)
        when :ivar then IVar.new(t.tok_text, t.tok_at)
        when :ident then identifier(t.tok_text, t.tok_at)
        when :op then bracketed(t)
        else
          unexpected(t)
          NilLit.new
        end
      end

      def identifier(word, src_at)
        case word
        when "nil" then return NilLit.new(src_at)
        when "true" then return TrueLit.new(src_at)
        when "false" then return FalseLit.new(src_at)
        end
        if word[0] >= "A" && word[0] <= "Z"
          return ConstRef.new(word, @line) if @constants

          error("constants are not supported: '#{word}'")
        end
        error("'#{word}' is not supported in templates") if KEYWORDS.include?(word)
        t = peek
        no_receiver_block! if op_token?(t, "{")
        if word == "yield" || (op_token?(t, "(") && !t.spaced) || command_arg_start?(t) || cache_array_start?(word, t)
          return parse_call(nil, word, false, src_at)
        end
        LVar.new(word, @line, src_at)
      end

      def bracketed(t)
        if t.tok_text == "("
          e = parse_ternary
          expect_op(")")
          return e
        end
        if t.tok_text == "["
          items = Node.list
          unless accept_op("]")
            items << parse_ternary
            items << parse_ternary while accept_op(",")
            expect_op("]")
          end
          return ArrayLit.new(items, t.tok_at)
        end
        if t.tok_text == "{"
          keys = Array.new(0) { "" }
          values = Node.list
          key_ats = Array.new(0) { 0 }
          key_texts = Array.new(0) { "" }
          unless accept_op("}")
            loop do
              key_ats << peek.tok_at
              key_texts << (rocket_key? && peek.tok_kind != :sym ? "text" : "")
              keys << parse_key
              values << parse_ternary
              break unless accept_op(",")
            end
            expect_op("}")
          end
          return HashLit.new(keys, values, key_ats, key_texts, t.tok_at)
        end
        unexpected(t)
        NilLit.new
      end

      # `link_to "Show", post`: a name followed by a spaced argument opens a
      # parenthesis-free argument list. Only the outermost call gets one, so
      # `link_to "x", post_path post` is not guessed at.
      def command_arg_start?(t)
        return false unless t.spaced && @command_depth == 0

        case t.tok_kind
        when :int, :float, :str, :dstr, :sym, :ivar, :label then true
        when :ident then !KEYWORDS.include?(t.tok_text)
        else false
        end
      end

      # `cache [:v2, post] do` (D153): the fragment helpers' key may be an
      # Array without parentheses, as in Rails. Only for them: `items [0]`
      # elsewhere would read a local's element as a call.
      def cache_array_start?(word, t)
        return false unless t.spaced && @command_depth == 0 && op_token?(t, "[")

        word == "cache" || word == "cache_if" || word == "cache_unless"
      end

      def parse_call(recv, name, safe, src_at)
        args = Node.list
        kw_names = Array.new(0) { "" }
        kw_values = Node.list
        kw_ats = Array.new(0) { 0 }
        t = peek
        if op_token?(t, "(") && !t.spaced
          advance
          @command_depth += 1
          unless accept_op(")")
            loop do
              parse_argument(args, kw_names, kw_values, kw_ats)
              break unless accept_op(",")
            end
            expect_op(")")
          end
          @command_depth -= 1
        elsif command_arg_start?(t) || (recv.nil? && cache_array_start?(name, t))
          @command_depth += 1
          loop do
            parse_argument(args, kw_names, kw_values, kw_ats)
            break unless accept_op(",")
          end
          @command_depth -= 1
        end
        call = Call.new(recv, name, args, kw_names, kw_values, safe, @line, kw_ats, src_at)
        if op_token?(peek, "{")
          no_receiver_block! if recv.nil?
          advance
          call.call_block = parse_brace_block
        end
        call
      end

      def no_receiver_block!
        error("a { } block needs a receiver (helper calls take do ... end)")
      end

      # `{ |a, b| expr }` after its `{`: one expression, at most two parameters.
      # Whether the next tokens are a key written with `=>`: a String
      # without interpolation or a Symbol, then `=>`.
      def rocket_key?
        t = peek
        return false unless t.tok_kind == :str || t.tok_kind == :dstr || t.tok_kind == :sym
        @pos + 1 < @toks.size && op_token?(@toks[@pos + 1], "=>")
      end

      # One key of a Hash or of the keyword arguments, as a String: `name:`,
      # `"data-id":`, or `"data-id" =>` / `:name =>` (the keys of a template
      # Hash are Strings either way).
      def parse_key
        if rocket_key?
          k = advance
          advance
          if k.tok_kind == :dstr && (k.tok_text.include?("\#{") || k.tok_text.include?("\\"))
            error("a quoted key takes no interpolation in '#{@src}'")
          end
          return k.tok_text
        end
        k = advance
        unexpected(k) unless k.tok_kind == :label
        k.tok_text
      end

      def parse_brace_block
        params = Array.new(0) { "" }
        if accept_op("|")
          loop do
            t = advance
            unexpected(t) unless t.tok_kind == :ident && Lexer.identifier?(t.tok_text)
            params << t.tok_text
            break unless accept_op(",")
          end
          expect_op("|")
        end
        error("a block takes at most two parameters") if params.size > 2
        body = parse_ternary
        expect_op("}")
        BlockNode.new(params, true, body, @line)
      end

      def parse_argument(args, kw_names, kw_values, kw_ats)
        if peek.tok_kind == :label || rocket_key?
          kw_ats << peek.tok_at
          kw_names << parse_key
          kw_values << parse_ternary
        else
          error("positional argument after keyword arguments in '#{@src}'") unless kw_names.empty?
          args << parse_ternary
        end
        nil
      end
    end

    # An open block while building the tree: what opened it and the node
    # list that tags are currently appended to (then/elsif/else bodies).
    class Frame
      attr_reader :opener, :word, :line, :frame_at
      attr_accessor :frame_target, :in_else

      # frame_at: where the opening tag's code starts, as src_at.
      def initialize(opener, word, line, target, frame_at)
        @opener = opener
        @word = word
        @line = line
        @frame_at = frame_at
        @frame_target = target
        @in_else = false
      end
    end

    class TreeBuilder
      def initialize(name)
        @name = name
        # Where the code of the tag being read starts, as src_at.
        @tag_at = 0
        @root = Node.list
        @stack = Array.new(0) { Frame.new(Node.new, "", 0, Node.list, 0) }
        @stack << Frame.new(Node.new, "root", 0, @root, 0)
      end

      def build(tokens)
        tokens.each do |t|
          @tag_at = t.src_at
          case t.kind
          when :text then @stack.last.frame_target << TextNode.new(t.tag_text)
          when :output then output(t.tag_text, false, t.line)
          when :output_raw then output(t.tag_text, true, t.line)
          when :code then statement(t.tag_text, t.line)
          end
        end
        if @stack.size > 1
          open = @stack.last
          @tag_at = open.frame_at
          error(open.line, "'#{open.word}' without 'end'")
        end
        @root
      end

      private

      def error(line, message)
        raise SyntaxError.new("#{@name}:#{line}: #{message}", @tag_at)
      end

      # skip: how far into the tag's code source starts.
      def expression(source, line, skip)
        ExprParser.new(source, @name, line, src_at: @tag_at + skip).parse_all
      end

      def output(code, raw, line)
        error(line, raw ? "empty <%== %> tag" : "empty <%= %> tag") if code.empty?
        at = do_index(code)
        if at >= 0
          open_block(code, at, true, raw, line)
        else
          @stack.last.frame_target << OutputNode.new(expression(code, line, 0), raw, line)
        end
      end

      def statement(code, line)
        return if code.empty?
        # `<% # note %>`: a Ruby comment filling the whole tag (ERB accepts
        # it). A trailing comment after code (`<% x = 1 # note %>`) is not
        # supported and stays a SyntaxError.
        return if code.start_with?("#")

        space = code.index(" ")
        word = space.nil? ? code : code[0, space]
        after = space.nil? ? "" : code[space + 1, code.length - space - 1].to_s
        rest = after.strip
        skip = code.length - after.length + Lexer.leading_blanks(after)
        top = @stack.last
        if code == "end"
          error(line, "'end' without an opening block") if @stack.size == 1
          finish_case(top)
          @stack.pop
        elsif code == "else"
          start_else(top, line)
        elsif word == "elsif"
          start_elsif(top, rest, line, skip)
        elsif word == "case"
          error(line, "'case' without a subject") if rest.empty?
          node = CaseNode.new(expression(rest, line, skip), line)
          top.frame_target << node
          # Until the first `when`, tags land in a scratch list that
          # start_when checks holds only blank text (and drops).
          @stack << Frame.new(node, "case", line, Node.list, @tag_at)
        elsif word == "when"
          start_when(top, rest, line, skip)
        elsif word == "if" || word == "unless"
          error(line, "'#{word}' without a condition") if rest.empty?
          cond = expression(rest, line, skip)
          if word == "if"
            node = IfNode.new(cond, line)
            top.frame_target << node
            @stack << Frame.new(node, "if", line, node.then_nodes, @tag_at)
          else
            node = UnlessNode.new(cond, line)
            top.frame_target << node
            @stack << Frame.new(node, "unless", line, node.then_nodes, @tag_at)
          end
        else
          at = do_index(code)
          if at >= 0
            open_block(code, at, false, false, line)
          else
            parsed = ExprParser.new(code, @name, line, src_at: @tag_at).parse_statement
            case parsed
            when AssignNode then top.frame_target << parsed
            else top.frame_target << StatementNode.new(parsed, line)
            end
          end
        end
      end

      def start_else(top, line)
        op = top.opener
        error(line, "'else' after 'else'") if top.in_else
        case op
        when IfNode then top.frame_target = op.else_nodes
        when UnlessNode then top.frame_target = op.else_nodes
        when CaseNode
          finish_case(top)
          top.frame_target = op.else_nodes
        else error(line, "'else' without 'if'")
        end
        top.in_else = true
      end

      # `when a, b`: a new branch of the innermost open `case`. Blank text
      # between `case` and its first `when` (indentation, newlines) is
      # dropped; anything else there is an error.
      def start_when(top, rest, line, skip)
        op = top.opener
        case op
        when CaseNode
          error(line, "'when' after 'else'") if top.in_else
          error(line, "'when' without a value") if rest.empty?
          if op.when_values.empty?
            top.frame_target.each do |n|
              blank = false
              case n
              when TextNode then blank = n.text.strip.empty?
              end
              @tag_at = top.frame_at unless blank
              error(top.line, "text between 'case' and its first 'when'") unless blank
            end
          end
          body = Node.list
          op.when_values << ExprParser.new(rest, @name, line, src_at: @tag_at + skip).parse_list
          op.when_bodies << body
          top.frame_target = body
        else
          error(line, "'when' without 'case'")
        end
      end

      # A `case` closed (by `else` or `end`) before any `when`.
      def finish_case(top)
        op = top.opener
        case op
        when CaseNode
          if op.when_values.empty?
            @tag_at = top.frame_at
            error(top.line, "'case' without 'when'")
          end
        end
        nil
      end

      def start_elsif(top, rest, line, skip)
        op = top.opener
        case op
        when IfNode
          error(line, "'elsif' after 'else'") if top.in_else
          error(line, "'elsif' without a condition") if rest.empty?
          body = Node.list
          op.elsif_conds << expression(rest, line, skip)
          op.elsif_bodies << body
          top.frame_target = body
        else
          error(line, "'elsif' without 'if'")
        end
      end

      # Where " do" (optionally followed by |params|) ends the tag, or -1.
      def do_index(code)
        if code.end_with?("|")
          at = code.rindex(" do |")
          return at.nil? ? -1 : at
        end
        return code.length - 3 if code.end_with?(" do")
        -1
      end

      # output/raw: the tag was <%= %> / <%== %>.
      def open_block(code, at, output, raw, line)
        head = code[0, at].strip
        params = block_params(code[at + 3, code.length - at - 3].strip, line)
        top = @stack.last
        each_word = ""
        each_word = "each" if head.end_with?(".each")
        each_word = "each_with_index" if head.end_with?(".each_with_index")
        unless each_word.empty?
          iter = expression(head[0, head.length - each_word.length - 1], line, 0)
          error(line, "'#{each_word}' takes one or two block parameters") if params.empty? || params.size > 2
          node = EachNode.new(iter, params, each_word == "each_with_index", line)
          top.frame_target << node
          @stack << Frame.new(node, each_word, line, node.body_nodes, @tag_at)
          return
        end

        # `<% total = items.sum do |x| %>`: the block belongs to the call
        # on the right of the assignment.
        stmt = ExprParser.new(head, @name, line, src_at: @tag_at).parse_statement
        assign_name = ""
        call = stmt
        case stmt
        when AssignNode
          error(line, "unexpected '=' in '#{head}'") if output
          assign_name = stmt.var_name
          call = stmt.expr
        end
        case call
        when LVar
          call = Call.new(nil, call.name, Node.list, Array.new(0) { "" }, Node.list, false, line,
                          Array.new(0) { 0 }, call.src_at)
        end
        case call
        when Call
          if call.recv.nil?
            error(line, "a helper call with a block cannot be assigned: '#{head}'") unless assign_name.empty?
            node = BlockCallNode.new(call, params, output, line)
            top.frame_target << node
            @stack << Frame.new(node, call.name, line, node.body_nodes, @tag_at)
            return
          end
          error(line, "'#{call.name}' already has a { } block") unless call.call_block.nil?
          error(line, "a block takes at most two parameters") if params.size > 2
          if call.name == "each_slice"
            # Iterates like each, over the Array of slices the call returns.
            error(line, "'each_slice' with a block cannot be assigned") unless assign_name.empty?
            error(line, "'each_slice' takes one or two block parameters") if params.empty?
            node = EachNode.new(call, params, false, line)
            top.frame_target << node
            @stack << Frame.new(node, "each_slice", line, node.body_nodes, @tag_at)
            return
          end
          # A value block (map, select ...) or an output block (tag.div):
          # the call is an ordinary expression whose Call carries the block.
          block = BlockNode.new(params, false, NilLit.new, line)
          call.call_block = block
          if !assign_name.empty?
            top.frame_target << AssignNode.new(assign_name, call)
          elsif output
            top.frame_target << OutputNode.new(call, raw, line)
          else
            top.frame_target << StatementNode.new(call, line)
          end
          @stack << Frame.new(block, call.name, line, block.body_nodes, @tag_at)
        else
          error(line, "a do block needs a method call: '#{head}'")
        end
      end

      # "|a, b|" -> ["a", "b"]; "" -> []
      def block_params(src, line)
        names = Array.new(0) { "" }
        return names if src.empty?

        unless src.start_with?("|") && src.end_with?("|") && src.length >= 2
          error(line, "bad block parameters '#{src}'")
        end
        src[1, src.length - 2].split(",").each do |p|
          name = p.strip
          error(line, "bad block parameter '#{name}'") unless Lexer.identifier?(name)
          names << name
        end
        names
      end
    end
  end
end
