# Cybertrain::Template::ExprParser -- parses the Ruby inside one tag
# (docs/guide/template-language.md) into the nodes of ast.rb, with Ruby's
# precedence:
#
#   and or  <  not  <  =  <  ?:  <  .. ...  <  ||  <  &&
#     <  <=> == === != =~ !~  <  < <= > >=  <  | ^  <  &  <  << >>  <  + -  <  * / %
#     <  -x  <  **  <  ! ~ +x  <  . &. []
#
# The literals, the arguments and the blocks are in expr_literals.rb.
# Anything outside the subset is a SyntaxError "<name>:<line>: <what>".
#
# What a statement is, in `{ }`, `do end`, `( )`, `if` and the rest, parse_expr
# says, and parse_body a list of them (a Seq when there are several).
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
      NO_DO = 1
      COMMA = 2
      NO_PIPE = 4

      # "if", "unless" or "case" when the tag parse_tag read opens one: it ends
      # behind the condition, which parse_tag then answers. "" else.
      attr_reader :opened

      # names: the locals the template has so far (LocalNames).
      # constants: true turns a capitalised name into a ConstRef (the
      # console); false, the default, refuses it as templates always have.
      # src_at: where source starts in the template (ast.rb).
      def initialize(source, name, line, names, src_at: 0, constants: false)
        @src = source
        @src_at = src_at
        # What an error is reported at: the character or token being read.
        @fault_at = src_at
        @name = name
        @line = line
        @names = names
        @constants = constants
        @lexer = ExprLexer.new(source, name, line, src_at, names)
        @toks = Array.new(0) { ExprToken.new(:eof, "", false, 0, 0, "", false) }
        @pos = 0
        @within = 0
        @opened = ""
        @may_open = false
        # Where the `[` of a `name [0]` being read stands, and its Array.
        @index_at = -1
        @index_array = ArrayLit.new(Node.list)
      end

      # The one expression of an output tag, a condition, a console line.
      def parse_all
        skip_terms
        e = parse_expr
        skip_terms
        unexpected(peek) unless peek.tok_kind == :eof
        e
      end

      # A code tag's content: `name = expr` (an AssignNode) or an expression.
      def parse_statement = parse_all

      # parse_statement, for a tag that may open an `if`, `unless` or `case`
      # (see opened). Of a `case` without a subject the answer is a NilLit.
      def parse_tag
        @may_open = true
        parse_all
      end

      # An `elsif` tag's condition, with or without `then`.
      def parse_condition
        e = parse_expr
        accept_then
        unexpected(peek) unless peek.tok_kind == :eof
        e
      end

      # A `when` tag's values: one or more expressions separated by commas.
      def parse_list
        items = when_values
        accept_then
        t = peek
        unsupported(t) if t.tok_kind == :ident && ExprLexer::KEYWORDS.include?(t.tok_text)
        unexpected(t) unless t.tok_kind == :eof
        items
      end

      # `|a, (b, c)|` and no more: the names go into names.
      def parse_pipes(names)
        list = ParamList.new
        return list if accept_op("||")

        expect_op("|")
        parse_params(names, list, "|")
        expect_op("|")
        unexpected(peek) unless peek.tok_kind == :eof
        list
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

      def unsupported(tok)
        @fault_at = tok.tok_at
        error("'#{tok.tok_text}' is not supported in templates")
      end

      def unexpected(tok)
        @fault_at = tok.tok_at
        if tok.tok_kind == :eof
          error("unexpected end of expression in '#{@src}'")
        elsif tok.tok_kind == :term && tok.tok_text != ";"
          error("unexpected end of line in '#{@src}'")
        else
          error("unexpected '#{tok.tok_text}' in '#{@src}'")
        end
      end

      # --- tokens ---------------------------------------------------------

      # Read when asked for: what a name is, is known only then.
      def token_at(i)
        @toks << @lexer.next_token while @toks.size <= i
        @toks[i]
      end

      def peek = token_at(@pos)

      def advance
        t = peek
        @fault_at = t.tok_at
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
        when :eof, :term, :label, :dlabel then false
        when :op then tok.opens
        when :ident then !ExprLexer::INFIX.include?(tok.tok_text)
        else true
        end
      end

      # --- statements -------------------------------------------------------

      # The statements up to a closing bracket or the `end`, `else`, `elsif` or
      # `when` of what is around them: the one expression, a Seq of several,
      # nil for none.
      def parse_body
        saved = @within
        @within = 0
        list = Node.list
        loop do
          skip_terms
          break if body_ends?(peek)

          list << parse_expr
          break if body_ends?(peek)

          unexpected(peek) unless peek.tok_kind == :term
        end
        @within = saved
        return NilLit.new if list.empty?

        list.size == 1 ? list[0] : Seq.new(list)
      end

      def body_ends?(tok)
        case tok.tok_kind
        when :eof then true
        when :op then tok.tok_text == "}" || tok.tok_text == ")"
        when :ident
          word = tok.tok_text
          word == "end" || word == "else" || word == "elsif" || word == "when"
        else false
        end
      end

      # One statement: expressions joined by `and` and `or`.
      def parse_expr
        left = parse_not
        while word?(peek, "and") || word?(peek, "or")
          op = advance.tok_text == "and" ? "&&" : "||"
          left = BinOp.new(op, left, parse_not, @line)
        end
        left
      end

      def parse_not
        return parse_arg unless word?(peek, "not") && !glued_paren?(token_at(@pos + 1))

        advance
        NotNode.new(parse_not)
      end

      def glued_paren?(tok) = op_token?(tok, "(") && !tok.spaced

      # An expression as an argument takes it: an assignment or anything that
      # binds tighter.
      def parse_arg
        t = peek
        return parse_ternary unless t.tok_kind == :ident && op_token?(token_at(@pos + 1), "=")

        word = t.tok_text
        unexpected(t) unless Lexer.identifier?(word) && !ExprLexer::KEYWORDS.include?(word)
        advance
        advance
        @names.declare(word)
        AssignNode.new(word, parse_arg)
      end

      def parse_ternary
        cond = parse_range
        return cond unless accept_op("?")

        a = parse_arg
        skip_terms
        expect_op(":")
        Ternary.new(cond, a, parse_arg)
      end

      def parse_range
        t = peek
        if (op_token?(t, "..") || op_token?(t, "...")) && t.opens
          advance
          return RangeLit.new(NilLit.new, parse_binary(1), t.tok_text == "...", @line, t.tok_at)
        end
        low = parse_binary(1)
        t = peek
        return low unless op_token?(t, "..") || op_token?(t, "...")

        advance
        high = value_ahead?(peek) ? parse_binary(1) : NilLit.new
        RangeLit.new(low, high, t.tok_text == "...", @line, t.tok_at)
      end

      # Two sides joined by an operator of `least` or a tighter binding.
      def parse_binary(least)
        left = parse_unary
        loop do
          t = peek
          binds = binding_of(t)
          break if binds == 0 || binds < least

          advance
          left = BinOp.new(t.tok_text, left, parse_binary(binds + 1), @line)
        end
        left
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

        minus_at = advance.tok_at
        t = peek
        return UnaryOp.new("-", parse_unary, @line) if t.spaced || !(t.tok_kind == :int || t.tok_kind == :float)

        advance
        if op_token?(peek, "**")
          advance
          number = t.tok_kind == :int ? IntLit.new(t.tok_text.to_i, t.tok_at) : FloatLit.new(t.tok_text.to_f, t.tok_at)
          return UnaryOp.new("-", BinOp.new("**", number, parse_unary, @line), @line)
        end
        return parse_postfix(IntLit.new(-t.tok_text.to_i, minus_at)) if t.tok_kind == :int

        parse_postfix(FloatLit.new(-t.tok_text.to_f, minus_at))
      end

      def parse_power
        base = parse_tight
        return base unless joins?(peek, "**")

        advance
        BinOp.new("**", base, parse_unary, @line)
      end

      def parse_tight
        t = peek
        return parse_postfix(parse_primary) unless op_token?(t, "!") || op_token?(t, "~") || op_token?(t, "+")

        advance
        operand = op_token?(peek, "-") ? parse_unary : parse_tight
        t.tok_text == "!" ? NotNode.new(operand) : UnaryOp.new(t.tok_text, operand, @line)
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
        e
      end

      # x[i] and x[from, count]
      def parse_index(target)
        advance
        saved = @within
        @within = COMMA
        index = parse_arg
        index = IndexPair.new(index, parse_arg) if accept_op(",") && !op_token?(peek, "]")
        expect_op("]")
        @within = saved
        IndexNode.new(target, index, @line)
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
        LVar.new(word, @line, t.tok_at, local)
      end

      def block_ahead?(tok) = joins?(tok, "{") || (word?(tok, "do") && (@within & NO_DO) == 0)

      # `link_to "Show", post`: whether tok, after a method's name, starts an
      # argument list without parentheses.
      def command_start?(tok)
        return false unless tok.spaced

        case tok.tok_kind
        when :eof, :term then false
        when :op then tok.opens && tok.tok_text != ".." && tok.tok_text != "..."
        when :ident then !ExprLexer::INFIX.include?(tok.tok_text)
        else true
        end
      end

      def bracketed(t)
        case t.tok_text
        when "("
          e = parse_body
          expect_op(")")
          e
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
        when "if", "unless" then parse_if(t.tok_text)
        when "case" then parse_case
        when "begin" then parse_begin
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

      # Whether the tag ends here and so opens the `if` or `case` it began with.
      def opens_tag?(word)
        return false unless @may_open && @pos > 0 && peek.tok_kind == :eof && word?(@toks[0], word)

        @opened = word
        true
      end

      # Behind a condition or the values of a `when`.
      def accept_then
        ended = peek.tok_kind == :term
        skip_terms
        return true if accept_word("then")

        ended
      end

      # `if a then b elsif c then d else e end`, as nested Ternaries.
      def parse_if(word)
        first = @pos == 1
        cond = parse_expr
        behind = accept_then
        return cond if first && opens_tag?(word)

        unexpected(peek) unless behind
        body = parse_body
        other = parse_else(word == "if")
        word == "if" ? Ternary.new(cond, body, other) : Ternary.new(cond, other, body)
      end

      def parse_else(elsif_too)
        if elsif_too && accept_word("elsif")
          cond = parse_expr
          unexpected(peek) unless accept_then
          body = parse_body
          return Ternary.new(cond, body, parse_else(true))
        end
        other = accept_word("else") ? parse_body : NilLit.new
        expect_word("end")
        other
      end

      def parse_case
        first = @pos == 1
        bare = !value_ahead?(peek)
        subject = bare ? NilLit.new : parse_expr
        skip_terms
        return subject if first && opens_tag?("case")

        values = Array.new(0) { Node.list }
        exprs = Node.list
        error("'case' without 'when'") unless word?(peek, "when")
        while accept_word("when")
          values << when_values
          unexpected(peek) unless accept_then
          exprs << parse_body
        end
        CaseExpr.new(subject, bare, values, exprs, parse_else(false), @line)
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
        at = advance.tok_at
        Splat.new(parse_arg, @line, at)
      end

      def parse_begin
        e = parse_body
        expect_word("end")
        e
      end

      def parse_defined(t)
        grouped = glued_paren?(peek)
        advance if grouped
        e = grouped ? parse_body : parse_arg
        expect_op(")") if grouped
        case e
        when LVar, IVar then return DefinedNode.new(e, t.tok_at)
        end
        @fault_at = t.tok_at
        error("defined? takes the name of a local or an instance variable in templates")
        e
      end
    end
  end
end

require "cybertrain/template/expr_literals"
