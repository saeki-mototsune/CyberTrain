require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/model_scan"

module Cybertrain
  module Gen
    # One name a `permit` lists. shape is :scalar (`:title`), :list
    # (`tags: []`) or :nested (`meta: [:source]`, whose names are children).
    # A :nested level also takes a form's indexed records
    # (Params#permitted_each): the list does not say which is meant.
    class PermitField
      attr_reader :name, :shape, :children

      def initialize(name, shape, children)
        @name = name
        @shape = shape
        @children = children
      end
    end

    # What one action permits: key is the level its names are under
    # ("article" for `params.require(:article)`, "" for `params.permit`),
    # path and line where the permit starts, or the action's `def` when it
    # permits nothing.
    class PermitSet
      attr_reader :key, :fields, :path, :line

      def initialize(key, fields, path, line)
        @key = key
        @fields = fields
        @path = path
        @line = line
      end
    end

    # A class or concern whose methods an action can call: the file and the
    # lines (1-based) of its `class` or `module` line and of its `end`.
    # scope_callback_lines are the lines that may declare its callbacks.
    class PermitScope
      attr_reader :scope_path, :scope_view, :scope_first, :scope_last, :scope_callback_lines

      def initialize(scope_path, scope_view, scope_first, scope_last, scope_callback_lines)
        @scope_path = scope_path
        @scope_view = scope_view
        @scope_first = scope_first
        @scope_last = scope_last
        @scope_callback_lines = scope_callback_lines
      end
    end

    # A method, or a callback's block, as a list of tokens. body_text is its
    # source without comments and body_code the same with its literals blank,
    # character for character; token_ats[i] is where token_words[i] starts in
    # both. A "\n" token is one that ends a statement. body_scope is the
    # index of its PermitScope, for `super`.
    class PermitBody
      # Longest first.
      OPERATORS = %w[||= &&= === <<= ** && || == =~ => != &. :: -> >= <= << += -= *= /=].freeze
      # A line ending in one of these goes on.
      OPEN_ENDS = [",", "(", "[", "&&", "||", "and", "or", "not", "=", "||=", "&&=", "+=", "-=", "+", "-", "*", ".",
                   "&.", "::", "?", ":", "=>", "==", "!=", "<<", "\\"].freeze
      # So does one whose next line starts with one of these.
      OPEN_STARTS = [".", "&.", "&&", "||", "?", ":"].freeze

      attr_reader :body_name, :body_path, :body_line, :body_scope, :body_text, :body_code, :token_words, :token_ats

      def initialize(body_name, body_path, body_scope, view, first, last)
        @body_name = body_name
        @body_path = body_path
        @body_line = first
        @body_scope = body_scope
        @body_text = +""
        @body_code = +""
        i = first - 1
        while i < last && i < view.lines.size
          code = view.codes[i].to_s
          text = view.lines[i].to_s
          @body_code << code
          # A line whose two forms differ in length has no text to rely on.
          @body_text << (text.size == code.size ? text : code)
          i += 1
        end
        @token_words = Array.new(0) { "" }
        @token_ats = Array.new(0) { 0 }
        read_tokens(@body_code.chars)
      end

      # The line of the file the character at offset `at` is on.
      def line_at(at)
        @body_line + @body_text[0, at].to_s.count("\n")
      end

      # Token i, "" before the first and after the last.
      def word(i)
        i < 0 || i >= @token_words.size ? "" : @token_words[i].to_s
      end

      # Whether nothing stands between tokens i and i + 1.
      def joined?(i)
        i >= 0 && i + 1 < @token_words.size && @token_ats[i] + @token_words[i].to_s.size == @token_ats[i + 1]
      end

      # The index of the token closing the bracket token i opens, -1 for none.
      def closing(i)
        depth = 0
        k = i
        while k < @token_words.size
          w = word(k)
          depth += 1 if w == "(" || w == "[" || w == "{"
          depth -= 1 if w == ")" || w == "]" || w == "}"
          return k if depth.zero?

          k += 1
        end
        -1
      end

      private

      def add_token(text, at)
        @token_words << text
        @token_ats << at
        nil
      end

      def read_tokens(chars)
        brackets = Array.new(0) { "" }
        i = 0
        while i < chars.size
          ch = chars[i].to_s
          if ch == "\n"
            inside = !brackets.empty? && brackets.last != "{"
            add_token(ch, i) unless inside || OPEN_ENDS.include?(word(@token_words.size - 1)) || goes_on?(chars, i + 1)
            i += 1
          elsif ch == " " || ch == "\t" || ch == "\r"
            i += 1
          else
            text = token_at(chars, i)
            brackets << text if text == "(" || text == "[" || text == "{"
            brackets.pop if text == ")" || text == "]" || text == "}"
            add_token(text, i)
            i += text.size
          end
        end
        nil
      end

      # Whether the next line with code starts with an operator that carries
      # the statement on.
      def goes_on?(chars, from)
        i = from
        i += 1 while i < chars.size && " \t\r\n".include?(chars[i].to_s)
        i < chars.size && OPEN_STARTS.include?(token_at(chars, i))
      end

      # The token at chars[i]: a name with its ?, ! or @, a %-literal's
      # opening letter, an operator or a single character.
      def token_at(chars, i)
        ch = chars[i].to_s
        out = +""
        k = i
        while chars[k] == "@" || (k == i && ch == "$")
          out << chars[k].to_s
          k += 1
        end
        while k < chars.size && SourceText.word_char?(chars[k].to_s)
          out << chars[k].to_s
          k += 1
        end
        if out != ""
          mark = chars[k].to_s
          out << mark if (mark == "?" || mark == "!") && chars[k + 1] != "="
          return out
        end
        return "%#{chars[i + 1]}" if ch == "%" && SourceText.word_char?(chars[i + 1].to_s) && chars[i + 2] != " "

        three = "#{ch}#{chars[i + 1]}#{chars[i + 2]}"
        OPERATORS.each { |op| return op if three.start_with?(op) }
        ch
      end
    end

    # One pass over a PermitBody: the permits it writes (walk_sets) and the
    # names it calls on itself (walk_calls, "super" included), in order.
    # Raises ArgumentError for a permit gen cannot read.
    class PermitWalk
      # What an `if` stands after when it opens a block, rather than
      # following a statement as its modifier (`return if x` is one).
      STARTS = ["", "\n", ";", "=", "(", "[", "{", "|", ",", "&&", "||", "!", "?", ":", "=>", "->", "||=", "+=", "<<",
                "then", "else", "do", "and", "or", "not", "begin", "ensure", "elsif", "when", "in"].freeze
      CONDITIONS = %w[if unless while until case for].freeze
      ASSIGNS = ["=", "||=", "&&=", "+=", "-=", "*=", "/=", "<<="].freeze
      KEYWORDS = %w[if unless while until case for then else elsif when in do end begin rescue ensure return and or not
                    def class module nil true false self next break redo retry yield defined? params].freeze
      # Methods that take some of the permitted names away again.
      DROPS = %w[except slice reject select filter].freeze
      TAKES = "gen reads literal Symbols, key: [] and key: [...]".freeze

      attr_reader :walk_sets, :walk_calls

      def initialize(body)
        @body = body
        @walk_sets = PermitScan.no_sets
        @walk_calls = Array.new(0) { "" }
        @locals = Array.new(0) { "" }
        # The open blocks, innermost last: the keyword, the bracket depth it
        # stands at, whether its condition is still being read, and whether
        # a `rescue` has begun in it. The first is the method itself.
        @block_words = ["def"]
        @block_depths = [0]
        @block_headers = [false]
        @block_rescues = [false]
        @depth = 0
        # Where a `params.require` without its permit stands. Refused last: a
        # `fields.permit` on its value says more.
        @lone_require = -1
        # The bracket depths of the &&, || and ? the walk is behind.
        @marks = Array.new(0) { 0 }
        i = after_signature
        @first = i
        while i < @body.token_words.size
          i = step(i)
        end
        return if @lone_require < 0

        refuse(@lone_require, "gen reads require only as params.require(:key).permit(...), with a literal Symbol")
      end

      private

      # The index of the first token of the body, its parameters noted as
      # locals. A callback's block has no `def`.
      def after_signature
        i = 0
        i += 1 if %w[private protected public].include?(@body.word(0))
        return 0 unless @body.word(i) == "def"

        i += 2
        stop = i
        if @body.word(i) == "("
          stop = @body.closing(i) + 1
        else
          stop += 1 until ["", "\n", ";", "="].include?(@body.word(stop))
        end
        while i < stop
          @locals << @body.word(i) if name?(@body.word(i))
          i += 1
        end
        stop
      end

      # Reads token i; the index to go on from.
      def step(i)
        word = @body.word(i)
        before = i == @first ? "" : @body.word(i - 1)
        dotted = before == "." || before == "&."
        if dotted
          case word
          when "permit", "permit!" then read_permit(i)
          when "expect" then read_expect(i)
          when "require" then check_require(i)
          else add_call(word) if @body.word(i - 2) == "self" && name?(word)
          end
          return i + 1
        end
        # A Symbol's name.
        return i + 1 if before == ":" && @body.joined?(i - 1)

        track(i, word, before)
        return i + 1 unless name?(word) && !KEYWORDS.include?(word) && before != "def"

        after = @body.word(i + 1)
        if after == ":" && @body.joined?(i)
          # `post_params:` alone passes the method's value; `a: 1` is a label.
          add_call(word) if [",", ")", "}", "\n", ""].include?(@body.word(i + 2))
        elsif assigned?(i)
          @locals << word
        elsif !@locals.include?(word) || (after == "(" && @body.joined?(i))
          add_call(word)
        end
        i + 1
      end

      # Whether the name at i is the target of an assignment, alone or in
      # `a, b = ...`.
      def assigned?(i)
        return true if ASSIGNS.include?(@body.word(i + 1))
        return false unless ["", "\n", ";", ","].include?(i == @first ? "" : @body.word(i - 1))
        return false unless @depth == @block_depths.last

        k = i + 1
        k += 2 while @body.word(k) == "," && name?(@body.word(k + 1))
        @body.word(k) == "=" && k > i + 1
      end

      def name?(word)
        first = word[0, 1].to_s
        (first >= "a" && first <= "z") || first == "_"
      end

      def add_call(word)
        @walk_calls << word unless @walk_calls.include?(word)
        nil
      end

      # Follows brackets, blocks and conditions past token i.
      def track(i, word, before)
        # `end: 5` is a label.
        return nil if name?(word) && label?(i)

        case word
        when "(", "[", "{"
          @depth += 1
          block_params(i + 1) if word == "{"
        when ")", "]", "}"
          @depth -= 1
          @marks.pop while !@marks.empty? && @marks.last > @depth
        when "&&", "||", "&&=", "and", "or", "?"
          @marks << @depth
        when ","
          clear_marks
        when "\n", ";"
          clear_marks
          @block_headers[@block_headers.size - 1] = false if @depth <= @block_depths.last
        when "then"
          @block_headers[@block_headers.size - 1] = false
        when "do"
          if @block_headers.last && @block_words.last != "if" && @block_words.last != "unless"
            @block_headers[@block_headers.size - 1] = false
          else
            open_block(word, false)
          end
          block_params(i + 1)
        when "begin"
          open_block(word, false)
        when "end"
          close_block
        when "rescue"
          @block_rescues[@block_rescues.size - 1] = true if before == "\n" || before == ";"
        when "ensure"
          @block_rescues[@block_rescues.size - 1] = false
        else
          open_block(word, true) if CONDITIONS.include?(word) && STARTS.include?(before)
        end
        nil
      end

      def label?(i) = @body.word(i + 1) == ":" && @body.joined?(i)

      def clear_marks
        @marks.pop while !@marks.empty? && @marks.last >= @depth
        nil
      end

      def open_block(word, header)
        @block_words << word
        @block_depths << @depth
        @block_headers << header
        @block_rescues << false
        nil
      end

      def close_block
        return nil if @block_words.size == 1

        @block_words.pop
        @block_depths.pop
        @block_headers.pop
        @block_rescues.pop
        nil
      end

      # Notes the `|a, b|` at token i as locals.
      def block_params(i)
        return nil unless @body.word(i) == "|"

        k = i + 1
        until ["", "|"].include?(@body.word(k))
          @locals << @body.word(k) if name?(@body.word(k))
          k += 1
        end
        nil
      end

      # Whether what stands at the walk's place runs only when a condition
      # holds: a branch, the right of an && or a ?, a rescue.
      def conditional?
        return true unless @marks.empty?

        k = 0
        while k < @block_words.size
          return true if @block_rescues[k]
          return true if CONDITIONS.include?(@block_words[k]) && !@block_headers[k]

          k += 1
        end
        false
      end

      # Whether an `if` or another modifier follows in the statement after
      # token i.
      def modifier_after?(i)
        depth = 0
        k = i + 1
        while k < @body.token_words.size
          word = @body.word(k)
          before = @body.word(k - 1)
          depth += 1 if word == "(" || word == "[" || word == "{"
          depth -= 1 if word == ")" || word == "]" || word == "}"
          return false if word == "\n" || word == ";"

          if depth <= 0 && before != "." && before != "&." && before != ":" && !label?(k)
            return false if word == "do" || word == "then" || word == "end"
            return true if %w[if unless while until].include?(word) && !STARTS.include?(before)
          end
          k += 1
        end
        false
      end

      def refuse(at, why)
        msg = "#{@body.body_path}:#{@body.line_at(at)}: #{why}"
        raise ArgumentError, msg
      end

      # Whether token i is `params` itself, not `other.params` or `:params`.
      def params_at?(i)
        return false unless @body.word(i) == "params"

        before = @body.word(i - 1)
        before != "." && before != "&." && before != "::" && !(before == ":" && @body.joined?(i - 1))
      end

      # Whether token i starts `(:key).permit`.
      def key_then_permit?(i)
        @body.word(i) == "(" && @body.word(i + 1) == ":" && name?(@body.word(i + 2)) && @body.word(i + 3) == ")" &&
          @body.word(i + 4) == "." && @body.word(i + 5).start_with?("permit")
      end

      # Notes a `params.require` at token i that does not go on as
      # `(:key).permit`; a require of another object is not the request's.
      def check_require(i)
        return nil if !params_at?(i - 2) || @lone_require >= 0
        return nil if @body.word(i - 1) == "." && key_then_permit?(i + 1)

        @lone_require = @body.token_ats[i]
        nil
      end

      def read_permit(i)
        at = @body.token_ats[i]
        if @body.word(i) == "permit!"
          refuse(at, "permit! takes whatever is sent; name the attributes: params.require(:key).permit(:name)")
        end
        key = ""
        start = i - 2
        # params . require ( : key ) . permit
        if @body.word(i - 6) == "require" && key_then_permit?(i - 5) && @body.word(i - 7) == "."
          key = @body.word(i - 3)
          start = i - 8
        end
        unless @body.word(i - 1) == "." && params_at?(start)
          refuse(at, "gen reads permit only as params.require(:key).permit(...) or params.permit(...), and this one " \
                     "is called on something else")
        end
        close = list_end(i, "permit(:name, ...)")
        from = @body.token_ats[i + 1] + 1
        add_set(key, read_names("permit", from, @body.token_ats[close]), start, close)
      end

      def read_expect(i)
        at = @body.token_ats[i]
        only = "gen reads expect only as params.expect(key: [...])"
        unless @body.word(i - 1) == "." && params_at?(i - 2)
          refuse(at, "#{only}, and this one is called on something else")
        end
        close = list_end(i, "expect(key: [...])")
        # A bare Symbol reads one String, and Params refuses two keys.
        parts = split(@body.token_ats[i + 1] + 1, @body.token_ats[close])
        refuse(at, "#{only}, with one key") if parts.size != 1 || parts[0].to_s.start_with?(":")
        fields = read_names("expect", @body.token_ats[i + 1] + 1, @body.token_ats[close])
        # `expect(tags: [])` answers the list under its own name.
        if fields[0].shape == :list
          add_set("", fields, i - 2, close)
        else
          add_set(fields[0].name, fields[0].children, i - 2, close)
        end
      end

      # The token closing the argument list of the call at token i.
      def list_end(i, form)
        close = @body.word(i + 1) == "(" && @body.joined?(i) ? @body.closing(i + 1) : -1
        refuse(@body.token_ats[i], "gen reads #{@body.word(i)} with its names in parentheses: #{form}") if close < 0
        close
      end

      # The set whose expression runs from token `start` to `close`.
      def add_set(key, fields, start, close)
        at = @body.token_ats[start]
        drop = @body.word(close + 2)
        if (@body.word(close + 1) == "." || @body.word(close + 1) == "&.") && DROPS.include?(drop)
          refuse(@body.token_ats[close + 2], "#{drop} after permit drops some of the names gen would list; permit " \
                                             "only what the action takes")
        end
        if conditional? || modifier_after?(close)
          refuse(at, "this permit runs only on a condition; gen cannot tell what the action takes")
        end
        @walk_sets << PermitSet.new(key, fields, @body.body_path, @body.line_at(at))
        nil
      end

      # The arguments between the offsets `from` and `to`.
      def split(from, to)
        return Array.new(0) { "" } if @body.body_code[from, to - from].to_s.strip == ""

        ModelScan.call_parts(@body.body_text[from, to - from].to_s, "", @body.body_code[from, to - from].to_s)
      end

      # The fields a list of names between two offsets permits.
      def read_names(macro, from, to)
        fields = PermitScan.no_fields
        at = from
        split(from, to).each do |part|
          # Only blanks, commas and comments stand between two parts.
          at = @body.body_text.index(part, at).to_i
          add_field(macro, fields, read_field(macro, part, at), at)
          at += part.size
        end
        fields
      end

      def add_field(macro, fields, field, at)
        fields.each do |f|
          next unless f.name == field.name
          return nil if f.shape == field.shape && f.shape != :nested

          refuse(at, "#{macro} names #{f.name} twice, in two shapes")
        end
        fields << field
        nil
      end

      def read_field(macro, part, at)
        if part.start_with?(":")
          name = SourceText.word_at(part, 1)
          return PermitField.new(name, :scalar, PermitScan.no_fields) if name?(name) && part.size == name.size + 1
        end
        name = SourceText.word_at(part, 0)
        key = name?(name) && part[name.size, 1] == ":" && part[name.size + 1, 1] != ":"
        unless key
          refuse(at, "#{macro} is given #{PermitScan.kind_of_argument(part)} (#{one_line(part)}); #{TAKES}")
        end
        value = part[name.size + 1, part.size - name.size - 1].to_s
        open = at + part.size - value.lstrip.size
        value = value.strip
        code = @body.body_code[open, value.size].to_s
        unless code.start_with?("[") && SourceText.matching_close(code, "[", "]") == code.size - 1
          refuse(open, "#{macro} is given #{PermitScan.kind_of_argument(value)} (#{one_line(value)}); #{TAKES}")
        end
        refuse_records(macro, open + 1, open + code.size - 1)
        children = read_names(macro, open + 1, open + code.size - 1)
        PermitField.new(name, children.empty? ? :list : :nested, children)
      end

      # `[[:title]]`, Rails' list of records: Params.nested_array_filter!
      # raises for it, so an action with one never runs to its end.
      def refuse_records(macro, from, to)
        at = from
        split(from, to).each do |part|
          at = @body.body_text.index(part, at).to_i
          if part.start_with?("[")
            refuse(at, "#{macro} is given an Array among the names (#{one_line(part)}), which Params refuses at run " \
                       "time; write key: [:name] for nested records too")
          end
          at += part.size
        end
        nil
      end

      def one_line(text) = text.split.join(" ")
    end

    # Reads the strong parameters of a controller's action from its source
    # (no parsing, docs/design.md D190). It never guesses: a permit it cannot
    # read, one a condition may skip, or a second, different one is an
    # ArgumentError with its file and line, since a wrong list would hide an
    # attribute or offer one the application drops.
    module PermitScan
      CALLBACKS = %w[before_action after_action].freeze
      SKIPS = %w[skip_before_action skip_after_action].freeze
      SYMBOL = /\A:([A-Za-z_]\w*[?!]?)\z/
      ONLY_ITSELF = "gen reads one in the action or in a method it calls itself".freeze

      # An empty list of fields (a new Array each call), and of the others
      # below: the one place that spells the element type out for the compiler.
      def self.no_fields
        Array.new(0) { PermitField.new("", :scalar, []) }
      end

      def self.no_sets
        Array.new(0) { PermitSet.new("", PermitScan.no_fields, "", 0) }
      end

      def self.no_scopes
        Array.new(0) { PermitScope.new("", SourceView.of("", ""), 0, 0, Array.new(0) { 0 }) }
      end

      def self.no_bodies
        Array.new(0) { PermitBody.new("", "", 0, SourceView.of("", ""), 1, 0) }
      end

      # The PermitSet of `action` of the controller class_name (its full
      # name), from the results of ControllerScan.scan_dir and
      # ConcernScan.scan_dir. The permit stands in the action's body or in a
      # method it calls: its class's, a concern's or a parent's. No permit
      # gives a set without fields.
      def self.read(controllers, concerns, class_name, action)
        scopes = scopes_of(controllers, concerns, class_name)
        body = action_body(scopes, class_name, action)
        who = "#{action} of #{class_name}"
        sets = no_sets
        reached = Array.new(0) { "" }
        visit(scopes, body, sets, reached)
        found = PermitSet.new("", no_fields, body.body_path, body.body_line)
        sets.each_with_index do |set, k|
          if k > 0
            refuse_other(who, found, set)
          elsif reached[k].to_s.include?(" and ")
            msg = "#{set.path}:#{set.line}: #{who} reaches this permit through #{reached[k]}; #{ONLY_ITSELF}"
            raise ArgumentError, msg
          else
            found = set
          end
        end
        check_callbacks(scopes, action, who, found, sets.empty?)
        found
      end

      # The names the action's own body reads as `params[:name]`, in order,
      # each once, and "page" for `params.page_number`. segments are the names
      # the route's own path gives (`id`, `article_id`), left out: the source
      # alone does not tell them from a query's.
      def self.query_names(controllers, concerns, class_name, action, segments = Array.new(0) { "" })
        body = action_body(scopes_of(controllers, concerns, class_name), class_name, action)
        names = Array.new(0) { "" }
        i = 0
        while i < body.token_words.size
          name = query_name_at(body, i)
          names << name unless name == "" || names.include?(name) || segments.include?(name)
          i += 1
        end
        names
      end

      # The name the `params` at token i reads, "" for none.
      def self.query_name_at(body, i)
        before = body.word(i - 1)
        return "" if body.word(i) != "params" || before == "." || before == "&."
        return "" if before == ":" && body.joined?(i - 1)
        return "page" if body.word(i + 1) == "." && body.word(i + 2) == "page_number"
        return "" unless body.word(i + 1) == "[" && body.word(i + 2) == ":" && body.word(i + 4) == "]"

        body.word(i + 5) == "=" ? "" : body.word(i + 3)
      end

      # What an argument gen does not read is, in words.
      def self.kind_of_argument(text)
        first = text[0, 1].to_s
        code = SourceText.blank_quoted(text)
        return "a splat" if first == "*"
        return "a String" if first == "\"" || first == "'"
        return "a Hash in braces" if first == "{"
        return "a conditional" if code.include?(" ? ") || code.include?(" if ") || code.include?(" unless ")
        return "a => pair" if code.include?("=>")
        return "a constant" if first >= "A" && first <= "Z"
        return "a variable or a call" if SourceText.word_char?(first) || first == "@"

        "another expression"
      end

      # Raises unless `set` permits what `found` does.
      def self.refuse_other(who, found, set)
        return nil if signature(found) == signature(set)

        msg = "#{set.path}:#{set.line}: #{who} has another permit at #{found.path}:#{found.line}, and the two " \
              "differ; gen reads one list an action"
        raise ArgumentError, msg
      end

      def self.signature(set) = "#{set.key}(#{field_signature(set.fields)})"

      def self.field_signature(fields)
        words = Array.new(0) { "" }
        fields.each { |f| words << "#{f.name}:#{f.shape}(#{field_signature(f.children)})" }
        words.sort.join(",")
      end

      # The permits `body` and the methods it calls hold, the nearest first,
      # into sets; reached receives the names between `body` and each
      # ("post_params", "build and post_params").
      def self.visit(scopes, body, sets, reached)
        bodies = no_bodies
        bodies << body
        paths = [""]
        i = 0
        while i < bodies.size
          current = bodies[i]
          walk = PermitWalk.new(current)
          walk.walk_sets.each do |set|
            sets << set
            reached << paths[i].to_s
          end
          walk.walk_calls.each do |name|
            wanted = name == "super" ? current.body_name : name
            called = find_method(scopes, name == "super" ? current.body_scope + 1 : 0, wanted)
            refuse_unseen(current, name) if called.nil?
            next if called.nil? || known?(bodies, called)

            bodies << called
            paths << (paths[i] == "" ? called.body_name : "#{paths[i]} and #{called.body_name}")
          end
          i += 1
        end
        nil
      end

      # Raises for a call named as strong parameters are (`post_params`) with
      # no def in what gen reads (an alias, a module of lib/): the action
      # would seem to permit nothing.
      def self.refuse_unseen(body, name)
        return nil unless name.end_with?("_params")

        msg = "#{body.body_path}:#{body.body_line}: #{body.body_name} calls #{name}, and gen finds no def #{name} " \
              "in the controller, its parents or its concerns"
        raise ArgumentError, msg
      end

      def self.known?(bodies, body)
        bodies.each { |b| return true if b.body_path == body.body_path && b.body_line == body.body_line }
        false
      end

      # Raises for a permit in a callback that runs for the action, unless the
      # action permits the same: its names would be missing from the set.
      def self.check_callbacks(scopes, action, who, found, empty)
        callback_bodies(scopes, action).each do |body|
          sets = no_sets
          visit(scopes, body, sets, Array.new(0) { "" })
          sets.each do |set|
            if empty
              msg = "#{set.path}:#{set.line}: #{who} reads this permit in a callback; #{ONLY_ITSELF}"
              raise ArgumentError, msg
            end
            refuse_other(who, found, set)
          end
        end
        nil
      end

      # The methods and blocks of the callbacks that run for `action`.
      def self.callback_bodies(scopes, action)
        bodies = no_bodies
        skipped = Array.new(0) { "" }
        scopes.each do |scope|
          scope.scope_callback_lines.each do |n|
            parts = declared_parts(scope.scope_view, n, SKIPS)
            next unless !parts.empty? && runs_for?(parts, action, false)

            callback_symbols(parts).each { |name| skipped << name }
          end
        end
        scopes.each_with_index do |scope, k|
          scope.scope_callback_lines.each do |n|
            parts = declared_parts(scope.scope_view, n, CALLBACKS)
            next if parts.empty? || !runs_for?(parts, action, true)

            names = callback_symbols(parts)
            if names.empty?
              last = block_end(scope.scope_view, n)
              bodies << PermitBody.new("", scope.scope_path, k, scope.scope_view, n, last)
            end
            names.each do |name|
              body = skipped.include?(name) ? nil : find_method(scopes, 0, name)
              bodies << body unless body.nil?
            end
          end
        end
        bodies
      end

      # The arguments of the declaration on line n when it calls one of
      # `macros`, [] otherwise.
      def self.declared_parts(view, n, macros)
        macro = Unread.macro_at(view.codes[n - 1].to_s.strip, macros)
        macro = block_macro(view.codes[n - 1].to_s.strip, macros) if macro == ""
        return Array.new(0) { "" } if macro == ""

        last = view.statement_end(n - 1)
        ModelScan.call_parts(view.text_of(n - 1, last), macro, view.code_of(n - 1, last))
      end

      # The macro `code` gives a block and nothing else (`before_action { }`),
      # which Unread.macro_at does not count as a call.
      def self.block_macro(code, macros)
        name = SourceText.word_at(code, 0)
        rest = code[name.size, code.size - name.size].to_s.strip
        macros.include?(name) && (rest.start_with?("{") || SourceText.word_at(rest, 0) == "do") ? name : ""
      end

      def self.callback_symbols(parts)
        names = Array.new(0) { "" }
        parts.each do |part|
          m = part.match(SYMBOL)
          names << m[1].to_s if m
        end
        names
      end

      # Whether a declaration's only: and except: take the action;
      # `unread` when one of them is not written out.
      def self.runs_for?(parts, action, unread)
        parts.each do |part|
          only = part.start_with?("only:")
          next unless only || part.start_with?("except:")

          size = only ? 5 : 7
          names = option_names(part[size, part.size - size].to_s.strip)
          return unread if names.empty?
          return false if names.include?(action) != only
        end
        true
      end

      # The names of `:a`, `[:a, :b]` or `%i[a b]`, [] for anything else.
      def self.option_names(value)
        list = value
        if value.end_with?("]") && value.start_with?("%i[")
          return value[3, value.size - 4].to_s.split
        elsif value.end_with?("]") && value.start_with?("[")
          list = value[1, value.size - 2].to_s
        end
        names = Array.new(0) { "" }
        ModelScan.call_parts(list, "").each do |part|
          m = part.match(SYMBOL)
          return Array.new(0) { "" } if m.nil?

          names << m[1].to_s
        end
        names
      end

      # The body of `action`; ArgumentError when nothing defines it.
      def self.action_body(scopes, class_name, action)
        body = find_method(scopes, 0, action)
        return body unless body.nil?

        msg = "#{scopes[0].scope_path}:#{scopes[0].scope_first}: no def #{action} in #{class_name}, its parents " \
              "or its concerns"
        raise ArgumentError, msg
      end

      # Where a call on the controller looks for a method, in Ruby's order:
      # the class, its concerns (the last include first), then the same of
      # each scanned parent.
      def self.scopes_of(controllers, concerns, class_name)
        current = ConcernScan.controller_named(controllers, class_name)
        if current.nil?
          msg = "app/controllers: no controller #{class_name}"
          raise ArgumentError, msg
        end
        scopes = no_scopes
        seen = Array.new(0) { "" }
        until current.nil? || seen.include?(current.class_name)
          seen << current.class_name
          scopes << class_scope(current)
          ConcernScan.own_concerns(current, controllers, concerns).reverse.each { |c| scopes << concern_scope(c) }
          current = ConcernScan.controller_named(controllers, current.superclass_name)
        end
        scopes
      end

      def self.class_scope(info)
        path = ControllerScan.app_path(info.file)
        view = SourceView.of(path, File.read(info.file))
        wanted = info.class_name.split("::").last.to_s
        first = 0
        last = 0
        Unread.class_spans(view).each do |span|
          next unless span.span_name.split("::").last.to_s == wanted

          if first > 0
            msg = "#{path}:#{span.span_first}: #{wanted} is opened twice here (also on line #{first}); write one class"
            raise ArgumentError, msg
          end
          first = span.span_first
          last = span.span_last
        end
        if first.zero?
          msg = "#{path}:1: gen reads the permits of a controller only when no other class encloses it"
          raise ArgumentError, msg
        end
        scope = PermitScope.new(path, view, first, last, Array.new(0) { 0 })
        member_lines(scope).each { |n| scope.scope_callback_lines << n }
        scope
      end

      def self.concern_scope(info)
        path = ControllerScan.app_path(info.concern_file)
        view = SourceView.of(path, File.read(info.concern_file))
        first = info.concern_line
        last = ConcernScan.skip_block(view.codes, first, SourceText.indent_of(view.codes[first - 1].to_s))
        PermitScope.new(path, view, first, last, info.included_line_numbers)
      end

      # The lines (1-based) of a class or concern outside the classes, the
      # modules and the `class_methods` block in it, whose methods are not the
      # controller's.
      def self.member_lines(scope)
        lines = Array.new(0) { 0 }
        codes = scope.scope_view.codes
        i = scope.scope_first
        while i < scope.scope_last && i < codes.size
          code = codes[i].to_s
          line = code.strip
          i += 1
          nested = SourceText.opens_block?(line) && !SourceText.one_line_block?(line)
          if nested || code.match?(ConcernScan::CLASS_METHODS_OPEN)
            i = ConcernScan.skip_block(codes, i, SourceText.indent_of(code))
          else
            lines << i
          end
        end
        lines
      end

      # The method a call of `name` reaches in scopes[from..], nil when none
      # of them defines it (one of the framework's, or of a plain module).
      def self.find_method(scopes, from, name)
        k = from
        while k < scopes.size
          at = 0
          scope = scopes[k]
          codes = scope.scope_view.codes
          member_lines(scope).each do |n|
            next unless codes[n - 1].to_s.include?("def ")

            m = codes[n - 1].to_s.strip.sub(ControllerScan::VISIBILITY, "").match(ControllerScan::DEF_NAME)
            next if m.nil? || m[1].to_s != name

            if at > 0
              msg = "#{scope.scope_path}:#{n}: #{name} is defined twice here (also on line #{at}); gen cannot " \
                    "tell which one runs"
              raise ArgumentError, msg
            end
            at = n
          end
          if at > 0
            last = method_end(scope.scope_view, at)
            return PermitBody.new(name, scope.scope_path, k, scope.scope_view, at, last)
          end

          k += 1
        end
        nil
      end

      # The last line of the method on line n.
      def self.method_end(view, n)
        indent = SourceText.indent_of(view.codes[n - 1].to_s)
        return ConcernScan.skip_block(view.codes, n, indent) unless ControllerScan.one_line_def?(view.codes, n)

        # An endless def goes on over the lines indented below it.
        i = view.statement_end(n - 1) + 1
        last = i
        while i < view.codes.size
          code = view.codes[i].to_s
          i += 1
          next if code.strip == ""
          break unless SourceText.indent_of(code) > indent || code.strip.start_with?(".")

          last = i
        end
        last
      end

      # The last line of the block a callback on line n is given.
      def self.block_end(view, n)
        code = view.codes[n - 1].to_s
        if code.match?(/\bdo\s*(?:\|[^|]*\|)?\s*\z/)
          return ConcernScan.skip_block(view.codes, n, SourceText.indent_of(code))
        end

        depth = 0
        i = n - 1
        while i < view.codes.size
          view.codes[i].to_s.each_char do |ch|
            depth += 1 if ch == "{"
            depth -= 1 if ch == "}"
          end
          i += 1
          break if depth <= 0
        end
        i
      end
    end
  end
end
