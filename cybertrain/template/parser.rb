# Cybertrain::Template::Parser -- turns lexer tokens into the AST.
#
# TreeBuilder nests the template's tags (if/elsif/else/unless, case, each,
# helper blocks, end) into a node tree; ExprParser (expr_parser.rb) parses the
# Ruby inside one tag.
#
# Anything outside the subset is a SyntaxError "<name>:<line>: <what>".
require "cybertrain/template/ast"
require "cybertrain/template/lexer"
require "cybertrain/template/local_names"
require "cybertrain/template/expr_parser"

module Cybertrain
  module Template
    module Parser
      def self.parse(tokens, name)
        names = LocalNames.new(Lexer.strict_locals?(tokens))
        Lexer.strict_locals(tokens, name).each { |local| names.declare(local) }
        TreeBuilder.new(name, names).build(tokens)
      end

      # One statement outside any template: `name = expr` (an AssignNode) or
      # an expression, what the console reads per line. `constants: true`
      # (the console's) parses a capitalised name such as `Article` into a
      # ConstRef, which the interpreter resolves through the helpers'
      # `constant(name)` hook; with the default a constant is the same
      # SyntaxError as in a template.
      def self.parse_statement(source, name, line, constants: false)
        ExprParser.new(source, name, line, LocalNames.new, constants: constants).parse_statement
      end
    end

    # An open block while building the tree: what opened it and the node
    # list that tags are currently appended to (then/elsif/else bodies).
    class Frame
      attr_reader :opener, :word, :line, :frame_at
      # frame_params: of a block, the names of its parameters, to which its
      # `end` adds the ones it used unwritten (`it`).
      attr_accessor :frame_target, :in_else, :is_block, :frame_params

      # frame_at: where the opening tag's code starts, as src_at.
      def initialize(opener, word, line, target, frame_at)
        @opener = opener
        @word = word
        @line = line
        @frame_at = frame_at
        @frame_target = target
        @in_else = false
        @is_block = false
        @frame_params = Array.new(0) { "" }
      end
    end

    class TreeBuilder
      def initialize(name, names)
        @name = name
        @names = names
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
          when :output then output(without_comment(t.tag_text), false, t.line)
          when :output_raw then output(without_comment(t.tag_text), true, t.line)
          when :code then statement(without_comment(t.tag_text), t.line)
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
      def expressions(source, line, skip)
        ExprParser.new(source, @name, line, @names, src_at: @tag_at + skip)
      end

      def expression(source, line, skip) = expressions(source, line, skip).parse_all

      # A tag's code without the comment it ends with (`<% end # note %>`).
      def without_comment(code)
        at = ExprLexer.comment_at(code, @names)
        at < 0 ? code : code[0, at].to_s.rstrip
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

        word = first_word(code)
        after = code[word.length, code.length - word.length].to_s
        rest = after.strip
        skip = word.length + Lexer.leading_blanks(after)
        top = @stack.last
        if code == "end"
          error(line, "'end' without an opening block") if @stack.size == 1
          finish_case(top)
          @names.close_block.each { |name| top.frame_params << name } if top.is_block
          @stack.pop
        elsif code == "else"
          start_else(top, line)
        elsif word == "elsif"
          start_elsif(top, rest, line, skip)
        elsif word == "when"
          start_when(top, rest, line, skip)
        else
          error(line, "'#{word}' without a condition") if rest.empty? && (word == "if" || word == "unless")
          at = do_index(code)
          at >= 0 ? open_block(code, at, false, false, line) : expression_tag(code, line)
        end
      end

      # The name or keyword code starts with, "" for anything else.
      def first_word(code)
        i = 0
        i += 1 while i < code.length && ((code[i] >= "a" && code[i] <= "z") || code[i] == "_")
        code[0, i].to_s
      end

      # A tag that is a statement, or that opens an `if`, `unless` or `case`.
      def expression_tag(code, line)
        parser = expressions(code, line, 0)
        parsed = parser.parse_tag
        target = @stack.last.frame_target
        case parser.opened
        when "if"
          node = IfNode.new(parsed, line)
          target << node
          @stack << Frame.new(node, "if", line, node.then_nodes, @tag_at)
        when "unless"
          node = UnlessNode.new(parsed, line)
          target << node
          @stack << Frame.new(node, "unless", line, node.then_nodes, @tag_at)
        when "case"
          node = CaseNode.new(parsed, code == "case", line)
          target << node
          # Until the first `when`, tags land in a scratch list that
          # start_when checks holds only blank text (and drops).
          @stack << Frame.new(node, "case", line, Node.list, @tag_at)
        else
          case parsed
          when AssignNode then target << parsed
          else target << StatementNode.new(parsed, line)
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
          op.when_values << expressions(rest, line, skip).parse_list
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
          op.elsif_conds << expressions(rest, line, skip).parse_condition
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
        each_word = ""
        each_word = "each" if head.end_with?(".each")
        each_word = "each_with_index" if head.end_with?(".each_with_index")
        unless each_word.empty?
          iter = expression(head[0, head.length - each_word.length - 1], line, 0)
          return open_each(iter, each_word, code, at, line)
        end

        # `<% total = items.sum do |x| %>`: the block belongs to the call
        # on the right of the assignment.
        stmt = expression(head, line, 0)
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
            error(line, "'#{call.name}' already has a block") unless call.call_block.nil?
            params = Array.new(0) { "" }
            node = BlockCallNode.new(call, params, output, line)
            node.param_list = block_params(code, at, params, line)
            push_block(node, node, call.name, line, node.body_nodes, params)
            return
          end
          error(line, "'#{call.name}' already has a { } block") unless call.call_block.nil?
          if call.name == "each_slice"
            # Iterates like each, over the Array of slices the call returns.
            error(line, "'each_slice' with a block cannot be assigned") unless assign_name.empty?
            return open_each(call, "each_slice", code, at, line)
          end
          # A value block (map, select ...) or an output block (tag.div):
          # the call is an ordinary expression whose Call carries the block.
          params = Array.new(0) { "" }
          block = BlockNode.new(params, false, NilLit.new, line)
          block.param_list = block_params(code, at, params, line)
          call.call_block = block
          stand = StatementNode.new(call, line)
          if !assign_name.empty?
            stand = AssignNode.new(assign_name, call)
          elsif output
            stand = OutputNode.new(call, raw, line)
          end
          push_block(stand, block, call.name, line, block.body_nodes, params)
        else
          error(line, "a do block needs a method call: '#{head}'")
        end
      end

      def open_each(iter, word, code, at, line)
        params = Array.new(0) { "" }
        node = EachNode.new(iter, params, word == "each_with_index", line)
        node.param_list = block_params(code, at, params, line)
        push_block(node, node, word, line, node.body_nodes, params)
      end

      # node goes where the tag stands; what follows, up to the `end`, goes to
      # target, the body of opener.
      def push_block(node, opener, word, line, target, params)
        @stack.last.frame_target << node
        frame = Frame.new(opener, word, line, target, @tag_at)
        frame.is_block = true
        frame.frame_params = params
        @stack << frame
        nil
      end

      # Opens the scope of the block whose ` do` stands at `at` in code, and
      # reads its parameters: their names into names.
      def block_params(code, at, names, line)
        written = code[at + 3, code.length - at - 3].to_s
        skip = at + 3 + Lexer.leading_blanks(written)
        source = written.strip
        @names.open_block(source.empty?)
        return ParamList.new if source.empty?

        expressions(source, line, skip).parse_pipes(names)
      end
    end
  end
end
