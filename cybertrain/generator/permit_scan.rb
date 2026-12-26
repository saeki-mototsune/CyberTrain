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
    class PermitScope
      attr_reader :scope_path, :scope_view, :scope_first, :scope_last

      def initialize(scope_path, scope_view, scope_first, scope_last)
        @scope_path = scope_path
        @scope_view = scope_view
        @scope_first = scope_first
        @scope_last = scope_last
      end
    end

    # A method, a callback's closure among them (ClosureLift), as a list of
    # tokens. body_text is its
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
        @body_line = view.origin_of(first)
        @body_first = first
        @body_view = view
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
        read_tokens(@body_code.chars, @body_text.chars)
      end

      # The line of the file the character at offset `at` is on.
      def line_at(at)
        @body_view.origin_of(@body_first + @body_text[0, at].to_s.count("\n"))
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

      # The index of the token opening the bracket token i closes, -1 for none.
      def opening(i)
        depth = 0
        k = i
        while k >= 0
          w = word(k)
          depth += 1 if w == ")" || w == "]" || w == "}"
          depth -= 1 if w == "(" || w == "[" || w == "{"
          return k if depth.zero?

          k -= 1
        end
        -1
      end

      private

      def add_token(text, at)
        @token_words << text
        @token_ats << at
        nil
      end

      def read_tokens(chars, texts)
        brackets = Array.new(0) { "" }
        i = 0
        while i < chars.size
          ch = chars[i].to_s
          if ch == "\n"
            inside = !brackets.empty? && brackets.last != "{"
            add_token(ch, i) unless inside || OPEN_ENDS.include?(word(@token_words.size - 1)) || goes_on?(chars, i + 1)
            i += 1
          elsif ch == "?" && character?(chars, texts, i)
            # `?a`, `?'`: a String, whose character is not code.
            add_token("\"", i)
            i += 2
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

      # Whether the `?` at i starts a character literal, not a ternary.
      def character?(chars, texts, i)
        return true if chars[i + 1] == " " && texts[i + 1] != " "

        before = word(@token_words.size - 1)
        operand = before == ")" || before == "]" || before == "}" || before == "\"" || before == "'" ||
                  before.start_with?("@") || SourceText.word_char?(before[0, 1].to_s)
        !operand && SourceText.word_char?(chars[i + 1].to_s) && !SourceText.word_char?(chars[i + 2].to_s)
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

    # The methods an action can reach, each walked once (PermitWalk), and
    # what the walks learn that outlives a method: the instance variables
    # holding a permit's value. kept_ivars hold the permitted names
    # themselves; loose_ivars something made from them.
    class PermitReach
      ALIAS = /\A\s*alias\s+:?([a-z_]\w*[?!]?)\s+:?([a-z_]\w*[?!]?)/
      ALIAS_METHOD = /\A\s*alias_method\b/
      ALIAS_NAMES = /\Aalias_method\s*\(?\s*:?["']?([a-z_]\w*[?!]?)["']?\s*,\s*:?["']?([a-z_]\w*[?!]?)/

      # nested_names are the keys a permit gives a nested level.
      attr_reader :reach_scopes, :kept_ivars, :loose_ivars, :nested_names

      def initialize(scopes)
        @reach_scopes = scopes
        @kept_ivars = Array.new(0) { "" }
        @loose_ivars = Array.new(0) { "" }
        @nested_names = Array.new(0) { "" }
        @walk_keys = Array.new(0) { "" }
        @walks = PermitScan.no_walks
        @active = Array.new(0) { "" }
        @alias_names = Array.new(0) { "" }
        @alias_targets = Array.new(0) { "" }
        read_aliases
      end

      # Forgets the walks, not the variables: one walked before another
      # method assigned a variable has not seen it.
      def forget_walks
        @walk_keys = Array.new(0) { "" }
        @walks = PermitScan.no_walks
        nil
      end

      def key_of(body, handed) = "#{body.body_path}:#{body.body_line}:#{body.body_name}:#{handed}"

      # The walk of body; handed says that a call passes it a permit's value.
      def walk_of(body, handed)
        key = key_of(body, handed)
        k = @walk_keys.index(key)
        return @walks[k] unless k.nil?

        @active << key
        walk = PermitWalk.new(body, self, handed)
        @active.pop
        @walk_keys << key
        @walks << walk
        walk
      end

      def note_nested(fields)
        fields.each do |f|
          next unless f.shape == :nested

          @nested_names << f.name unless @nested_names.include?(f.name)
          note_nested(f.children)
        end
        nil
      end

      # PermitWalk#walk_level of body, 0 while it is being walked (a method
      # that calls itself).
      def level_of(body, handed)
        @active.include?(key_of(body, handed)) ? 0 : walk_of(body, handed).walk_level
      end

      # The method an alias of `name` stands for, "" for none.
      def alias_target(name)
        k = @alias_names.index(name)
        k.nil? ? "" : @alias_targets[k].to_s
      end

      # PermitWalk#walk_level of the method a call of `name` on the
      # controller runs, 0 when gen sees none.
      def level_named(name)
        body = PermitScan.find_method(@reach_scopes, 0, name)
        body.nil? ? 0 : level_of(body, false)
      end

      private

      def read_aliases
        @reach_scopes.each do |scope|
          PermitScan.member_lines(scope).each do |n|
            code = scope.scope_view.codes[n - 1].to_s
            next unless code.include?("alias")

            m = code.match(ALIAS)
            if code.match?(ALIAS_METHOD)
              # The names may be Strings, which are blank in `codes`.
              last = scope.scope_view.statement_end(n - 1)
              m = scope.scope_view.text_of(n - 1, last).match(ALIAS_NAMES)
            end
            next if m.nil?

            @alias_names << m[1].to_s
            @alias_targets << m[2].to_s
          end
        end
        nil
      end
    end

    # One pass over a PermitBody: the permits it writes (walk_sets) and the
    # methods it calls on itself (walk_bodies, `super`'s included), in order.
    # Raises ArgumentError for a permit gen cannot read.
    #
    # It also follows a permit's value. The value may be passed on, assigned,
    # merged into or read by name; any other method on it is refused, since
    # it may take names away that the list still has. That holds for a local
    # or an instance variable it is assigned to and for a call of a method
    # that returns it ("kept"). What is only made from the value, as `post` in
    # `post = Post.new(post_params)`, is "loose": there only the methods that
    # take names away (DROPS) are refused.
    class PermitWalk
      # What an `if` stands after when it opens a block, rather than
      # following a statement as its modifier (`return if x` is one).
      STARTS = ["", "\n", ";", "=", "(", "[", "{", "|", ",", "&&", "||", "!", "?", ":", "=>", "->", "||=", "+=", "<<",
                "then", "else", "do", "and", "or", "not", "begin", "ensure", "elsif", "when", "in"].freeze
      # What stands before an expression that is its statement's value.
      DIRECT = ["", "\n", ";", "=", "||=", "&&=", "(", "&&", "||", "and", "or", "?", "|", "then", "else", "do", "begin",
                "return"].freeze
      # What stands before the value of a branch.
      BRANCHES = ["\n", ";", "then", "else", "begin"].freeze
      CONDITIONS = %w[if unless while until case for].freeze
      MODIFIERS = %w[if unless while until].freeze
      ASSIGNS = ["=", "||=", "&&=", "+=", "-=", "*=", "/=", "<<="].freeze
      KEYWORDS = %w[if unless while until case for then else elsif when in do end begin rescue ensure return and or not
                    def class module nil true false self next break redo retry yield defined? alias params].freeze
      # Methods that take some of the permitted names away again.
      DROPS = %w[except except! slice slice! extract! select select! filter filter! reject reject! delete delete_if
                 keep_if compact compact! compact_blank compact_blank! find_all partition shift clear].freeze
      # Methods that answer the permitted names again, with others perhaps.
      PASSES = %w[merge merge! update deep_merge deep_merge! reverse_merge reverse_merge! with_defaults to_h to_hash
                  to_unsafe_h dup clone freeze itself presence symbolize_keys stringify_keys deep_symbolize_keys
                  with_indifferent_access].freeze
      # Methods that only look at them.
      READS = %w[fetch dig values_at key? has_key? include? member? empty? any? present? blank? nil? is_a? size length
                 count keys values inspect to_s store].freeze
      # Those of them that answer what a key holds.
      KEY_READS = %w[fetch dig values_at].freeze
      SENDS = %w[send __send__ public_send method try].freeze
      # What may follow `params.nested(:key)` without reading a name gen lists.
      # Quoted: CLI::ToolBinary reads this file by lines, and takes the bare
      # word in a %w list for a require it cannot follow.
      NESTED_USES = ["permit", "permit!", "expect", "require", "upload", "uploads", "attachable", "attachables"].freeze
      TAKES = "gen reads literal names, key: :name, key: [] and key: [...]".freeze
      # What answers one level of the parameters by its key. Quoted for the
      # same reason.
      LEVELS = ["require", "required", "nested", "fetch"].freeze
      SENT = /\A:?["']?([a-z_]\w*[?!]?)/
      LITERAL = /\A(?::([A-Za-z_]\w*)|"([A-Za-z_]\w*)"|'([A-Za-z_]\w*)')\z/
      LABEL = /\A(?:([A-Za-z_]\w*)|"([A-Za-z_]\w*)"|'([A-Za-z_]\w*)'):(?!:)\s*/
      ROCKET = /\A(?::([A-Za-z_]\w*)|"([A-Za-z_]\w*)"|'([A-Za-z_]\w*)')\s*=>\s*/
      # The one key of an `expect` with a list of records, `post: [[...]]`.
      RECORDS = /\A[^\[]*\[\s*\[[^\[\]]*(?:\[[^\[\]]*\][^\[\]]*)*\][\s,]*\][\s,]*\z/
      WORDS = /\A%[iw]\[([^\[\]]*)\]\z/

      # walk_level is 2 when the method's value is a permit's, 1 when it only
      # comes to a permit, 0 otherwise. walk_loose is the line where it hands
      # `params` on whole, 0 for none.
      attr_reader :walk_sets, :walk_bodies, :walk_handed, :walk_level, :walk_loose

      def initialize(body, reach, handed)
        @body = body
        @reach = reach
        @handed = handed
        @walk_sets = PermitScan.no_sets
        # Whether the value `follow` came from is still the permitted names'.
        @followed_kept = false
        # Where each set stands, for a condition found after it.
        @set_ats = Array.new(0) { 0 }
        @walk_bodies = PermitScan.no_bodies
        @walk_handed = Array.new(0) { false }
        @walk_level = 0
        @walk_loose = 0
        @locals = Array.new(0) { "" }
        @kept_locals = Array.new(0) { "" }
        @loose_locals = Array.new(0) { "" }
        # The tokens that name a parameter of the method or of a block.
        @param_ats = Array.new(0) { 0 }
        @loose_params = Array.new(0) { 0 }
        @params_replaced = false
        # The open blocks, innermost last: the keyword, the bracket depth it
        # stands at, whether its condition is still being read, whether what
        # is in it may be skipped, whether a permit's value stands in it, and
        # how many sets, locals and targets there were at its start. The
        # first is the method itself.
        @block_words = ["def"]
        @block_depths = [0]
        @block_headers = [false]
        @block_skips = [false]
        @block_values = [false]
        @block_sets = [0]
        @block_locals = [0]
        @block_targets = [0]
        # The open brackets: the token, whether it holds a call's arguments,
        # an Array, a Hash or a block rather than grouping, and the counts.
        @open_ats = Array.new(0) { 0 }
        @open_calls = Array.new(0) { false }
        @open_sets = Array.new(0) { 0 }
        @open_locals = Array.new(0) { 0 }
        # Where a `params.require` without its permit stands. Refused last: a
        # `fields.permit` on its value says more.
        @lone_require = -1
        # The bracket depths of the &&, ||, ? and rescue the walk is behind,
        # those of the ? whose : is to come, and the last such :.
        @marks = Array.new(0) { 0 }
        @ternaries = Array.new(0) { 0 }
        @else_at = -1
        # The variables the open statements assign.
        @target_names = Array.new(0) { "" }
        @target_depths = Array.new(0) { 0 }
        @target_shared = Array.new(0) { false }
        @signature = true
        @first = 0
        i = read_signature
        while i < @body.token_words.size
          enter_body if i == @first
          i = step(i)
        end
        return if @lone_require < 0

        refuse(@lone_require, "gen reads require only as params.require(:key).permit(...), with a literal Symbol")
      end

      private

      # Notes the parameters; the index of the token after the method's name,
      # so that their defaults are walked too.
      def read_signature
        i = 0
        i += 1 if %w[private protected public].include?(@body.word(0))
        return 0 unless @body.word(i) == "def"

        i += 2
        stop = i
        if @body.word(i) == "("
          stop = @body.closing(i)
          note_params(i + 1, stop)
          stop += 1
        else
          stop += 1 until ["", "\n", ";"].include?(@body.word(stop)) || (stop == i && @body.word(stop) == "=")
          note_params(i, stop)
        end
        @first = stop
        i
      end

      def enter_body
        @signature = false
        @marks.clear
        @target_names.clear
        @target_depths.clear
        @target_shared.clear
        nil
      end

      # Notes the names of a parameter list in tokens from...to. A bracket
      # inside takes a list apart, or belongs to a default.
      def note_params(from, to)
        k = from
        while k < to
          word = @body.word(k)
          before = k == from ? "" : @body.word(k - 1)
          if word == "[" || word == "{" || (word == "(" && before != "" && before != "," && before != "(")
            close = @body.closing(k)
            k = close if close > k
          elsif name?(word) && ["", ",", "(", "*", "**", "&"].include?(before)
            @param_ats << k
          end
          k += 1
        end
        nil
      end

      # Reads token i; the index to go on from.
      def step(i)
        word = @body.word(i)
        before = before_of(i)
        return read_param(i, word) if @param_ats.include?(i)

        if before == "." || before == "&."
          own = @body.word(i - 2) == "self"
          case word
          when "permit", "permit!" then read_permit(i)
          when "expect" then read_expect(i)
          when "require", "required" then check_require(i)
          when "params" then note_whole_params(i) if own
          else read_call(i, word, i - 2) if own && name?(word)
          end
          return i + 1
        end
        # A Symbol's name.
        return i + 1 if symbol_name?(i)

        track(i, word, before)
        return read_ivar(i, word) if word.start_with?("@")

        note_whole_params(i) if word == "params"
        return i + 1 unless name?(word) && !KEYWORDS.include?(word) && before != "def"

        after = @body.word(i + 1)
        if label?(i)
          # `post_params:` alone passes the method's value; `a: 1` is a label.
          read_name(i, word) if [",", ")", "}", "\n", ""].include?(@body.word(i + 2))
        elsif assigned?(i)
          @locals << word
          add_target(i, word)
        elsif after == "(" && @body.joined?(i)
          read_call(i, word, i)
        else
          read_name(i, word)
        end
        i + 1
      end

      # The token before i in the body, "" at its start.
      def before_of(i) = i == @first ? "" : @body.word(i - 1)

      # Whether the `:` before token i makes it a Symbol, not the other side
      # of a `x ? y :z`.
      def symbol_name?(i) = i != @first && @body.word(i - 1) == ":" && @body.joined?(i - 1) && @else_at != i - 1

      def read_param(i, word)
        @locals << word
        @params_replaced = true if word == "params"
        @loose_locals << word if (@handed && @signature) || @loose_params.include?(i)
        add_target(i, word) if @body.word(i + 1) == "="
        i + 1
      end

      def read_ivar(i, word)
        if assigned?(i)
          add_target(i, word)
        elsif @reach.kept_ivars.include?(word)
          use_value(i, i, true)
        elsif @reach.loose_ivars.include?(word)
          use_value(i, i, false)
        end
        i + 1
      end

      # A name without arguments: a local, or a call.
      def read_name(i, word)
        if !@locals.include?(word)
          read_call(i, word, i)
        elsif @kept_locals.include?(word)
          use_value(i, i, true)
        elsif @loose_locals.include?(word)
          use_value(i, i, false)
        end
        nil
      end

      # A call on the controller itself: the method's name at token i, the
      # expression from token `start`.
      def read_call(i, word, start)
        return nil if refuse_indirect(i, word)

        scopes = @reach.reach_scopes
        above = word == "super"
        body = PermitScan.find_method(scopes, above ? @body.body_scope + 1 : 0, above ? @body.body_name : word)
        if body.nil?
          PermitScan.refuse_unseen(@body, word)
          return nil
        end
        stop = @body.word(i + 1) == "(" && @body.joined?(i) ? @body.closing(i + 1) : i
        given = holds_value?(i + 1, stop > i ? stop : statement_stop(i))
        @walk_bodies << body
        @walk_handed << given
        level = @reach.level_of(body, given)
        return nil if level.zero?

        raise_level(1)
        use_value(start, stop < 0 ? i : stop, level == 2)
      end

      # Raises for `send(:post_params)` and for an alias, when the method
      # comes to a permit: gen follows neither. false for any other call.
      def refuse_indirect(i, word)
        target = @reach.alias_target(word)
        called = word
        if SENDS.include?(word)
          k = @body.word(i + 1) == "(" ? i + 2 : i + 1
          m = nil
          if [":", "\"", "'"].include?(@body.word(k))
            at = @body.token_ats[k]
            m = text_between(at, @body.body_text.size).match(SENT)
          end
          target = m[1].to_s if m
          called = "#{word}(:#{target})"
        end
        return false if target == "" || @reach.level_named(target).zero?

        refuse(@body.token_ats[i], "#{called} comes to a permit gen does not follow; call #{target} by its name")
        true
      end

      def raise_level(level)
        @walk_level = level if level > @walk_level
        nil
      end

      # The token that ends the statement token i is in.
      def statement_stop(i)
        k = i
        k += 1 until ["", "\n", ";"].include?(@body.word(k))
        k
      end

      # Whether tokens from..to hold a permit's value.
      def holds_value?(from, to)
        ternary = false
        k = from
        while k <= to
          ternary = true if @body.word(k) == "?"
          # In `x ? y :z` the walk is not there yet to tell z from a Symbol.
          symbol = symbol_name?(k) && !(ternary && operand?(@body.word(k - 2)))
          level = symbol ? 0 : value_level(k)
          return true if level == 1 || (level == 2 && !read_out?(k))

          k += 1
        end
        false
      end

      # 2 when token k names a permit's value, 1 when it names something
      # made from one, 0 otherwise.
      def value_level(k)
        word = @body.word(k)
        return 2 if @kept_locals.include?(word) || @reach.kept_ivars.include?(word)
        return 1 if @loose_locals.include?(word) || @reach.loose_ivars.include?(word)

        dotted = @body.word(k - 1) == "." || @body.word(k - 1) == "&."
        return 2 if dotted && (word == "permit" || (word == "expect" && !scalars_expected?(k)))
        return 0 if !name?(word) || KEYWORDS.include?(word) || @locals.include?(word)
        return 0 if dotted && @body.word(k - 2) != "self"

        @reach.level_named(word)
      end

      # Whether what token k names is read by a key there (`attrs["x"]`), so
      # that the permitted names themselves go no further.
      # A nested level read so still holds names gen lists.
      def read_out?(k)
        close = k
        close = @body.closing(k + 1) if @body.word(k + 1) == "(" && @body.joined?(k)
        return false if close < 0 || nested_read(close) > 0
        return true if @body.word(close + 1) == "[" && @body.joined?(close)

        (@body.word(close + 1) == "." || @body.word(close + 1) == "&.") && READS.include?(@body.word(close + 2))
      end

      # The last token of a read, right after token `at`, of a key that is a
      # permitted nested level or may be one, 0 for anything else: `["meta"]`,
      # `.fetch("meta")`, `.dig("meta")`, `.values_at("meta")`.
      def nested_read(at)
        return 0 if @reach.nested_names.empty?

        open = at + 1
        name = ""
        if @body.word(open) == "." || @body.word(open) == "&."
          name = @body.word(at + 2)
          open = at + 3
          return 0 unless KEY_READS.include?(name) && @body.word(open) == "("
        elsif @body.word(open) != "["
          return 0
        end
        return 0 unless @body.joined?(open - 1)

        close = @body.closing(open)
        return 0 if close < 0

        keys = split(@body.token_ats[open] + 1, @body.token_ats[close])
        # `fetch(key, default)`, and `dig(outer, key)`.
        keys = [keys[0].to_s] if name == "fetch"
        keys = [keys[keys.size - 1].to_s] if name == "dig" && !keys.empty?
        keys.each do |key|
          literal = literal_name(key)
          return close if literal == "" || @reach.nested_names.include?(literal)
        end
        0
      end

      # Whether the name at i is the target of an assignment, alone or in
      # `a, b = ...`.
      def assigned?(i)
        return true if ASSIGNS.include?(@body.word(i + 1))
        return false unless ["", "\n", ";", ",", "|"].include?(before_of(i))

        shared_target?(i)
      end

      def shared_target?(i)
        k = i + 1
        k += 2 while @body.word(k) == "," && variable?(@body.word(k + 1))
        @body.word(k) == "=" && k > i + 1
      end

      def add_target(i, word)
        @target_names << word
        @target_depths << @open_ats.size
        # `a, b = x, y`: gen does not tell which takes which.
        @target_shared << (shared_target?(i) || before_of(i) == ",")
        nil
      end

      def drop_target
        @target_names.pop
        @target_depths.pop
        @target_shared.pop
        nil
      end

      def variable?(word) = name?(word) || word.start_with?("@")

      def name?(word)
        first = word[0, 1].to_s
        (first >= "a" && first <= "z") || first == "_"
      end

      # Whether an expression can end with `word`.
      def operand?(word)
        return false if word == ""
        return true if %w[self nil true false params end].include?(word)

        first = word[0, 1].to_s
        return !KEYWORDS.include?(word) if SourceText.word_char?(first) || first == "@"

        [")", "]", "}", "\"", "'"].include?(word)
      end

      # A permit's value (kept), or something made from it, stands in tokens
      # start..stop: refuses what takes names from it, there and on the calls
      # it is an argument of, and notes the variables it goes to.
      def use_value(start, stop, kept)
        at = follow(stop, kept)
        return nil if at < 0

        kept = false unless @followed_kept && direct?(start)
        give_receiver(start)
        level = @open_ats.size
        assigned = false
        while level >= 0
          assigned = true if give_targets(level, kept, start)
          break if level.zero?

          open = @open_ats[level - 1]
          kept = false if @open_calls[level - 1] || !direct?(open)
          close = @body.closing(open)
          give_receiver(open)
          return nil if close < 0 || follow(close, kept) < 0

          kept = false unless @followed_kept
          level -= 1
        end
        k = 0
        while k < @block_values.size
          @block_values[k] = true
          k += 1
        end
        raise_level(2) if kept && !@block_words.include?("do") && (!assigned || last_statement?(at))
        nil
      end

      # Notes the variable a value goes into without an assignment to it:
      # `list << value`, `list.push(value)` (i is the bracket) and
      # `list[:key] = value`.
      def give_receiver(i)
        k = i - 2
        before = @body.word(i - 1)
        if before == "=" && @body.word(k) == "]"
          k = @body.opening(k) - 1
        elsif before != "<<"
          return nil unless @body.word(i) == "(" && (@body.word(k) == "." || @body.word(k) == "&.")

          k -= 1
        end
        name = @body.word(k)
        give_value(name, false) if name.start_with?("@") || @locals.include?(name)
        nil
      end

      # Whether token i starts the value of its statement or group.
      def direct?(i)
        before = before_of(i)
        DIRECT.include?(before) || (before == ":" && @else_at == i - 1)
      end

      # Whether nothing but `end`s follows the statement of token i.
      def last_statement?(i)
        k = statement_stop(i)
        k += 1 while ["\n", ";", "end"].include?(@body.word(k))
        @body.word(k) == ""
      end

      # Hands the value to the targets at a bracket depth; whether the
      # statement it stands in has one. Targets from before the innermost
      # block (`attrs = if x` and its branches) take a branch's value.
      def give_targets(depth, kept, start)
        found = false
        k = @target_names.size - 1
        while k >= 0
          if @target_depths[k] == depth
            own = k >= @block_targets.last
            branch = !found && !@block_words.include?("do") && BRANCHES.include?(before_of(start))
            give_value(@target_names[k].to_s, kept && !@target_shared[k] && (own || branch))
            found = true if own
          end
          k -= 1
        end
        found
      end

      def give_value(name, kept)
        if name.start_with?("@")
          list = kept ? @reach.kept_ivars : @reach.loose_ivars
          list << name unless list.include?(name)
        elsif kept
          @kept_locals << name unless @kept_locals.include?(name)
        else
          @loose_locals << name unless @loose_locals.include?(name)
        end
        nil
      end

      # Follows the calls chained on the value that ends at token `stop`: the
      # token it goes on to, -1 once it is something else.
      def follow(stop, kept)
        at = stop
        @followed_kept = kept
        # Still true of a nested level.
        names = kept
        while true
          inner = nested_read(at)
          if inner > 0
            # A nested level is made of listed names as well.
            refuse_drop(inner, kept)
            kept = false
            @followed_kept = false
            at = inner
            next
          end
          after = @body.word(at + 1)
          if after == "[" && @body.joined?(at)
            # What another permitted name holds is no names; what a Hash made
            # from them holds may be.
            refuse_drop(@body.closing(at + 1), false) unless names
            return -1
          end
          return at unless after == "." || after == "&."

          refuse_drop(at, kept)
          name = @body.word(at + 2)
          close = at + 2
          close = @body.closing(close + 1) if @body.word(close + 1) == "(" && @body.joined?(close)
          return -1 if close < 0

          unless PASSES.include?(name)
            return -1 unless kept

            refuse_method(at + 2, name) unless READS.include?(name)
            return -1
          end
          close = @body.closing(close + 1) if @body.word(close + 1) == "{"
          return -1 if close < 0

          at = close
        end
        -1
      end

      # Raises when one of DROPS is called on what ends at token i.
      def refuse_drop(i, kept)
        return nil if i < 0 || (@body.word(i + 1) != "." && @body.word(i + 1) != "&.")

        name = @body.word(i + 2)
        return nil unless DROPS.include?(name)

        why = "#{name} after permit drops some of the names gen would list; permit only what the action takes"
        unless kept
          why = "gen cannot tell whether #{name} here takes names from the permitted attributes this value was " \
                "given; call it on a value they did not go into"
        end
        refuse(@body.token_ats[i + 2], why)
      end

      def refuse_method(i, name)
        refuse(@body.token_ats[i], "gen cannot tell which names #{name} after permit leaves; pass the permitted " \
                                   "attributes on, merge into them or read them by name")
      end

      # Follows brackets, blocks and conditions past token i.
      def track(i, word, before)
        # `end: 5` is a label.
        return nil if name?(word) && label?(i)

        case word
        when "(", "[", "{"
          @open_ats << i
          @open_calls << (word != "(" || operand?(before) || before == "." || before == "yield")
          @open_sets << @walk_sets.size
          @open_locals << @locals.size
          block_params(i + 1) if word == "{"
        when ")", "]", "}"
          close_bracket(i, word)
        when "&&", "||", "&&=", "and", "or"
          @marks << @open_ats.size
        when "?"
          @marks << @open_ats.size
          @ternaries << @open_ats.size
        when ":"
          if !@ternaries.empty? && @ternaries.last == @open_ats.size && operand?(before)
            @ternaries.pop
            @else_at = i
          end
        when ","
          clear_marks
        when "\n", ";"
          clear_marks
          clear_targets
          @block_headers[@block_headers.size - 1] = false if @open_ats.size <= @block_depths.last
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
          close_block(i)
        when "rescue"
          if before == "\n" || before == ";"
            @block_skips[@block_skips.size - 1] = true
          else
            @marks << @open_ats.size
          end
        else
          open_block(word, true) if CONDITIONS.include?(word) && STARTS.include?(before)
        end
        nil
      end

      # Whether the name at i is a label (`title: 1`), not the middle of `x ? y: z`.
      def label?(i)
        return false unless @body.word(i + 1) == ":" && @body.joined?(i)

        @ternaries.empty? || @ternaries.last != @open_ats.size
      end

      def clear_marks
        @marks.pop while !@marks.empty? && @marks.last >= @open_ats.size
        @ternaries.pop while !@ternaries.empty? && @ternaries.last >= @open_ats.size
        nil
      end

      def clear_targets
        drop_target while @target_names.size > @block_targets.last && @target_depths.last >= @open_ats.size
        nil
      end

      def close_bracket(i, word)
        return nil if @open_ats.empty?

        @open_ats.pop
        @open_calls.pop
        refuse_skipped(@open_sets.last, i)
        @open_sets.pop
        if word == "}"
          @locals.pop while @locals.size > @open_locals.last
        end
        @open_locals.pop
        @marks.pop while !@marks.empty? && @marks.last > @open_ats.size
        @ternaries.pop while !@ternaries.empty? && @ternaries.last > @open_ats.size
        drop_target while @target_names.size > @block_targets.last && @target_depths.last > @open_ats.size
        nil
      end

      def open_block(word, header)
        @block_words << word
        @block_depths << @open_ats.size
        @block_headers << header
        # `ok && Post.transaction do`: the whole block is behind the mark.
        @block_skips << !@marks.empty?
        @block_values << false
        @block_sets << @walk_sets.size
        @block_locals << @locals.size
        @block_targets << @target_names.size
        nil
      end

      # Closes the innermost block at its `end`, token i.
      def close_block(i)
        return nil if @block_words.size == 1

        refuse_skipped(@block_sets.last, i)
        follow(i, false) if @block_values.last
        if @block_words.last == "do"
          @locals.pop while @locals.size > @block_locals.last
        end
        @block_words.pop
        @block_depths.pop
        @block_headers.pop
        @block_skips.pop
        @block_values.pop
        @block_sets.pop
        @block_locals.pop
        @block_targets.pop
        nil
      end

      # Raises when a modifier follows the block or bracket closed at token i
      # and a permit stands in it: the sets from index `from` on.
      def refuse_skipped(from, i)
        refuse_condition(@set_ats[from]) if @walk_sets.size > from && modifier_after?(i)
        nil
      end

      # Notes the `|a, b|` at token i as parameters.
      def block_params(i)
        return nil unless @body.word(i) == "|"

        k = i + 1
        k += 1 until ["", "|"].include?(@body.word(k))
        known = @param_ats.size
        note_params(i + 1, k)
        # `[post_params].each { |a| ... }`: the block may be given the value.
        from = i
        from -= 1 until from <= @first || ["\n", ";"].include?(@body.word(from - 1))
        return nil unless holds_value?(from, i - 1)

        while known < @param_ats.size
          @loose_params << @param_ats[known]
          known += 1
        end
        nil
      end

      # Whether what stands at the walk's place runs only when a condition
      # holds: a branch, the right of an && or a ?, a rescue, a default.
      def conditional?
        return true if @signature || !@marks.empty?

        k = 0
        while k < @block_words.size
          return true if @block_skips[k]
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

          if depth <= 0 && before != "." && before != "&." && before != ":" && @body.word(k + 1) != ":"
            return false if word == "do" || word == "then" || word == "end"
            return true if MODIFIERS.include?(word) && !STARTS.include?(before)
          end
          k += 1
        end
        false
      end

      def refuse(at, why)
        msg = "#{@body.body_path}:#{@body.line_at(at)}: #{why}"
        raise ArgumentError, msg
      end

      def refuse_condition(at)
        refuse(at, "this permit runs only on a condition; gen cannot tell what the action takes")
      end

      # Whether token i is the request's `params`, not `other.params` or
      # `:params`. Raises when the method has a variable of that name.
      def params_at?(i)
        return false unless @body.word(i) == "params"

        before = @body.word(i - 1)
        return false if before == "." || before == "&." || before == "::" || symbol_name?(i)
        return true unless @params_replaced

        refuse(@body.token_ats[i], "params is a variable of this method here; gen reads a permit of the request's own")
        false
      end

      # Notes `params` handed on whole, or a nested level read by hand.
      def note_whole_params(i)
        if assigned?(i)
          @params_replaced = true
          return nil
        end
        return nil if label?(i) || @walk_loose > 0

        after = @body.word(i + 1)
        if after == "["
          return nil unless read_below?(@body.closing(i + 1))
        elsif after == "." || after == "&."
          return nil unless level_by_hand?(i + 2)
        end
        @walk_loose = @body.line_at(@body.token_ats[i])
        nil
      end

      # Whether the method at token i, called on `params`, answers all of
      # them, or a nested level (or a value in one) that no permit follows.
      def level_by_hand?(i)
        name = @body.word(i)
        return true if name == "to_unsafe_h"
        return false unless ["nested", "fetch", "dig"].include?(name) && @body.word(i + 1) == "("

        close = @body.closing(i + 1)
        return false if close < 0
        return read_below?(close) if name == "fetch"
        return split(@body.token_ats[i + 1] + 1, @body.token_ats[close]).size > 1 if name == "dig"

        @body.word(close + 1) != "." || !NESTED_USES.include?(@body.word(close + 2))
      end

      # Whether a name is read in what ends at token `close`:
      # `params[:post][:title]`. An index (`params[:q][0]`) is none.
      def read_below?(close)
        close > 0 && @body.word(close + 1) == "[" && @body.joined?(close) &&
          [":", "\"", "'"].include?(@body.word(close + 2))
      end

      # Notes a `params.require` at token i that does not go on with a
      # permit; a require of another object is not the request's.
      def check_require(i)
        return nil if !params_at?(i - 2) || @lone_require >= 0

        close = @body.word(i + 1) == "(" ? @body.closing(i + 1) : -1
        return nil if close > 0 && @body.word(close + 1) == "." && @body.word(close + 2).start_with?("permit")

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
        open = [")", "]"].include?(@body.word(start)) ? @body.opening(start) : -1
        if open > 0
          at_params = level_of_params(open)
          key = at_params < 0 ? "" : level_key(@body.word(open - 1), open, start)
          start = key == "" ? start : at_params
        end
        unless @body.word(i - 1) == "." && params_at?(start)
          refuse(at, "gen reads permit only as params.require(:key).permit(...) or params.permit(...), and this one " \
                     "is called on something else")
        end
        close = list_end(i, "permit(:name, ...)")
        from = @body.token_ats[i + 1] + 1
        add_set(key, read_names("permit", from, @body.token_ats[close]), start, close)
      end

      # The token of what the level read by the bracket at token `open` is
      # read from (`params.require(`, `params[`), -1 when it is no level.
      def level_of_params(open)
        return open - 1 if @body.word(open) == "[" && @body.joined?(open - 1)

        @body.word(open - 2) == "." && LEVELS.include?(@body.word(open - 1)) ? open - 3 : -1
      end

      # The key between the brackets at `open` and `close`, "" for none gen
      # reads. `fetch(:key, {})` has a default, which permits nothing.
      def level_key(name, open, close)
        parts = split(@body.token_ats[open] + 1, @body.token_ats[close])
        parts.pop if name == "fetch" && parts.size == 2 && parts[1].to_s.delete(" ") == "{}"
        parts.size == 1 ? literal_name(parts[0].to_s) : ""
      end

      # Whether the `expect` at token i takes only bare names: it answers
      # their values, as `params[:id]` does, and permits nothing.
      def scalars_expected?(i)
        close = @body.word(i + 1) == "(" ? @body.closing(i + 1) : -1
        return false if close < 0

        parts = split(@body.token_ats[i + 1] + 1, @body.token_ats[close])
        !parts.empty? && parts.all? { |part| literal_name(part) != "" }
      end

      def read_expect(i)
        at = @body.token_ats[i]
        only = "gen reads expect only as params.expect(key: [...])"
        unless @body.word(i - 1) == "." && params_at?(i - 2)
          refuse(at, "#{only}, and this one is called on something else")
        end
        close = list_end(i, "expect(key: [...])")
        return nil if scalars_expected?(i)

        # Two keys answer an Array, whose parts gen does not follow.
        parts = split(@body.token_ats[i + 1] + 1, @body.token_ats[close])
        refuse(at, "#{only}, with one key") if parts.size != 1
        from = @body.token_ats[i + 1] + 1
        if @body.body_code[from, @body.token_ats[close] - from].to_s.match?(RECORDS)
          refuse(at, "#{only}, and this one asks for a list of records (#{one_line(parts[0].to_s)}); gen reads one " \
                     "below a level: params.expect(key: [items_attributes: [[:name]]])")
        end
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
        refuse_condition(at) if conditional? || modifier_after?(close)
        @reach.note_nested(fields)
        @walk_sets << PermitSet.new(key, fields, @body.body_path, @body.line_at(at))
        @set_ats << at
        raise_level(1)
        use_value(start, close, true)
      end

      def text_between(from, to) = @body.body_text[from, to - from].to_s

      # The name `:title` or `"title"` writes, "" for anything else.
      def literal_name(text)
        m = text.strip.match(LITERAL)
        m.nil? ? "" : "#{m[1]}#{m[2]}#{m[3]}"
      end

      # The arguments between the offsets `from` and `to`.
      def split(from, to)
        code = @body.body_code[from, to - from].to_s
        return Array.new(0) { "" } if code.strip == ""

        ModelScan.call_parts(text_between(from, to), "", code)
      end

      # The fields a list of names between two offsets permits.
      def read_names(macro, from, to)
        fields = PermitScan.no_fields
        at = from
        split(from, to).each do |part|
          # Only blanks, commas and comments stand between two parts.
          at = @body.body_text.index(part, at).to_i
          if part.start_with?("[") || part.match?(WORDS)
            # Rails flattens an Array among the names.
            read_list(macro, part, at).each { |f| add_field(macro, fields, f, at) }
          else
            add_field(macro, fields, read_field(macro, part, at), at)
          end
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
        name = literal_name(part)
        return PermitField.new(name, :scalar, PermitScan.no_fields) if name != ""

        m = part.match(LABEL)
        m = part.match(ROCKET) if m.nil?
        refuse_argument(macro, part, at) if m.nil?
        name = "#{m[1]}#{m[2]}#{m[3]}"
        value = part[m.end(0), part.size - m.end(0)].to_s
        open = at + m.end(0)
        single = literal_name(value)
        if single != ""
          # `key: :title` is `key: [:title]`.
          only = PermitScan.no_fields
          only << PermitField.new(single, :scalar, PermitScan.no_fields)
          return PermitField.new(name, :nested, only)
        end
        # `key: [[:title]]` asks for records, which a :nested level takes too.
        children = read_list(macro, value, open)
        PermitField.new(name, children.empty? ? :list : :nested, children)
      end

      # The names of the Array `value` writes at the offset `open`.
      def read_list(macro, value, open)
        words = value.match(WORDS)
        if words
          fields = PermitScan.no_fields
          words[1].to_s.split.each do |name|
            refuse_argument(macro, value, open) if literal_name(":#{name}") == ""
            add_field(macro, fields, PermitField.new(name, :scalar, PermitScan.no_fields), open)
          end
          return fields
        end
        code = @body.body_code[open, value.size].to_s
        unless code.start_with?("[") && SourceText.matching_close(code, "[", "]") == code.size - 1
          refuse_argument(macro, value, open)
        end
        read_names(macro, open + 1, open + code.size - 1)
      end

      def refuse_argument(macro, text, at)
        refuse(at, "#{macro} is given #{PermitScan.kind_of_argument(text)} (#{one_line(text)}); #{TAKES}")
      end

      def one_line(text) = text.split.join(" ")
    end

    # Reads the strong parameters of a controller's action from its source
    # (no parsing, docs/design.md D190). It never guesses: a permit it cannot
    # read, one a condition may skip, or a second, different one is an
    # ArgumentError with its file and line, since a wrong list would hide an
    # attribute or offer one the application drops.
    module PermitScan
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

      def self.no_walks
        Array.new(0) { PermitWalk.new(PermitScan.no_bodies[0], PermitReach.new(PermitScan.no_scopes), false) }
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
        reach = PermitReach.new(scopes)
        whole = visit(reach, body, sets, reached)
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
        handed = check_callbacks(reach, callback_bodies(scopes, controllers, concerns, class_name, action), who, found,
                                 sets.empty?)
        whole = handed if whole == ""
        if sets.empty? && whole != "" && %w[create update].include?(action)
          msg = "#{whole}: #{who} hands params on whole, or reads a nested level by hand, and gen finds no permit; " \
                "name what it takes with params.require(:key).permit(:name), params.expect(key: [:name]) or " \
                "params.permit(:name)"
          raise ArgumentError, msg
        end
        found
      end

      # The names the action's own body reads as `params[:name]`,
      # `params.fetch(:name...)` or `params.expect(:name)`, in order, each
      # once, and "page" for `params.page_number`. "controller" and "action"
      # are the route's, whatever a client sends. segments are the names
      # the route's own path gives (`id`, `article_id`), left out: the source
      # alone does not tell them from a query's.
      def self.query_names(controllers, concerns, class_name, action, segments = Array.new(0) { "" })
        body = action_body(scopes_of(controllers, concerns, class_name), class_name, action)
        names = Array.new(0) { "" }
        i = 0
        while i < body.token_words.size
          query_names_at(body, i).each do |name|
            routed = name == "controller" || name == "action" || segments.include?(name)
            names << name unless routed || names.include?(name)
          end
          i += 1
        end
        names
      end

      # The names the `params` at token i reads.
      def self.query_names_at(body, i)
        none = Array.new(0) { "" }
        before = body.word(i - 1)
        return none if body.word(i) != "params" || before == "." || before == "&."
        return none if before == ":" && body.joined?(i - 1)
        return method_names_at(body, i + 2) if body.word(i + 1) == "."
        return none unless body.word(i + 1) == "[" && body.word(i + 2) == ":" && body.word(i + 4) == "]"

        body.word(i + 5) == "=" ? none : [body.word(i + 3)]
      end

      # The names the method at token i, called on `params`, reads.
      def self.method_names_at(body, i)
        return ["page"] if body.word(i) == "page_number"

        names = Array.new(0) { "" }
        return names unless ["fetch", "expect"].include?(body.word(i)) && body.word(i + 1) == "("

        k = i + 2
        while body.word(k) == ":" && [",", ")"].include?(body.word(k + 2))
          names << body.word(k + 1)
          break if body.word(i) == "fetch" || body.word(k + 2) == ")"

          k += 3
        end
        names
      end

      # What an argument gen does not read is, in words.
      def self.kind_of_argument(text)
        first = text[0, 1].to_s
        code = SourceText.blank_quoted(text)
        return "a splat" if first == "*"
        return "a String" if first == "\"" || first == "'"
        return "a Hash in braces" if first == "{"
        return "a conditional" if code.include?(" ? ") || code.include?(" if ") || code.include?(" unless ")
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
      # ("post_params", "build and post_params"). Answers the first place that
      # hands `params` on whole ("path:line", "" for none).
      def self.visit(reach, body, sets, reached)
        # Again while a walk finds another variable with a permit's value.
        known = -1
        whole = ""
        while known < reach.kept_ivars.size + reach.loose_ivars.size
          known = reach.kept_ivars.size + reach.loose_ivars.size
          sets.clear
          reached.clear
          reach.forget_walks
          whole = visit_once(reach, body, sets, reached)
        end
        whole
      end

      def self.visit_once(reach, body, sets, reached)
        bodies = no_bodies
        bodies << body
        handed = [false]
        paths = [""]
        keys = [reach.key_of(body, false)]
        whole = ""
        i = 0
        while i < bodies.size
          walk = reach.walk_of(bodies[i], handed[i])
          whole = "#{bodies[i].body_path}:#{walk.walk_loose}" if whole == "" && walk.walk_loose > 0
          walk.walk_sets.each do |set|
            sets << set
            reached << paths[i].to_s
          end
          walk.walk_bodies.each_with_index do |called, k|
            key = reach.key_of(called, walk.walk_handed[k])
            next if keys.include?(key)

            keys << key
            bodies << called
            handed << walk.walk_handed[k]
            paths << (paths[i] == "" ? called.body_name : "#{paths[i]} and #{called.body_name}")
          end
          i += 1
        end
        whole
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

      # Raises for a permit in a callback that runs for the action, unless the
      # action permits the same: its names would be missing from the set.
      # Answers the first place where one hands `params` on whole, as visit.
      def self.check_callbacks(reach, bodies, who, found, empty)
        whole = ""
        bodies.each do |body|
          sets = no_sets
          handed = visit(reach, body, sets, Array.new(0) { "" })
          whole = handed if whole == ""
          sets.each do |set|
            if empty
              msg = "#{set.path}:#{set.line}: #{who} reads this permit in a callback; #{ONLY_ITSELF}"
              raise ArgumentError, msg
            end
            refuse_other(who, found, set)
          end
        end
        whole
      end

      # The methods of the callbacks that run for `action`, those of closures
      # included, in the order the chain has them (CallbackScan.running).
      def self.callback_bodies(scopes, controllers, concerns, class_name, action)
        bodies = no_bodies
        info = ConcernScan.controller_named(controllers, class_name)
        return bodies if info.nil?

        CallbackScan.running(info, controllers, concerns, action).each do |name|
          body = find_method(scopes, 0, name)
          bodies << body unless body.nil?
        end
        bodies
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
        view = SourceView.of(path, info.lift_text)
        wanted = info.class_name.split("::").last.to_s
        first = 0
        last = 0
        Unread.class_spans(view).each do |span|
          next unless span.span_name.split("::").last.to_s == wanted

          if first > 0
            msg = "#{path}:#{view.origin_of(span.span_first)}: #{wanted} is opened twice here (also on line #{first}); " \
                  "write one class"
            raise ArgumentError, msg
          end
          first = span.span_first
          last = span.span_last
        end
        if first.zero?
          msg = "#{path}:1: gen reads the permits of a controller only when no other class encloses it"
          raise ArgumentError, msg
        end
        PermitScope.new(path, view, first, last)
      end

      def self.concern_scope(info)
        path = ControllerScan.app_path(info.concern_file)
        view = SourceView.of(path, info.concern_lift_text)
        first = info.concern_line
        last = ConcernScan.skip_block(view.codes, first, SourceText.indent_of(view.codes[first - 1].to_s))
        PermitScope.new(path, view, first, last)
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
              msg = "#{scope.scope_path}:#{scope.scope_view.origin_of(n)}: #{name} is defined twice here (also on line #{at}); gen cannot " \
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
    end
  end
end
