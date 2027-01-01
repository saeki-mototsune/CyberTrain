# The parts of Cybertrain::Template::ExprParser that read statements: the
# tags of a template and the text between them, assignments, and what stands
# behind a statement (`x if y`). What holds statements is in control_flow.rb.
module Cybertrain
  module Template
    class ExprParser
      # A whole template's statements.
      def parse_template
        nodes = parse_nodes
        stray(peek, false) unless peek.tok_kind == :eof
        nodes
      end

      # `(post:, size: 1 + 1, **options)`
      # @return [StrictLocals]
      def parse_strict_locals
        found = StrictLocals.new(true)
        open = peek
        bad_locals(open) unless accept_op("(")
        @within = COMMA
        until op_token?(peek, ")")
          parse_strict_local(found)
          break unless accept_op(",")
        end
        bad_locals(open) unless accept_op(")") && peek.tok_kind == :eof
        found
      end

      private

      def bad_locals(tok)
        error_at(tok, "bad strict locals comment (expected locals: (name:, ...))")
      end

      def parse_strict_local(found)
        t = advance
        if op_token?(t, "**")
          rest = advance
          return nil if word?(rest, "nil")

          bad_strict_local(rest) unless rest.tok_kind == :ident && Lexer.identifier?(rest.tok_text)
          found.strict_rest = "#{rest.tok_text}"
          return @names.declare(rest.tok_text)
        end
        # A new String, so that the lists of names stay lists of text: every
        # partial rendered looks its locals up in them.
        name = "#{t.tok_text}"
        bad_strict_local(t) unless t.tok_kind == :label && Lexer.identifier?(name)
        found.strict_names << name
        if value_ahead?(peek)
          found.strict_defaults << LocalDefault.new(name, parse_arg, t.tok_line, t.tok_at)
        else
          found.strict_required << name
        end
        @names.declare(name)
      end

      def bad_strict_local(tok)
        error_at(tok, "bad strict locals entry '#{tok.tok_text}' (expected name:)")
      end

      # --- lists of statements ----------------------------------------------------

      # The statements up to a closing bracket, the end of an output tag, or the
      # `end`, `else`, `elsif` or `when` of what is around them.
      def parse_nodes
        nodes = Node.list
        loop do
          skip_terms
          t = peek
          break if body_ends?(t)

          if t.tok_kind == :text
            advance
            nodes << TextNode.new(t.tok_text)
            next
          end
          nodes << (t.tok_kind == :out ? parse_output : statement_node(parse_statement, t.tok_line))
          next if t.tok_kind == :out && @toks[@pos - 1].tok_kind == :close
          break if body_ends?(peek)

          unexpected(peek) unless peek.tok_kind == :term
        end
        nodes
      end

      def body_ends?(tok)
        case tok.tok_kind
        when :eof, :close then true
        when :op then tok.tok_text == "}" || tok.tok_text == ")"
        when :ident
          word = tok.tok_text
          word == "end" || word == "else" || word == "elsif" || word == "when"
        else false
        end
      end

      def parse_body = value_of(parse_nodes)

      # The statements as one expression: nil for none, a Seq of several.
      def value_of(nodes)
        return NilLit.new if nodes.empty?
        return bare_node(nodes[0]) if nodes.size == 1

        list = Node.list
        nodes.each { |node| list << bare_node(node) }
        Seq.new(list)
      end

      def bare_node(node)
        case node
        when StatementNode then return node.expr
        end
        node
      end

      # e as the interpreter runs it in a list of statements.
      def statement_node(e, line)
        case e
        when AssignNode, IfNode, UnlessNode, CaseNode then return e
        when Call
          block = e.call_block
          return block_statement(e, block, line) unless block.nil? || block.brace
        end
        StatementNode.new(e, line)
      end

      # `x.each do |a| %>` and `helper do |f| %>`, whose body holds text.
      def block_statement(call, block, line)
        from = call.recv
        if from.nil?
          return StatementNode.new(call, line) if call.name == "loop"

          return helper_block(call, block, false)
        end
        plain = call.args.empty? && call.kwarg_names.empty?
        iterates = plain && (call.name == "each" || call.name == "each_with_index")
        slices = call.name == "each_slice"
        return StatementNode.new(call, line) if call.safe_nav || !(iterates || slices) || numbered?(from)

        call.take_block(nil)
        each = EachNode.new(slices ? call : from, block.params, call.name == "each_with_index", call.line)
        each.param_list = block.param_list
        block.body_nodes.each { |node| each.body_nodes << node }
        each
      end

      # `x.map` in `x.map.each do`: Compile.convert_call reads the two as one.
      def numbered?(node)
        case node
        when Call then return Call::WITHOUT_BLOCK.include?(node.name) && node.call_block.nil?
        end
        false
      end

      def helper_block(call, block, output)
        call.take_block(nil)
        node = BlockCallNode.new(call, block.params, output, call.line)
        node.param_list = block.param_list
        block.body_nodes.each { |item| node.body_nodes << item }
        node
      end

      # `<%= a %>`, `<%= a; b %>`, and `<%= f do |x| %>` up to the `end` of the
      # block.
      def parse_output
        out = advance
        raw = out.tok_text == "=="
        before = @ends
        saved_scope = @scope
        saved_around = @around_output
        @around_output = @scope
        # A `next` in an output tag would leave it half done.
        @scope = NO_SCOPE
        nodes = Node.list
        loop do
          skip_terms
          break if peek.tok_kind == :close

          nodes << parse_statement
          break unless @ends == before && peek.tok_kind == :term
        end
        @scope = saved_scope
        @around_output = saved_around
        error_at(out, raw ? "empty <%== %> tag" : "empty <%= %> tag") if nodes.empty?
        spans = @ends != before
        unexpected(peek) if spans && nodes.size > 1
        unless spans
          stray(peek, false) unless peek.tok_kind == :close
          advance
        end
        output_node(value_of(nodes), raw, out.tok_line)
      end

      def output_node(e, raw, line)
        case e
        when Call
          block = e.call_block
          unless block.nil? || block.brace || raw || !e.recv.nil? || e.name == "loop"
            return helper_block(e, block, true)
          end
        end
        OutputNode.new(e, raw, line)
      end

      # --- one statement ----------------------------------------------------------

      def parse_statement
        saved = @within
        @within = STATEMENT
        start = @pos
        @head = start
        first = peek
        e = op_token?(first, "*") && first.opens ? parse_target : parse_expr
        e = parse_targets(e, first) if target_list?(e) || op_token?(peek, ",")
        e = parse_modifier(e, start) while modifier?(peek)
        @within = saved
        e
      end

      def modifier?(tok)
        return false unless tok.tok_kind == :ident

        case tok.tok_text
        when "if", "unless", "while", "until", "rescue" then true
        else false
        end
      end

      # `e if x`, `e unless x`, `e while x`, `e until x` and `e rescue x`. start:
      # where the statement begins.
      def parse_modifier(e, start)
        after_begin = @begin_from == start && @begin_to == @pos
        t = advance
        @within = 0
        other = parse_expr
        line = t.tok_line
        case t.tok_text
        when "if" then Ternary.new(other, e, NilLit.new)
        when "unless" then Ternary.new(other, NilLit.new, e)
        when "rescue" then RescueNode.new(e, other, line, t.tok_at)
        else
          body = Node.list
          body << statement_node(e, line)
          WhileNode.new(other, body, t.tok_text == "until", after_begin, line, t.tok_at)
        end
      end

      # `( ... )`. `(a, b), c = x` starts like one.
      def parse_group
        first = @pos - 1 == @head
        e = parse_body
        expect_op(")")
        if target_list?(e) && !(first && (op_token?(peek, ",") || op_token?(peek, "=")))
          error("unexpected ',' in '#{@src}'")
        end
        e
      end

      # --- assignments --------------------------------------------------------------

      def assignment?(tok) = tok.tok_kind == :op && !tok.opens && ExprLexer::ASSIGNMENTS.include?(tok.tok_text)

      # What is assigned to target, whose operator is next.
      def parse_assigned(target)
        case target
        when LVar then return parse_variable(target.name, target.src_at)
        when IVar then return parse_variable("@#{target.name}", target.src_at)
        when IndexNode then return parse_store(target)
        when Call
          attribute_target(target) unless target.recv.nil?
        when ParamNode then return target
        end
        unexpected(peek)
        target
      end

      def attribute_target(call)
        @fault_at = call.src_at
        error("assigning to an attribute ('.#{call.name} =') is not supported in templates")
      end

      # `x = v`, `x += v`, `x ||= v`. In v the name is a local already, as in Ruby.
      def parse_variable(name, at)
        op = advance.tok_text
        line = @line
        ivar = name.start_with?("@")
        declare_local(name) unless ivar
        value = parse_value(op == "=")
        return AssignNode.new(name, value, at) if op == "="

        was = ivar ? IVar.new(name[1, name.length - 1].to_s, at) : LVar.new(name, line, at, true)
        way = op[0, op.length - 1].to_s
        return BinOp.new(way, was, AssignNode.new(name, value, at), line) if way == "||" || way == "&&"

        AssignNode.new(name, BinOp.new(way, was, value, line), at)
      end

      def declare_local(name)
        error("unexpected '=' in '#{@src}'") if ExprLexer::KEYWORDS.include?(name) || !Lexer.identifier?(name)
        @names.declare(name)
      end

      # `h[k] = v`, `h[k] += v`
      def parse_store(target)
        storable!(target)
        op = advance
        line = @line
        value = parse_value(op.tok_text == "=")
        way = op.tok_text[0, op.tok_text.length - 1].to_s
        StoreNode.new(target, way, value, line, op.tok_at)
      end

      def storable!(target)
        case target.index_expr
        when IndexPair then error("assigning to [from, count] is not supported in templates")
        end
        from = target.index_target
        case from
        when LVar
          error("flash is read only in templates") if from.name == "flash" && !from.declared
        end
        nil
      end

      # The right side of an assignment; lists: whether `1, 2` is an Array there.
      def parse_value(lists)
        lists &&= (@within & STATEMENT) != 0
        value = lists ? parse_values : parse_arg
        return value unless word?(peek, "rescue")

        t = advance
        RescueNode.new(value, parse_arg, t.tok_line, t.tok_at)
      end

      # `a`, or as an Array `a, *b`
      def parse_values
        t = peek
        splat = op_token?(t, "*") && t.opens
        value = splat ? parse_splat : parse_arg
        return value unless splat || op_token?(peek, ",")

        items = Node.list
        items << value
        saved = @within
        @within = COMMA
        items << (op_token?(peek, "*") ? parse_splat : parse_arg) while accept_op(",")
        @within = saved
        ArrayLit.new(items, t.tok_at)
      end

      # Whether e is no value but `a, b` in parentheses, or `*a`.
      def target_list?(e)
        case e
        when ParamNode then true
        else false
        end
      end

      # `a, (b, *c), d = values`, its first target read already. Before a `)` it
      # is the `(a, b)` of a longer one.
      def parse_targets(first, tok)
        targets = Node.list
        targets << target_of(first, tok)
        while accept_op(",")
          break if op_token?(peek, "=")

          targets << parse_target
        end
        return ParamNode.new("group", "", NilLit.new, targets) if op_token?(peek, ")")

        # `(a, b) = x` is `a, b = x`.
        targets = first.param_items if targets.size == 1 && target_list?(first) && first.param_kind == "group"
        expect_op("=")
        line = @line
        MultiAssign.new(targets, parse_value(true), line, tok.tok_at)
      end

      def parse_target
        t = peek
        if accept_op("*")
          return ParamNode.new("rest", "", NilLit.new, Node.list) unless value_ahead?(peek)

          t = peek
          one = parse_one_target
          unexpected(t) unless one.param_kind == "one"
          return ParamNode.new("rest", one.param_name, NilLit.new, Node.list)
        elsif accept_op("(")
          items = Node.list
          loop do
            items << parse_target
            break unless accept_op(",")
          end
          expect_op(")")
          return ParamNode.new("group", "", NilLit.new, items)
        end
        parse_one_target
      end

      def parse_one_target
        t = peek
        saved = @within
        @within = COMMA | TARGET
        e = parse_postfix(parse_primary)
        @within = saved
        target_of(e, t)
      end

      def target_of(e, tok)
        name = ""
        case e
        when ParamNode then return e
        when LVar
          declare_local(e.name)
          name = e.name
        when IVar then name = "@#{e.name}"
        when IndexNode
          storable!(e)
          return ParamNode.new("index", "", e, Node.list)
        when Call
          attribute_target(e) unless e.recv.nil?
        end
        unexpected(tok) if name.empty?
        ParamNode.new("one", name, NilLit.new, Node.list)
      end
    end
  end
end

require "cybertrain/template/control_flow"
