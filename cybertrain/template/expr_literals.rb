# The parts of Cybertrain::Template::ExprParser that read literals, arguments,
# blocks and lambdas.
module Cybertrain
  module Template
    # What the brackets of a call, an Array or a Hash hold. The pairs are the
    # parallel Arrays of HashLit.
    class ItemList
      attr_reader :list_items, :pair_keys, :pair_names, :pair_values, :pair_ats, :pair_texts
      # The BlockNode of an `&x`, else nil.
      attr_accessor :list_block

      def initialize
        @list_items = Node.list
        @pair_keys = Node.list
        @pair_names = Array.new(0) { "" }
        @pair_values = Node.list
        @pair_ats = Array.new(0) { 0 }
        @pair_texts = Array.new(0) { "" }
        @list_block = nil
      end

      def add_pair(key, name, text, value, at)
        @pair_keys << key
        @pair_names << name
        @pair_texts << text
        @pair_values << value
        @pair_ats << at
        nil
      end

      def to_hash_lit(at, line)
        HashLit.new(@pair_keys, @pair_names, @pair_values, @pair_ats, @pair_texts, at, line)
      end
    end

    class ExprParser
      private

      # --- strings, symbols, words, regular expressions -----------------------

      def literal(t)
        case t.tok_kind
        when :str, :dstr then adjacent(t)
        when :sym then SymLit.new(t.tok_text, t.tok_at)
        when :dsym then dynamic_symbol(t)
        when :words, :symbols then word_list(t, t.tok_kind == :symbols)
        when :dwords, :dsymbols then word_list(t, t.tok_kind == :dsymbols)
        when :regex then regex_node(t)
        else
          unexpected(t)
          NilLit.new
        end
      end

      # "a" 'b' "#{c}" is one String.
      def adjacent(t)
        first = string_of(t)
        return first unless peek.tok_kind == :str || peek.tok_kind == :dstr

        parts = Node.list
        add_parts(parts, first)
        add_parts(parts, string_of(advance)) while peek.tok_kind == :str || peek.tok_kind == :dstr
        joined(parts, t.tok_at)
      end

      def string_of(t)
        return StrLit.new(t.tok_text, t.tok_at) if t.tok_kind == :str

        joined(string_parts(t.tok_text, t.body_at, true), t.tok_at)
      end

      def add_parts(parts, node)
        case node
        when Interp then node.parts.each { |part| parts << part }
        else parts << node
        end
        nil
      end

      # Parts as one node: a StrLit when all are.
      def joined(parts, src_at)
        text = +""
        parts.each do |part|
          case part
          when StrLit then text << part.str_value
          else return Interp.new(parts, src_at)
          end
        end
        whole = "#{text}" # a local, rooted: see SafeString.of
        StrLit.new(whole, src_at)
      end

      # "text #{expr} more" -> StrLit pieces and expressions. raw is as in the
      # source, from body_at on; escapes: whether a backslash is replaced (a
      # regular expression keeps its own).
      def string_parts(raw, body_at, escapes)
        parts = Node.list
        buf = +""
        n = raw.length
        i = 0
        while i < n
          c = raw[i]
          if c == "\\" && i + 1 < n
            size = escapes ? escape_size(raw, i) : 2
            buf << (escapes ? escape_text(raw, i, size) : raw[i, size].to_s)
            i += size
          elsif c == "\r" && i + 1 < n && raw[i + 1] == "\n"
            # A line end is "\n" to Ruby.
            i += 1
          elsif c == "#" && variable_end(raw, i + 1) > 0
            close = variable_end(raw, i + 1)
            unless buf.empty?
              piece = "#{buf}"
              parts << StrLit.new(piece)
            end
            buf = +""
            parts << IVar.new(raw[i + 2, close - i - 2].to_s, body_at + i + 1)
            i = close
          elsif c == "#" && i + 1 < n && raw[i + 1] == "{"
            close = interpolation_end(raw, i + 2, body_at)
            unless buf.empty?
              piece = "#{buf}"
              parts << StrLit.new(piece)
            end
            buf = +""
            line = @line + raw[0, i].to_s.count("\n")
            parts << embedded(raw[i + 2, close - i - 3].to_s, line, body_at + i + 2)
            i = close
          else
            buf << c
            i += 1
          end
        end
        tail = "#{buf}"
        parts << StrLit.new(tail) unless tail.empty?
        parts
      end

      def interpolation_end(raw, i, body_at)
        close = ExprLexer.interpolation_end(raw, i, @name, @line, body_at)
        error("unterminated interpolation in '#{@src}'") if close < 0
        close
      end

      # Where the variable of a `"#@name"` ends, whose `@` is at i; 0 for a `#`
      # that is text.
      def variable_end(raw, i)
        c = raw[i].to_s
        nxt = raw[i + 1].to_s
        if c == "$" && !nxt.empty? && (name_char?(nxt) || "~*$?!@/\\;,.=:<>\"&`'+".include?(nxt))
          error("'\#$#{nxt}' in a string is a global variable, which templates do not support")
        end
        return 0 if c != "@"

        error("'\#@@' in a string is a class variable, which templates do not support") if nxt == "@"
        return 0 if nxt.empty? || !name_char?(nxt) || (nxt >= "0" && nxt <= "9")

        j = i + 1
        j += 1 while j < raw.length && name_char?(raw[j].to_s)
        j
      end

      def name_char?(c)
        (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "_" || (c >= "0" && c <= "9")
      end

      def embedded(code, line, src_at)
        ExprParser.new(code, @name, line, @names, src_at: src_at, constants: @constants).parse_embedded
      end

      # How many characters the escape at i takes. A run of \xNN is one: its
      # bytes may make one character.
      def escape_size(raw, i)
        case raw[i + 1]
        when "u"
          return 6 unless raw[i + 2] == "{"

          stop = raw.index("}", i)
          error("unterminated \\u{ in a string") if stop.nil?
          stop - i + 1
        when "x"
          j = i
          j += hex?(raw[j + 3].to_s) ? 4 : 3 while raw[j, 2] == "\\x"
          j - i
        when "0", "1", "2", "3", "4", "5", "6", "7"
          j = i + 2
          j += 1 while j < i + 4 && raw[j].to_s >= "0" && raw[j].to_s <= "7" && j < raw.length
          j - i
        when "\r" then raw[i + 2] == "\n" ? 3 : 2
        else 2
        end
      end

      def hex?(c) = c.length == 1 && "0123456789abcdefABCDEF".include?(c)

      def escape_text(raw, i, size)
        c = raw[i + 1]
        case c
        when "n" then "\n"
        when "t" then "\t"
        when "r" then "\r"
        when "e" then "\e"
        when "s" then " "
        when "a" then "\a"
        when "b" then "\b"
        when "v" then "\v"
        when "f" then "\f"
        when "\n", "\r" then ""
        when "0", "1", "2", "3", "4", "5", "6", "7" then code_points(raw[i + 1, size - 1].to_s, 8)
        when "u"
          code_points(raw[i + 2] == "{" ? raw[i + 3, size - 4].to_s : raw[i + 2, 4].to_s, 16)
        when "x" then escaped_bytes(raw[i, size].to_s)
        when "c", "C", "M"
          error("the escape \\#{c} is not supported in templates")
          ""
        else c.to_s
        end
      end

      # The characters of the numbers in text, blanks between them.
      def code_points(text, base)
        codes = Array.new(0) { 0 }
        text.split(" ").each do |digits|
          code = digits.to_i(base)
          bad = base == 16 && (digits.empty? || digits.chars.any? { |c| !hex?(c) })
          error("bad escape \\u#{text} in a string") if bad || code > 0x10ffff
          codes << code
        end
        error("bad escape \\u#{text} in a string") if codes.empty?
        codes.pack("U*")
      end

      # "\xe3\x81\x82"
      def escaped_bytes(text)
        bytes = Array.new(0) { 0 }
        text.split("\\x").each do |digits|
          next if digits.empty?

          error("bad escape \\x#{digits} in a string") unless hex?(digits[0].to_s)
          bytes << digits.to_i(16)
        end
        out = bytes.pack("C*").force_encoding("UTF-8")
        error("the escapes #{text} in a string are not UTF-8") if bytes.empty? || !out.valid_encoding?
        out
      end

      def dynamic_symbol(t)
        text = joined(string_parts(t.tok_text, t.body_at, true), t.tok_at)
        case text
        when StrLit then return SymLit.new(text.str_value, t.tok_at)
        end
        DynamicSym.new(text, t.tok_at)
      end

      # %w[a b], %i[a b], and %W and %I, whose words may hold interpolations.
      def word_list(t, symbols)
        items = Node.list
        raw = t.tok_text
        plain = t.tok_kind == :words || t.tok_kind == :symbols
        i = 0
        while i < raw.length
          if blank?(raw[i])
            i += 1
            next
          end
          stop = word_end(raw, i, !plain, t.body_at)
          at = t.body_at + i
          word = raw[i, stop - i].to_s
          items << (plain ? StrLit.new(unescaped_word(word), at) : joined(string_parts(word, at, true), at))
          i = stop
        end
        ArrayLit.new(symbols ? symbols_of(items) : items, t.tok_at)
      end

      def blank?(c) = c == " " || c == "\n" || c == "\t" || c == "\r"

      def word_end(raw, i, interpolation, at)
        j = i
        while j < raw.length && !blank?(raw[j])
          if raw[j] == "\\" then j += 2
          elsif interpolation && raw[j] == "#" && raw[j + 1] == "{" then j = interpolation_end(raw, j + 2, at)
          else j += 1
          end
        end
        j > raw.length ? raw.length : j
      end

      # A backslash in %w[ ] hides a blank, a bracket or itself.
      def unescaped_word(word)
        buf = +""
        i = 0
        while i < word.length
          hidden = word[i] == "\\" && i + 1 < word.length
          i += 1 if hidden && (blank?(word[i + 1]) || "\\[](){}<>".include?(word[i + 1]))
          buf << word[i]
          i += 1
        end
        "#{buf}"
      end

      def symbols_of(items)
        out = Node.list
        items.each do |item|
          case item
          when StrLit then out << SymLit.new(item.str_value, item.src_at)
          when Interp then out << DynamicSym.new(item, item.src_at)
          end
        end
        out
      end

      # The options are Regexp.new's: 1 for i, 2 for x, 4 for m.
      def regex_node(t)
        options = 0
        options |= 1 if t.tok_flags.include?("i")
        options |= 2 if t.tok_flags.include?("x")
        options |= 4 if t.tok_flags.include?("m")
        parts = string_parts(t.tok_text, t.body_at, false)
        whole = joined(parts, t.tok_at)
        case whole
        when StrLit then check_regex(whole.str_value, options)
        end
        RegexLit.new(parts, options, @line, t.tok_at)
      end

      def check_regex(text, options)
        message = ""
        begin
          Regexp.new(text, options)
        rescue RegexpError => e
          message = e.message
        end
        error("bad regular expression: #{message}") unless message.empty?
        nil
      end

      # --- Arrays, Hashes, arguments --------------------------------------------

      def parse_array(t)
        index = @index_at == t.tok_at
        list = ItemList.new
        parse_items(list, "]", COMMA)
        list.list_items << list.to_hash_lit(list.pair_ats[0], t.tok_line) unless list.pair_names.empty?
        unexpected_block(list)
        array = ArrayLit.new(list.list_items, t.tok_at)
        @index_array = array if index
        array
      end

      def parse_hash(t)
        list = ItemList.new
        parse_items(list, "}", COMMA)
        unexpected_block(list)
        unless list.list_items.empty?
          @fault_at = t.tok_at
          error("a Hash takes pairs, 'key: value', in '#{@src}'")
        end
        list.to_hash_lit(t.tok_at, t.tok_line)
      end

      def unexpected_block(list)
        error("unexpected '&' in '#{@src}'") unless list.list_block.nil?
        nil
      end

      # What stands between two brackets, a comma after the last item or not.
      # within: for the first item, @within (the first argument of a call may
      # itself be a call that takes all there is: `f(g 1, 2)`).
      def parse_items(list, close, within)
        saved = @within
        @within = within
        loop do
          break if op_token?(peek, close)

          parse_item(list)
          @within = COMMA
          break unless accept_op(",")
        end
        expect_op(close)
        @within = saved
        nil
      end

      # One argument, or one item of an Array or a Hash.
      def parse_item(list)
        t = peek
        if t.tok_kind == :label || t.tok_kind == :dlabel
          parse_labelled(list)
        elsif op_token?(t, "**")
          advance
          splat = DoubleSplat.new(parse_arg, t.tok_line, t.tok_at)
          list.add_pair(splat, "**", "**", splat, t.tok_at)
        elsif op_token?(t, "&")
          error("two blocks in '#{@src}'") unless list.list_block.nil?
          list.list_block = parse_passed_block
        else
          item = op_token?(t, "*") ? parse_splat : parse_arg
          return parse_rocket(list, item, t.tok_at) if accept_op("=>")

          error("positional argument after keyword arguments in '#{@src}'") unless list.pair_names.empty?
          list.list_items << item
        end
        nil
      end

      # `name: value`, `name:` and `"a #{b}": value`
      def parse_labelled(list)
        t = advance
        if t.tok_kind == :dlabel
          key = dynamic_symbol(t)
          case key
          when SymLit then list.add_pair(key, key.sym_name, "", pair_value, t.tok_at)
          else list.add_pair(key, "", "node", pair_value, t.tok_at)
          end
          return nil
        end
        name = t.tok_text
        key = SymLit.new(name, t.tok_at)
        value = value_ahead?(peek) || keyword_ahead?(peek) ? pair_value : same_name(t)
        list.add_pair(key, name, "", value, t.tok_at)
      end

      # Whether `if` and the like stand at tok, which behind a label start a
      # value.
      def keyword_ahead?(tok)
        return false unless tok.tok_kind == :ident

        ExprLexer::CONDITIONS.include?(tok.tok_text) || ExprLexer::LOOPS.include?(tok.tok_text)
      end

      # `f(post:)` is `f(post: post)`.
      def same_name(t)
        name = t.tok_text
        unexpected(peek) unless Lexer.identifier?(name) && !ExprLexer::KEYWORDS.include?(name)
        @names.use_implicit(name) if @names.implicit_parameter?(name)
        variable(name, t.tok_at, @names.local?(name))
      end

      # `"a" => value`, `:a => value`, `x => value`
      def parse_rocket(list, key, at)
        value = pair_value
        case key
        when StrLit then list.add_pair(key, key.str_value, "text", value, at)
        when SymLit then list.add_pair(key, key.sym_name, "", value, at)
        when Splat then error("unexpected '=>' in '#{@src}'")
        else list.add_pair(key, "", "node", value, at)
        end
        nil
      end

      def pair_value
        saved = @within
        @within |= COMMA
        value = parse_arg
        @within = saved
        value
      end

      # --- calls --------------------------------------------------------------

      def parse_call(recv, name, safe, src_at)
        line = @line
        list = ItemList.new
        t = peek
        command = false
        if joins?(t, "(") && !t.spaced
          advance
          parse_items(list, ")", 0)
        elsif command_start?(t)
          command = true
          index = recv.nil? && op_token?(t, "[") && !@names.certain? && Lexer.identifier?(name)
          return parse_maybe_index(name, line, src_at) if index

          parse_command_items(list, name)
        end
        call = call_node(recv, name, list, safe, line, src_at)
        call.local_reading = local_reading(call, list)
        call.take_block(list.list_block) unless list.list_block.nil?
        return call unless block_ahead?(peek) && !(command && op_token?(peek, "{"))

        error("two blocks in '#{@src}'") unless list.list_block.nil?
        partial_block!(call, src_at)
        call.take_block(parse_block(name, BLOCK_SCOPE))
        call
      end

      # Refuses `render partial: "card" do`: the block is for the partial that
      # `layout:` or the first argument names.
      def partial_block!(call, at)
        return nil unless call.name == "render" && call.recv.nil? && call.args.empty?
        return nil if call.kwarg_names.include?("component") || !call.kwarg_names.include?("partial")

        @fault_at = at
        error("'render partial:' takes no block: write 'render layout: \"name\" do' or 'render \"name\" do'")
      end

      # `show n [0], 1` is show(n([0], 1)), but show(n[0], 1) where the partial
      # was given an n: the call as the latter, nil when it is no such.
      def local_reading(call, list)
        return nil unless list.list_items.size == 1 && list.pair_names.empty? && list.list_block.nil?

        inner = list.list_items[0]
        case inner
        when Call
          return nil if inner.index_more.empty?

          other = Call.new(call.recv, call.name, inner.args, inner.kwarg_names, inner.kwarg_values, call.safe_nav,
                           call.line, inner.kwarg_ats, call.src_at)
          other.index_more = inner.index_more
          @names.note_read(inner.index_more, other)
          other.take_block(inner.call_block) unless inner.call_block.nil?
          return other
        end
        nil
      end

      # A pair whose key is no text goes in as `**{ key => value }`.
      def call_node(recv, name, list, safe, line, src_at)
        names = Array.new(0) { "" }
        values = Node.list
        i = 0
        while i < list.pair_names.size
          if list.pair_texts[i] == "node"
            single = ItemList.new
            single.add_pair(list.pair_keys[i], "", "node", list.pair_values[i], list.pair_ats[i])
            names << "**"
            values << DoubleSplat.new(single.to_hash_lit(list.pair_ats[i], line), line, list.pair_ats[i])
          else
            names << list.pair_names[i]
            values << list.pair_values[i]
          end
          i += 1
        end
        Call.new(recv, name, list.list_items, names, values, safe, line, list.pair_ats, src_at)
      end

      # `name [0]` and what follows, where nothing says whether name is a local.
      # It is read as the call `name([0] ...)`, whose Array is an item of the
      # local when there is one (Call#index_call). Behind an operator Ruby takes
      # no call without parentheses, so there, but for `!name [0]` alone, and
      # where a comma or a `do` belongs to something else than that call, only a
      # local will do (Call#index_only).
      def parse_maybe_index(name, line, src_at)
        saved_at = @index_at
        saved_array = @index_array
        @index_at = peek.tok_at
        list = ItemList.new
        only = (@within & OPERAND) != 0 ? parse_index_operand(list) : parse_index_items(list, name)
        call = call_node(nil, name, list, false, line, src_at)
        mark_index(call, list, only || word?(@toks[@pos - 1], "end"))
        call.take_block(list.list_block) unless list.list_block.nil?
        @index_at = saved_at
        @index_array = saved_array
        return call unless word?(peek, "do") && block_ahead?(peek)

        call.take_block(parse_block(name, BLOCK_SCOPE))
        call
      end

      # The brackets behind an operator, with what binds as tightly. Whether
      # only a local will do.
      def parse_index_operand(list)
        banged = @pos > 1 && op_token?(@toks[@pos - 2], "!")
        list.list_items << parse_postfix(parse_primary)
        t = peek
        !banged || binding_of(t) > 0 || op_token?(t, "?") || op_token?(t, "..") || op_token?(t, "...")
      end

      # As parse_command_items, but for a `do`, which a call among the items
      # takes, and a comma of a list around them, which ends them.
      def parse_index_items(list, name)
        saved = @within
        @within = saved & ~STATEMENT
        parse_item(list)
        @within = saved
        return false unless op_token?(peek, ",")
        return true if (saved & COMMA) != 0

        advance
        parse_command_items(list, name)
        false
      end

      # `post [0]` and no more: Call#index_call; with more: Call#index_more.
      def mark_index(call, list, only)
        size = @index_array.items.size
        return nil unless size == 1 || size == 2

        if list.list_items.size == 1 && list.pair_names.empty? && list.list_block.nil?
          call.index_call = true
          call.index_only = only
        else
          call.index_more = call.name
        end
        @names.note_read(call.name, call)
        @names.note_read(call.name, @index_array)
        @index_array.index_of = call.name
        @index_array.index_line = call.line
        nil
      end

      # Arguments without parentheses. Where a comma belongs to a list around
      # the call, Ruby refuses a second one.
      def parse_command_items(list, name)
        saved = @within
        @within = (saved | NO_DO) & ~(STATEMENT | OPERAND)
        loop do
          parse_item(list)
          break unless op_token?(peek, ",")

          if (saved & COMMA) != 0
            error("write '#{name}(...)' with parentheses among other arguments in '#{@src}'")
          end
          advance
          @within = NO_DO | COMMA
        end
        @within = saved
        nil
      end

      # --- blocks -------------------------------------------------------------

      # `{ |a, b| ... }` or `do |a, b| ... end`, from its opening word on. Of a
      # block that ends in another tag body_nodes are the statements, else
      # brace_expr is their value. word: what the block is given to.
      def parse_block(word, scope)
        opener = advance
        names = Array.new(0) { "" }
        list = ParamList.new
        empty = accept_op("||")
        pipes = !empty && accept_op("|")
        @names.open_block(!empty && !pipes)
        if pipes
          parse_params(names, list, "|")
          expect_op("|")
        end
        finish_block(names, list, opener, word, scope)
      end

      # The statements of a block up to its `}` or `end`; adds the implicit
      # parameters they use to names.
      def finish_block(names, list, opener, word, scope)
        before = @ends
        # `<%= f do |x| %>`: the one place where an output tag may end early.
        advance if peek.tok_kind == :close
        nodes = parse_scope(scope)
        op_token?(opener, "{") ? close_braces(opener, word) : close_word(opener, word, false)
        @names.close_block(list).each { |name| names << name }
        spans = @ends != before
        block = BlockNode.new(names, !spans, spans ? NilLit.new : value_of(nodes), opener.tok_line)
        nodes.each { |node| block.body_nodes << node } if spans
        block.param_list = list
        block
      end

      # The parameters before close: `a, (b, c), *d, e = 1; f`
      def parse_params(names, list, close)
        until params_end?(close)
          if peek.tok_kind == :term
            advance
            parse_block_locals(names, list, close)
            break
          end
          list.param_nodes << parse_param(names)
          break unless accept_op(",") || peek.tok_kind == :term

          list.spreads = op_token?(@toks[@pos - 1], ",") && params_end?(close)
        end
        nil
      end

      def params_end?(close) = op_token?(peek, close) || peek.tok_kind == :eof || word?(peek, "do")

      def parse_block_locals(names, list, close)
        until params_end?(close)
          list.param_nodes << ParamNode.new("local", param_name(names), NilLit.new, Node.list)
          break unless accept_op(",")
        end
        nil
      end

      def param_name(names)
        t = advance
        unexpected(t) unless t.tok_kind == :ident && Lexer.identifier?(t.tok_text)
        unexpected(t) if ExprLexer::KEYWORDS.include?(t.tok_text)
        names << t.tok_text
        @names.declare_parameter(t.tok_text)
        t.tok_text
      end

      def parse_param(names)
        t = peek
        if accept_op("*")
          return ParamNode.new("rest", peek.tok_kind == :ident ? param_name(names) : "", NilLit.new, Node.list)
        elsif accept_op("(")
          items = Node.list
          loop do
            items << parse_param(names)
            break unless accept_op(",")
          end
          expect_op(")")
          return ParamNode.new("group", "", NilLit.new, items)
        elsif t.tok_kind == :label || op_token?(t, "**")
          error("a block's keyword parameters are not supported in templates")
        elsif op_token?(t, "&")
          error("a block's &block parameter is not supported in templates")
        end
        name = param_name(names)
        return ParamNode.new("one", name, NilLit.new, Node.list) unless accept_op("=")

        saved = @within
        @within = NO_PIPE | COMMA
        value = parse_ternary
        @within = saved
        ParamNode.new("default", name, value, Node.list)
      end

      # `&:name`, `&method(:name)` and `&x`, as a block that does the same.
      def parse_passed_block
        at = advance.tok_at
        slot = "&#{at}"
        names = Array.new(0) { "" }
        t = peek
        if t.tok_kind == :sym
          advance
          names << slot
          given = SymLit.new(t.tok_text, t.tok_at)
          item = LVar.new(slot, @line, t.tok_at, true)
          return passed_block(names, call_node(item, t.tok_text, ItemList.new, false, @line, t.tok_at), given)
        elsif word?(t, "method") && glued_paren?(token_at(@pos + 1)) && token_at(@pos + 2).tok_kind == :sym
          advance
          advance
          t = advance
          expect_op(")")
          names << slot
          list = ItemList.new
          list.list_items << LVar.new(slot, @line, t.tok_at, true)
          given = SymLit.new(t.tok_text, t.tok_at)
          return passed_block(names, call_node(nil, t.tok_text, list, false, @line, t.tok_at), given)
        end
        given = parse_arg
        rest = "#{slot}*"
        names << rest
        block = passed_block(names, PassedCall.new(slot, rest, @line), given)
        block.param_list.param_nodes << ParamNode.new("rest", rest, NilLit.new, Node.list)
        block
      end

      def passed_block(names, body, given)
        block = BlockNode.new(names, true, body, @line)
        block.passed = given
        block
      end

      # `->(x) { expr }`, `-> x do expr end`
      def parse_arrow(t)
        names = Array.new(0) { "" }
        list = ParamList.new
        grouped = op_token?(peek, "(")
        @names.open_block(!grouped && peek.tok_kind != :ident)
        if grouped
          advance
          parse_params(names, list, ")")
          expect_op(")")
        else
          parse_params(names, list, "{")
        end
        unexpected(peek) unless op_token?(peek, "{") || word?(peek, "do")
        lambda_node(finish_block(names, list, advance, "lambda", BLOCK_SCOPE), true, t)
      end

      # `lambda { |x| expr }` and `proc do |x| expr end`
      def parse_lambda_call(word, t)
        strict = word == "lambda"
        lambda_node(parse_block(word, strict ? BLOCK_SCOPE : PROC_SCOPE), strict, t)
      end

      def lambda_node(block, strict, t)
        body = block.brace ? block.brace_expr : value_of(block.body_nodes)
        LambdaNode.new(block.params, block.param_list, body, strict, t.tok_line, t.tok_at)
      end
    end
  end
end
