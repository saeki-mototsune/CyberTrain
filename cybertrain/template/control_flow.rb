# The parts of Cybertrain::Template::ExprParser that read what holds
# statements: `if`, `case`, `begin`, loops and the bodies of blocks, and the
# `next` and `break` in them.
#
# `if` and `case` are a value (Ternary, CaseExpr) when they stand in one tag,
# and hold the statements of several (IfNode, CaseNode) when they do not.
module Cybertrain
  module Template
    class ExprParser
      private

      # --- where they end -----------------------------------------------------------

      # The `end` of what opener opened. after_else: an `else` was read.
      def close_word(opener, word, after_else)
        t = peek
        return advance if word?(t, "end")

        missing_end(opener, word) if t.tok_kind == :eof
        stray(t, after_else)
        t
      end

      def close_braces(opener, word)
        t = peek
        return advance if op_token?(t, "}")

        unexpected(t) if @tags.empty?
        error_at(opener, "'#{word}' without '}'") if t.tok_kind == :eof
        stray(t, false)
        t
      end

      def missing_end(opener, word)
        unexpected(peek) if @tags.empty?
        error_at(opener, "'#{word}' without 'end'")
      end

      # Refuses what ends a list of statements where nothing is open for it.
      def stray(tok, after_else)
        unexpected(tok) if tok.tok_kind != :ident

        case tok.tok_text
        when "end" then error_at(tok, "'end' without an opening block")
        when "else" then error_at(tok, after_else ? "'else' after 'else'" : "'else' without 'if'")
        when "elsif" then error_at(tok, after_else ? "'elsif' after 'else'" : "'elsif' without 'if'")
        when "when" then error_at(tok, after_else ? "'when' after 'else'" : "'when' without 'case'")
        end
        unexpected(tok)
      end

      # --- if, case, begin ------------------------------------------------------------

      # The condition behind word, the token t.
      def parse_condition(t, within)
        if peek.tok_kind == :term || peek.tok_kind == :eof || peek.tok_kind == :close
          error_at(t, "'#{t.tok_text}' without a condition")
        end
        saved = @within
        @within = within
        cond = parse_expr
        @within = saved
        cond
      end

      # Behind a condition or the values of a `when`.
      def accept_then
        ended = peek.tok_kind == :term
        skip_terms
        # As in ERB, whose output tag is an expression of its own.
        error_at(peek, "'#{peek.tok_code.strip}' must end within its <%= %> tag") if peek.tok_kind == :close
        unexpected(peek) unless accept_word("then") || ended
        nil
      end

      def parse_if(t)
        word = t.tok_text
        before = @ends
        conds = Node.list
        bodies = Array.new(0) { Node.list }
        conds << parse_condition(t, 0)
        accept_then
        bodies << parse_nodes
        while word == "if" && word?(peek, "elsif")
          other = advance
          conds << parse_condition(other, 0)
          accept_then
          bodies << parse_nodes
        end
        after_else = accept_word("else")
        others = after_else ? parse_nodes : Node.list
        close_word(t, word, after_else)
        return if_value(word, conds, bodies, others) if @ends == before

        word == "if" ? if_node(conds, bodies, others, t) : unless_node(conds[0], bodies[0], others, t)
      end

      # As nested Ternaries.
      def if_value(word, conds, bodies, others)
        e = value_of(others)
        i = conds.size - 1
        while i >= 0
          body = value_of(bodies[i])
          e = word == "if" ? Ternary.new(conds[i], body, e) : Ternary.new(conds[i], e, body)
          i -= 1
        end
        e
      end

      def if_node(conds, bodies, others, t)
        node = IfNode.new(conds[0], t.tok_line)
        bodies[0].each { |item| node.then_nodes << item }
        i = 1
        while i < conds.size
          node.elsif_conds << conds[i]
          node.elsif_bodies << bodies[i]
          i += 1
        end
        others.each { |item| node.else_nodes << item }
        node
      end

      def unless_node(cond, body, others, t)
        node = UnlessNode.new(cond, t.tok_line)
        body.each { |item| node.then_nodes << item }
        others.each { |item| node.else_nodes << item }
        node
      end

      def parse_case(t)
        before = @ends
        bare = !value_ahead?(peek)
        subject = NilLit.new
        subject = parse_condition(t, 0) unless bare
        first_when(t)
        values = Array.new(0) { Node.list }
        bodies = Array.new(0) { Node.list }
        while word?(peek, "when")
          branch = advance
          if peek.tok_kind == :term || peek.tok_kind == :eof || peek.tok_kind == :close
            error_at(branch, "'when' without a value")
          end
          values << when_values
          accept_then
          bodies << parse_nodes
        end
        after_else = accept_word("else")
        others = after_else ? parse_nodes : Node.list
        close_word(t, "case", after_else)
        return case_node(subject, bare, values, bodies, others, t) if @ends != before

        exprs = Node.list
        bodies.each { |body| exprs << value_of(body) }
        CaseExpr.new(subject, bare, values, exprs, value_of(others), t.tok_line)
      end

      # Steps to the first `when`. Blank text on the way, the indentation of its
      # line, is dropped.
      def first_when(t)
        loop do
          skip_terms
          nxt = peek
          return nil if word?(nxt, "when")

          blank = nxt.tok_kind == :text && nxt.tok_text.strip.empty?
          error_at(t, "text between 'case' and its first 'when'") if nxt.tok_kind == :out ||
                                                                     (nxt.tok_kind == :text && !blank)
          break unless blank

          advance
        end
        missing_end(t, "case") if peek.tok_kind == :eof
        error_at(t, "'case' without 'when'")
      end

      def case_node(subject, bare, values, bodies, others, t)
        node = CaseNode.new(subject, bare, t.tok_line)
        values.each { |list| node.when_values << list }
        bodies.each { |list| node.when_bodies << list }
        others.each { |item| node.else_nodes << item }
        node
      end

      # `begin ... end`. Behind it a `while` or `until` makes it the body of a
      # loop, which takes `break`.
      def parse_begin(t)
        from = @pos - 1
        alone = from == @head
        scope = @scope
        jumps = @jumps
        @scope = BLOCK_SCOPE if scope == NO_SCOPE && alone
        @jumps = 0
        nodes = parse_nodes
        close_word(t, "begin", false)
        @begin_from = from
        @begin_to = @pos
        if alone && (word?(peek, "while") || word?(peek, "until"))
          placed!(nodes)
        elsif @jumps > 0 && scope == NO_SCOPE
          outside(@jump)
        else
          jumps += @jumps
        end
        @scope = scope
        @jumps = jumps
        value_of(nodes)
      end

      # --- loops ------------------------------------------------------------------------

      # `while x do ... end`, `until x ... end`
      def parse_while(t)
        cond = parse_condition(t, NO_DO)
        body = loop_body(t)
        WhileNode.new(cond, body, t.tok_text == "until", false, t.tok_line, t.tok_at)
      end

      # `for a, b in list do ... end`
      def parse_for(t)
        targets = Node.list
        loop do
          break if word?(peek, "in")

          targets << parse_target
          break unless accept_op(",")
        end
        unexpected(peek) if targets.empty?
        expect_word("in")
        list = parse_condition(t, NO_DO)
        ForNode.new(targets, list, loop_body(t), t.tok_line, t.tok_at)
      end

      def loop_body(t)
        unexpected(peek) unless word?(peek, "do") || peek.tok_kind == :term
        skip_terms
        accept_word("do")
        body = parse_scope(BLOCK_SCOPE)
        close_word(t, t.tok_text, false)
        body
      end

      # --- next and break -----------------------------------------------------------------

      def parse_jump(t)
        outside(t) if @scope == NO_SCOPE
        error_at(t, "'break' from a proc is not supported in templates") if @scope == PROC_SCOPE && word?(t, "break")
        @jumps += 1
        @jump = t
        value = NilLit.new
        value = parse_values if value_ahead?(peek)
        JumpNode.new(t.tok_text, value, t.tok_line, t.tok_at)
      end

      def outside(t)
        word = t.tok_text
        if @around_output != NO_SCOPE
          error_at(t, "'#{word}' in a <%= %> tag is not supported in templates: write '<% #{word} if x %>' before it")
        end
        error_at(t, "'#{t.tok_text}' outside a block or a loop")
      end

      # The statements of a block or a loop.
      def parse_scope(scope)
        saved_scope = @scope
        saved_jumps = @jumps
        @scope = scope
        @jumps = 0
        nodes = parse_nodes
        placed!(nodes)
        @scope = saved_scope
        @jumps = saved_jumps
        nodes
      end

      # The interpreter leaves a block only between two statements, so each
      # `next` and `break` must be one: `x = y || next` is refused.
      def placed!(nodes)
        return nil if @jumps == 0 || jumps_in(nodes) == @jumps

        error_at(@jump, "'#{@jump.tok_text}' is supported only as a statement in templates, not within another " \
                        "expression: write 'next if x', 'x or next'")
      end

      def jumps_in(nodes)
        count = 0
        nodes.each { |node| count += jumps_of(node) }
        count
      end

      # How many of its `next` and `break` are where a statement is.
      def jumps_of(node)
        case node
        when JumpNode then return 1
        when StatementNode then return jumps_of(node.expr)
        when Seq then return jumps_in(node.statements)
        when Ternary then return jumps_of(node.then_expr) + jumps_of(node.else_expr)
        when BinOp then return node.op == "&&" || node.op == "||" ? jumps_of(node.right) : 0
        when RescueNode then return jumps_of(node.expr) + jumps_of(node.rescue_expr)
        when CaseExpr then return jumps_in(node.when_exprs) + jumps_of(node.else_expr)
        when UnlessNode then return jumps_in(node.then_nodes) + jumps_in(node.else_nodes)
        when IfNode, CaseNode then return jumps_in_branches(node)
        end
        0
      end

      def jumps_in_branches(node)
        count = 0
        case node
        when IfNode
          count = jumps_in(node.then_nodes) + jumps_in(node.else_nodes)
          node.elsif_bodies.each { |body| count += jumps_in(body) }
        when CaseNode
          count = jumps_in(node.else_nodes)
          node.when_bodies.each { |body| count += jumps_in(body) }
        end
        count
      end
    end
  end
end
