# Cybertrain::Template::ExprParser -- parses a template's Ruby
# (docs/guide/template-language.md) into the nodes of ast.rb, with Ruby's
# precedence:
#
#   and or  <  not  <  =  <  ?:  <  .. ...  <  ||  <  &&
#     <  <=> == === != =~ !~  <  < <= > >=  <  | ^  <  &  <  << >>  <  + -  <  * / %
#     <  -x  <  **  <  ! ~ +x  <  . &. []
#
# The literals, the arguments and the blocks are in expr_literals.rb, the
# statements and the tags they stand in, in statements.rb.
# Anything outside the subset is a SyntaxError "<name>:<line>: <what>".
require "cybertrain/template/ast"
require "cybertrain/template/lexer"
require "cybertrain/template/local_names"
require "cybertrain/template/expr_lexer"

module Cybertrain
  module Template
    class ExprParser
      # What @within holds, as bits. In an argument list without parentheses a
      # `do` belongs to the call the list is of; among other arguments or items
      # a comma ends the one being read; in a block's pipes `|` is no operator.
      # STATEMENT: what is read is no part of anything, so that a comma makes an
      # Array of what is assigned (`a = 1, 2`).
      NO_DO = 1
      COMMA = 2
      NO_PIPE = 4
      # TARGET: a `=` behind what is read belongs to the targets around it
      # (`a, b = x`).
      # OPERAND: what is read stands behind an operator, which takes no more of
      # it than binds tighter.
      STATEMENT = 8
      TARGET = 16
      OPERAND = 32

      # What `next` and `break` are in: no block and no loop; one of them or a
      # lambda; a proc, which takes no `break`.
      NO_SCOPE = 0
      BLOCK_SCOPE = 1
      PROC_SCOPE = 2

      # Without tags source is all there is to read.
      NO_TAGS = Array.new(0) { Token.new(:text, "", 0) }

      # names: the locals the template has so far (LocalNames).
      # constants: true turns a capitalised name into a ConstRef (the
      # console); false, the default, refuses it as templates always have.
      # src_at: where source starts in the template (ast.rb).
      # tags: a whole template's tokens, in the place of source.
      def initialize(source, name, line, names, src_at: 0, constants: false, tags: NO_TAGS)
        @src = source
        @src_at = src_at
        # What an error is reported at: the character or token being read.
        @fault_at = src_at
        @name = name
        @line = line
        @names = names
        @constants = constants
        @lexer = ExprLexer.new(source, name, line, src_at, names)
        @tags = tags
        @next_tag = 0
        # The kind of the tag the lexer reads, :none between two.
        @tag_kind = tags.empty? ? :code : :none
        @toks = Array.new(0) { @lexer.mark(:eof, "") }
        @pos = 0
        @within = 0
        # How many tags ended before @pos: what reads a list of statements
        # learns from it whether they stand in one tag.
        @ends = 0
        # Where the statement being read starts, as @pos.
        @head = 0
        # What `next` and `break` leave here (statements.rb), how many of them
        # the block being read has, and the last one.
        @scope = NO_SCOPE
        # The @scope around the output tag being read.
        @around_output = NO_SCOPE
        @jumps = 0
        @jump = @lexer.mark(:eof, "")
        # Of the last `begin ... end`, where it starts and ends, as @pos.
        @begin_from = -1
        @begin_to = -1
        # Of the innermost `name [0]` being read: where its `[` stands, and its
        # Array once that is read.
        @index_at = -1
        @index_array = ArrayLit.new(Node.list)
      end

      # The statement that source is.
      def parse_all
        skip_terms
        e = parse_statement
        skip_terms
        unexpected(peek) unless peek.tok_kind == :eof
        e
      end

      # The expressions of an interpolation: nil for `#{}`.
      def parse_embedded
        e = parse_body
        unexpected(peek) unless peek.tok_kind == :eof
        e
      end

      private

      def error(message)
        raise SyntaxError.new("#{@name}:#{@line}: #{message}", @fault_at)
      end

      # error, at tok.
      def error_at(tok, message)
        @line = tok.tok_line
        @src = tok.tok_code
        @fault_at = tok.tok_at
        error(message)
      end

      def unsupported(tok)
        error_at(tok, "'#{tok.tok_text}' is not supported in templates")
      end

      def unexpected(tok)
        code = tok.tok_code
        ended = tok.tok_kind == :term && tok.tok_text == "%>"
        if ended || tok.tok_kind == :eof || tok.tok_kind == :close || tok.tok_kind == :text || tok.tok_kind == :out
          error_at(tok, "unexpected end of expression in '#{code}'")
        elsif tok.tok_kind == :term && tok.tok_text != ";"
          error_at(tok, "unexpected end of line in '#{code}'")
        elsif word?(tok, "do")
          error_at(tok, "a do block needs a method call in '#{code}'")
        else
          error_at(tok, "unexpected '#{tok.tok_text}' in '#{code}'")
        end
      end

      # --- tokens ---------------------------------------------------------

      # Read when asked for: what a name is, is known only then.
      def token_at(i)
        @toks << read_token while @toks.size <= i
        @toks[i]
      end

      # The lexer's next token, and between the tags those of tag_token.
      def read_token
        while @tag_kind != :none
          t = @lexer.next_token
          return t if t.tok_kind != :eof || @tags.empty?

          ended = @tag_kind
          @tag_kind = :none
          return @lexer.mark(ended == :code ? :term : :close, "%>")
        end
        tag_token
      end

      # The next of the template's own tokens as one of the lexer's: a text, the
      # start of an output tag, or the first token of a code tag.
      def tag_token
        while @next_tag < @tags.size
          tag = @tags[@next_tag]
          @next_tag += 1
          kind = tag.kind
          next if kind == :comment

          code = tag.tag_text
          @lexer.start(kind == :text ? "" : code, tag.code_line, tag.src_at)
          return @lexer.mark(:text, code) if kind == :text

          @tag_kind = kind
          return kind == :code ? read_token : @lexer.mark(:out, kind == :output ? "=" : "==")
        end
        @lexer.mark(:eof, "")
      end

      def peek = token_at(@pos)

      def advance
        t = peek
        @fault_at = t.tok_at
        @line = t.tok_line
        @src = t.tok_code
        @ends += 1 if t.tok_text == "%>" && (t.tok_kind == :term || t.tok_kind == :close)
        @pos += 1 unless t.tok_kind == :eof
        t
      end

      def op_token?(tok, text) = tok.tok_kind == :op && tok.tok_text == text

      # An operator that joins what is before it to what follows, or closes.
      def joins?(tok, text) = op_token?(tok, text) && !tok.opens

      def word?(tok, text) = tok.tok_kind == :ident && tok.tok_text == text

      def accept_op(text)
        return false unless op_token?(peek, text)

        advance
        true
      end

      def expect_op(text)
        unexpected(peek) unless accept_op(text)
      end

      def accept_word(text)
        return false unless word?(peek, text)

        advance
        true
      end

      def expect_word(text)
        unexpected(peek) unless accept_word(text)
      end

      def skip_terms
        advance while peek.tok_kind == :term
        nil
      end

      # Whether a value can start at tok, which follows an operator.
      def value_ahead?(tok)
        case tok.tok_kind
        when :eof, :term, :label, :dlabel, :text, :out, :close then false
        when :op then tok.opens
        when :ident then !ExprLexer::INFIX.include?(tok.tok_text)
        else true
        end
      end

      # --- operators ----------------------------------------------------------

      # Expressions joined by `and` and `or`.
      def parse_expr
        left = parse_not
        while word?(peek, "and") || word?(peek, "or")
          t = advance
          left = BinOp.new(t.tok_text == "and" ? "&&" : "||", left, parse_not, t.tok_line)
        end
        left
      end

      def parse_not
        return parse_arg unless word?(peek, "not") && !glued_paren?(token_at(@pos + 1))

        advance
        NotNode.new(parse_not)
      end

      def glued_paren?(tok) = op_token?(tok, "(") && !tok.spaced

      # An expression as an argument takes it: without `and`, `or` and `not`.
      def parse_arg = parse_ternary

      def parse_ternary
        cond = parse_range
        return cond unless accept_op("?")

        a = parse_arg
        advance while peek.tok_kind == :term && peek.tok_text == "\n"
        expect_op(":")
        Ternary.new(cond, a, parse_arg)
      end

      def parse_range
        t = peek
        if (op_token?(t, "..") || op_token?(t, "...")) && t.opens
          advance
          return RangeLit.new(NilLit.new, parse_operand(1), t.tok_text == "...", t.tok_line, t.tok_at)
        end
        low = parse_binary(1)
        t = peek
        return low unless op_token?(t, "..") || op_token?(t, "...")

        advance
        high = value_ahead?(peek) ? parse_operand(1) : NilLit.new
        RangeLit.new(low, high, t.tok_text == "...", t.tok_line, t.tok_at)
      end

      # Two sides joined by an operator of `least` or a tighter binding.
      def parse_binary(least)
        left = parse_unary
        loop do
          t = peek
          binds = binding_of(t)
          break if binds == 0 || binds < least

          advance
          left = BinOp.new(t.tok_text, left, parse_operand(binds + 1), t.tok_line)
        end
        left
      end

      # What stands behind an operator; least as parse_binary's, or 0 for what
      # one in front of a value takes.
      def parse_operand(least)
        saved = @within
        @within |= OPERAND
        e = least == 0 ? parse_unary : parse_binary(least)
        @within = saved
        e
      end

      # How tightly the operator tok binds its two sides; 0 for anything else.
      def binding_of(tok)
        return 0 if tok.tok_kind != :op || tok.opens

        case tok.tok_text
        when "||" then 1
        when "&&" then 2
        when "==", "!=", "=~", "!~", "===", "<=>" then 3
        when "<", ">", "<=", ">=" then 4
        when "|" then (@within & NO_PIPE) == 0 ? 5 : 0
        when "^" then 5
        when "&" then 6
        when "<<", ">>" then 7
        when "+", "-" then 8
        when "*", "/", "%" then 9
        else 0
        end
      end

      # `-x` binds looser than `**`, a negative number's sign too (`-2 ** 2`).
      def parse_unary
        return parse_power unless op_token?(peek, "-")

        minus = advance
        minus_at = minus.tok_at
        line = minus.tok_line
        t = peek
        return UnaryOp.new("-", parse_operand(0), line) if t.spaced || !(t.tok_kind == :int || t.tok_kind == :float)

        advance
        if op_token?(peek, "**")
          advance
          number = t.tok_kind == :int ? IntLit.new(t.tok_text.to_i, t.tok_at) : FloatLit.new(t.tok_text.to_f, t.tok_at)
          return UnaryOp.new("-", BinOp.new("**", number, parse_operand(0), line), line)
        end
        return parse_postfix(IntLit.new(-t.tok_text.to_i, minus_at)) if t.tok_kind == :int

        parse_postfix(FloatLit.new(-t.tok_text.to_f, minus_at))
      end

      def parse_power
        base = parse_tight
        return base unless joins?(peek, "**")

        line = advance.tok_line
        BinOp.new("**", base, parse_operand(0), line)
      end

      def parse_tight
        t = peek
        return parse_postfix(parse_primary) unless op_token?(t, "!") || op_token?(t, "~") || op_token?(t, "+")

        advance
        saved = @within
        @within |= OPERAND
        operand = op_token?(peek, "-") ? parse_unary : parse_tight
        @within = saved
        t.tok_text == "!" ? NotNode.new(operand) : UnaryOp.new(t.tok_text, operand, t.tok_line)
      end

      def parse_postfix(start)
        e = start
        loop do
          if op_token?(peek, ".") || op_token?(peek, "&.")
            safe = advance.tok_text == "&."
            t = peek
            if op_token?(t, "(")
              e = parse_call(e, "call", safe, t.tok_at)
            else
              unexpected(t) unless t.tok_kind == :ident
              advance
              e = parse_call(e, t.tok_text, safe, t.tok_at)
            end
          elsif joins?(peek, "[")
            e = parse_index(e)
          else
            break
          end
        end
        assignment?(peek) && (@within & TARGET) == 0 ? parse_assigned(e) : e
      end

      # x[i] and x[from, count]
      def parse_index(target)
        line = advance.tok_line
        saved = @within
        @within = COMMA
        index = parse_arg
        index = IndexPair.new(index, parse_arg) if accept_op(",") && !op_token?(peek, "]")
        expect_op("]")
        @within = saved
        IndexNode.new(target, index, line)
      end

      def parse_primary
        t = advance
        case t.tok_kind
        when :int then IntLit.new(t.tok_text.to_i, t.tok_at)
        when :float then FloatLit.new(t.tok_text.to_f, t.tok_at)
        when :ident then identifier(t)
        when :ivar then IVar.new(t.tok_text, t.tok_at)
        when :op then bracketed(t)
        else literal(t)
        end
      end

      def identifier(t)
        word = t.tok_text
        case word
        when "nil" then return NilLit.new(t.tok_at)
        when "true" then return TrueLit.new(t.tok_at)
        when "false" then return FalseLit.new(t.tok_at)
        end
        if word[0] >= "A" && word[0] <= "Z"
          return ConstRef.new(word, @line) if @constants

          error("constants are not supported: '#{word}'")
        end
        return keyword_value(t) if ExprLexer::KEYWORDS.include?(word)

        named(t)
      end

      # A name without a receiver: a local, or a call.
      def named(t)
        word = t.tok_text
        nxt = peek
        local = @names.local?(word)
        return parse_lambda_call(word, t) if (word == "lambda" || word == "proc") && !local && block_ahead?(nxt)
        if word == "yield" || (joins?(nxt, "(") && !nxt.spaced) || command_start?(nxt) || (!local && block_ahead?(nxt))
          return parse_call(nil, word, false, t.tok_at)
        end

        @names.use_implicit(word) if @names.implicit_parameter?(word)
        variable(word, t.tok_at, local)
      end

      def variable(name, at, local)
        node = LVar.new(name, @line, at, local)
        @names.note_read(name, node) unless local
        node
      end

      def block_ahead?(tok) = joins?(tok, "{") || (word?(tok, "do") && (@within & NO_DO) == 0)

      # `link_to "Show", post`: whether tok, after a method's name, starts an
      # argument list without parentheses.
      def command_start?(tok)
        return false unless tok.spaced

        case tok.tok_kind
        when :eof, :term, :text, :out, :close then false
        when :op then tok.opens && tok.tok_text != ".." && tok.tok_text != "..."
        when :ident then !ExprLexer::INFIX.include?(tok.tok_text)
        else true
        end
      end

      def bracketed(t)
        case t.tok_text
        when "(" then parse_group
        when "[" then parse_array(t)
        when "{"
          unexpected(t) unless t.opens
          parse_hash(t)
        when "->" then parse_arrow(t)
        else
          unexpected(t)
          NilLit.new
        end
      end

      # --- keywords with a value ----------------------------------------------

      def keyword_value(t)
        case t.tok_text
        when "if", "unless" then parse_if(t)
        when "case" then parse_case(t)
        when "begin" then parse_begin(t)
        when "while", "until" then parse_while(t)
        when "for" then parse_for(t)
        when "next", "break" then parse_jump(t)
        when "defined?" then parse_defined(t)
        when "not"
          unexpected(t) unless glued_paren?(peek)
          advance
          e = parse_body
          expect_op(")")
          NotNode.new(e)
        else
          unsupported(t)
          NilLit.new
        end
      end

      def when_values
        saved = @within
        @within = COMMA
        items = Node.list
        loop do
          items << (op_token?(peek, "*") ? parse_splat : parse_arg)
          break unless accept_op(",")
        end
        @within = saved
        items
      end

      def parse_splat
        t = advance
        Splat.new(parse_arg, t.tok_line, t.tok_at)
      end

      def parse_defined(t)
        grouped = glued_paren?(peek)
        advance if grouped
        e = grouped ? parse_body : parse_arg
        expect_op(")") if grouped
        case e
        when LVar, IVar then return DefinedNode.new(e, t.tok_at)
        end
        error_at(t, "defined? takes the name of a local or an instance variable in templates")
        e
      end
    end
  end
end

require "cybertrain/template/expr_literals"
require "cybertrain/template/statements"
