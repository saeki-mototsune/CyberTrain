require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/code_view"
require "cybertrain/generator/inflector"
require "cybertrain/generator/lift_locals"

module Cybertrain
  module Gen
    # Which closures of a declaration ClosureLift makes methods of.
    #
    # rule_macros: the declarations the rule is for. rule_slots: where they
    # take a closure: "*" a positional argument, "&" the trailing block, "**"
    # any keyword's value, any other word that keyword's ("if", "with"). `if` and `unless` also
    # take an Array of closures and names, and their closures are
    # conditions, whose parameter is the object itself. "&self" is a trailing
    # block that is made a method only when its body needs the object for
    # `self` (a bare name, `self`, `@x`), and stays a block otherwise. "object"
    # is a positional argument that is an object with a method named after
    # the callback (`before_save Audit.new`, `before_save Audit`).
    #
    # rule_gives: what the declaration hands the other closures. :self: the
    # object (`before_action { |c| }`); :around: the object and the rest of
    # the chain; :argument: one value (`rescue_from(X) { |e| }`), or with two
    # parameters the object and the value; :nothing: no parameter; :each: the
    # object, an attribute and its value (`validates_each`), with the class as
    # `self`; :pair: the object, and with two parameters a value after it
    # (`retry_on(X) { |job, error| }`), its `wait:` lambda one value; :own:
    # values the caller gives by the parameters as they are written, which the
    # method keeps (`key: ->(room, *) { }`).
    #
    # rule_block_option: the keyword a trailing block's name goes under
    # ("with" for rescue_from), "" to add it to the positional arguments.
    #
    # rule_leaves: a closure the rule has no slot for stays as it is written
    # instead of being refused, and `if:` and `unless:` are read inside an
    # option's Hash too (`presence: { if: -> { } }`).
    #
    # rule_values: with rule_leaves, the options whose closure answers a value
    # for an object: "in", or "inclusion.in" for one in an option's Hash. Its
    # parameter is the object, and `self` the class. VALUE_TEXTS take a Hash
    # as well (`message: ->(post, data) { }`).
    class LiftRule
      attr_reader :rule_macros, :rule_slots, :rule_gives, :rule_block_option, :rule_leaves, :rule_values

      def initialize(rule_macros, rule_slots, rule_gives, rule_block_option = "", rule_leaves = false,
                     rule_values = Array.new(0) { "" })
        @rule_values = rule_values
        @rule_leaves = rule_leaves
        @rule_macros = rule_macros
        @rule_slots = rule_slots
        @rule_gives = rule_gives
        @rule_block_option = rule_block_option
      end
    end

    # One closure as a method: lifted_owner the full name of the class or
    # module it is a method of, lifted_params its parameter list ("", "e",
    # "&action"), lifted_body its lines ("\n"-ended, as written but for
    # `next`), lifted_line the line the closure starts on and
    # lifted_body_line the one its body does, lifted_macro the declaration,
    # lifted_owner_end the line of the owner's `end`.
    class LiftedMethod
      attr_reader :lifted_owner, :lifted_name, :lifted_params, :lifted_body, :lifted_line, :lifted_body_line,
                  :lifted_macro, :lifted_owner_end

      def initialize(lifted_owner, lifted_name, lifted_params, lifted_body, lifted_line, lifted_body_line,
                     lifted_macro, lifted_owner_end)
        @lifted_owner = lifted_owner
        @lifted_name = lifted_name
        @lifted_params = lifted_params
        @lifted_body = lifted_body
        @lifted_line = lifted_line
        @lifted_body_line = lifted_body_line
        @lifted_macro = lifted_macro
        @lifted_owner_end = lifted_owner_end
      end
    end

    # What ClosureLift.lift made of a file: lift_source, the file with the
    # names in the closures' places, every line where it was; lift_methods;
    # and lift_text, lift_source with the methods written into their classes,
    # which is what the application loads and the scanners read.
    class LiftResult
      attr_reader :lift_source, :lift_methods, :lift_text, :line_origins

      # line_origins: per line of lift_text, the line of the file it is from.
      def initialize(changed, lift_source, lift_methods, lift_text, line_origins)
        @changed = changed
        @lift_source = lift_source
        @lift_methods = lift_methods
        @lift_text = lift_text
        @line_origins = line_origins
      end

      # Whether the file has to be loaded from its rewritten copy.
      def lift_changed?
        @changed
      end
    end

    # A declaration's argument as token indexes: from..to, both included,
    # with its keyword ("" for a positional one, "*" for a splat or a block
    # argument) and the first token of its value.
    class LiftArg
      attr_reader :arg_key, :arg_from, :arg_to, :arg_value

      def initialize(arg_key, arg_from, arg_to, arg_value)
        @arg_key = arg_key
        @arg_from = arg_from
        @arg_to = arg_to
        @arg_value = arg_value
      end
    end

    # A call as token indexes: its name, its arguments, the opening token of
    # its block (-1 for none), whether the arguments are in parentheses, the
    # last token before the block, and the token after the call.
    class LiftCall
      attr_reader :call_at, :call_args, :call_block, :call_paren, :call_last, :call_next

      def initialize(call_at, call_args, call_block, call_paren, call_last, call_next)
        @call_at = call_at
        @call_args = call_args
        @call_block = call_block
        @call_paren = call_paren
        @call_last = call_last
        @call_next = call_next
      end
    end

    # A closure's parts: the tokens before its parameters and after them
    # (closure_open is its `{` or `do`, closure_close what closes it), and
    # the names of its parameters.
    class LiftClosure
      attr_reader :closure_from, :closure_open, :closure_body, :closure_close, :closure_params

      def initialize(closure_from, closure_open, closure_body, closure_close, closure_params)
        @closure_from = closure_from
        @closure_open = closure_open
        @closure_body = closure_body
        @closure_close = closure_close
        @closure_params = closure_params
      end
    end

    # What is open around a statement: a class, a module, or a block or
    # class method of one. place_owner is the class's full name, place_end
    # the token that closes what is open, place_owner_end the class's own,
    # place_class_level whether a `def` here is a class method, and
    # place_locals the locals a closure here can see.
    class LiftPlace
      attr_reader :place_owner, :place_end, :place_owner_end, :place_class_level, :place_locals

      def initialize(place_owner, place_end, place_owner_end, place_class_level, place_locals)
        @place_owner = place_owner
        @place_end = place_end
        @place_owner_end = place_owner_end
        @place_class_level = place_class_level
        @place_locals = place_locals
      end
    end

    # A source file as tokens over the code CodeView leaves, with the token
    # that closes each opener. token_ats are offsets in the source.
    class LiftTokens
      OPERATORS = %w[||= &&= === <=> ... <<~ <<- <<= **= || && == =~ => != !~ &. :: -> >= <= << >> ** += -= *=
                     /= |= ..].freeze
      BLOCK_WORDS = %w[class module def do begin case if unless while until for].freeze
      MODIFIERS = %w[if unless while until].freeze
      # A word after which `if x` opens a block; after any other it is a modifier.
      VALUE_WORDS = %w[then do else elsif when in and or not begin ensure if unless while until case].freeze
      CLOSERS = [")", "]", "}", "\"", "'", "`", "/"].freeze
      # A line ending in one of these goes on.
      OPEN_ENDS = [",", "&&", "||", "and", "or", "not", "=", "||=", "&&=", "+=", "-=", "+", "-", "*", ".", "&.", "::",
                   "?", ":", "=>", "==", "!=", "<<", "\\", "(", "["].freeze
      # So does one whose next line starts with one of these.
      OPEN_STARTS = [".", "&.", "&&", "||"].freeze

      # A line whose one heredoc is <<~'X'.
      QUOTED_TAG = /\A(?:[^<]|<(?!<))*<<[~-]?'[^<]*\z/

      attr_reader :token_words, :token_ats, :token_closes, :raw_chars, :plain_chars, :fault_line

      # The tokens of a whole file, read once, as SourceView.of: the scans of
      # one run ask for them many times.
      def self.of(file, source)
        found = @read[source]
        return found unless found.nil?

        found = LiftTokens.new(file, source)
        @read[source] = found
        found
      end

      # plain_chars: the source with its comments blank.
      def initialize(file, source)
        view = CodeView.of(source)
        texts = SourceView.of(file, source)
        code = +""
        plain = +""
        # The lines of a heredoc that reads `#{...}`.
        @text_lines = Array.new(0) { false }
        opener = ""
        source.lines.each_with_index do |raw, n|
          line = view.codes[n].to_s
          # A division read as a regexp (`a /b`): SourceView's reading.
          line = padded(texts.codes[n].to_s, raw) if view.misread.include?(n + 1)
          code << line
          opener = line if line.strip != ""
          text = !view.code_start[n] && !view.commented[n] && line.strip == ""
          @text_lines << (text && opener.include?("<<") && !opener.match?(QUOTED_TAG))
          plain << padded(texts.words_on(n), raw)
        end
        @raw_chars = source.chars
        @code_chars = code.chars
        @plain_chars = plain.chars
        @token_words = Array.new(0) { "" }
        @token_ats = Array.new(0) { 0 }
        @line_starts = Array.new(0) { 0 }
        read_words
        @token_closes = Array.new(@token_words.size) { -1 }
        # The line of an `end` or a bracket that closes nothing, or of what
        # is never closed; 0 when all match.
        @fault_line = 0
        match_closers
      end

      # Token i, "" before the first and after the last.
      def word(i)
        i < 0 || i >= @token_words.size ? "" : @token_words[i].to_s
      end

      # The offsets token i starts and ends at.
      def from_of(i)
        i >= @token_ats.size ? @raw_chars.size : @token_ats[i]
      end

      def to_of(i) = from_of(i) + word(i).size

      # The token closing token i, -1 for none.
      def close_of(i)
        i < 0 || i >= @token_closes.size ? -1 : @token_closes[i]
      end

      # Whether nothing stands between tokens i and i + 1.
      def joined?(i)
        i >= 0 && i + 1 < @token_words.size && to_of(i) == from_of(i + 1)
      end

      # Whether the line is a heredoc's text, whose `#{...}` are no tokens (a
      # String's are).
      def text_line?(line) = @text_lines[line - 1] == true

      # The line (1-based) of the offset `at`.
      def line_of(at)
        low = 0
        high = @line_starts.size - 1
        while low < high
          mid = (low + high + 1) / 2
          if @line_starts[mid] <= at
            low = mid
          else
            high = mid - 1
          end
        end
        low + 1
      end

      def line_start(line) = @line_starts[line - 1]

      def line_count = @line_starts.size

      # The columns before the first character of the line.
      def indent_on(line)
        at = line_start(line)
        n = 0
        n += 1 while at + n < @raw_chars.size && (@raw_chars[at + n] == " " || @raw_chars[at + n] == "\t")
        n
      end

      # Whether token i is a word of Ruby's own there, not a method's name
      # (`x.class`), a Symbol (`:if`) or an option (`if:`).
      def keyword?(i)
        before = word(i - 1)
        return false if (before == "." || before == "&." || before == ":") && joined?(i - 1)

        before != "def" && !label?(i)
      end

      # Whether token i is an option's name, `only:`.
      def label?(i)
        SourceText.word_char?(word(i)[0, 1].to_s) && word(i + 1) == ":" && joined?(i) &&
          !(word(i - 1) == ":" && joined?(i - 1))
      end

      # Whether the "\n" token i ends a statement.
      def ends_statement?(i)
        return false if OPEN_ENDS.include?(word(i - 1)) && !symbol_or_splat?(i - 1)

        k = i
        k += 1 while word(k) == "\n"
        !OPEN_STARTS.include?(word(k))
      end

      # The first token of a statement: at the start of a line, with
      # nothing left open by the line above.
      def starts_line?(i)
        return true if i.zero?
        return false unless word(i - 1) == "\n"

        k = i - 1
        k -= 1 while k >= 0 && word(k) == "\n"
        k < 0 || !OPEN_ENDS.include?(word(k)) || symbol_or_splat?(k)
      end

      # Whether token i opens a branch: an `if`, a loop, or a block's `do` or
      # `{` (a Hash's `{` is none, nor a concern's `included do`).
      def branch?(i)
        w = word(i)
        return true if %w[if unless case while until for].include?(w)
        return word(i - 1) != "included" && word(i - 1) != "class_methods" if w == "do"
        return false unless w == "{"

        before = word(i - 1)
        return true if before == ")" || before == "->" || word(i + 1) == "|" || word(i + 1) == "||"

        SourceText.word_char?(before[0, 1].to_s) && !VALUE_WORDS.include?(before) && before != "return"
      end

      # The `=` an endless method's body follows, `def` being token i; -1
      # for a `def` that an `end` closes.
      def endless_at(i)
        k = i + 1
        k += 2 if word(k + 1) == "." && joined?(k)
        # A setter's name (`x=(v)`), then its parameters.
        k += 1 if word(k + 1) == "=" && joined?(k) && word(k + 2) == "(" && joined?(k + 1)
        if word(k + 1) == "("
          close = bracket_close(k + 1)
          return -1 if close < 0

          k = close
        end
        word(k + 1) == "=" ? k + 1 : -1
      end

      private

      # `text` at the length of raw, its line end included.
      def padded(text, raw)
        line = text.chomp
        body = raw.chomp
        line = line[0, body.size].to_s if line.size > body.size
        "#{line}#{" " * (body.size - line.size)}#{raw[body.size, raw.size - body.size]}"
      end

      # `:*`, `(**)`, `(&)`: an operator that is a whole argument.
      def symbol_or_splat?(i)
        word(i - 1) == ":" && joined?(i - 1) && word(i) != ","
      end

      def read_words
        chars = @code_chars
        @line_starts << 0
        i = 0
        while i < chars.size
          ch = chars[i].to_s
          if ch == "\n"
            add(ch, i)
            @line_starts << i + 1 if i + 1 < chars.size
            i += 1
          elsif ch == " " || ch == "\t" || ch == "\r"
            i += 1
          else
            text = token_at(chars, i)
            add(text, i)
            i += text.size
          end
        end
        nil
      end

      def add(text, at)
        @token_words << text
        @token_ats << at
        nil
      end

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
        return "?#{chars[i + 1]}" if character_at?(chars, i)

        three = "#{ch}#{chars[i + 1]}#{chars[i + 2]}"
        OPERATORS.each { |op| return op if three.start_with?(op) }
        ch
      end

      # Whether `?}` at i is a character, not a ternary's `?`.
      def character_at?(chars, i)
        return false unless chars[i] == "?"

        before = i.zero? ? " " : chars[i - 1].to_s
        what = chars[i + 1].to_s
        return false if !" \n([{,=".include?(before) || ["", " ", "\n", "\\"].include?(what)

        !SourceText.word_char?(chars[i + 2].to_s)
      end

      # The bracket closing token i, before token_closes is filled.
      def bracket_close(i)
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

      # Whether the keyword at i opens something an `end` closes.
      def opens?(i)
        w = word(i)
        return false unless BLOCK_WORDS.include?(w) && keyword?(i)
        return endless_at(i) < 0 if w == "def"
        return true unless MODIFIERS.include?(w)

        at = i - 1
        # A line carried on by a backslash.
        at -= 2 while word(at) == "\n" && word(at - 1) == "\\"
        before = word(at)
        return true if before == "" || before == "\n"
        return VALUE_WORDS.include?(before) && keyword?(at) if SourceText.word_char?(before[before.size - 1, 1].to_s)
        return false if before.size > 1 && (before.end_with?("?") || before.end_with?("!"))

        !CLOSERS.include?(before)
      end

      def match_closers
        open = Array.new(0) { 0 }
        # The `while x do` whose `do` is still to come.
        waiting = -1
        i = 0
        while i < @token_words.size
          w = word(i)
          if w == "(" || w == "[" || w == "{"
            open << i
          elsif w == ")" || w == "]" || w == "}"
            want = w == ")" ? "(" : (w == "]" ? "[" : "{")
            return note_unmatched(i) if open.empty? || word(open.last) != want

            @token_closes[open.pop] = i
          elsif w == "\n"
            waiting = -1 unless waiting >= 0 && OPEN_ENDS.include?(word(i - 1))
          elsif w == "do" && keyword?(i) && waiting >= 0 && !open.empty? && open.last == waiting
            waiting = -1
          elsif w == "end" && keyword?(i)
            return note_unmatched(i) if open.empty? || ["(", "[", "{"].include?(word(open.last))

            @token_closes[open.pop] = i
          elsif opens?(i)
            open << i
            waiting = i if w == "while" || w == "until" || w == "for"
          end
          i += 1
        end
        note_unmatched(open.last) unless open.empty?
        nil
      end

      def note_unmatched(i)
        @fault_line = line_of(from_of(i))
        nil
      end

      @read = { "" => LiftTokens.new("", "") }
    end

    # Makes methods of the closures in a class body's declarations
    # (docs/design.md D262): `before_action -> { authorize :x }, only: :show`
    # becomes `before_action :before_action_l3__posts_controller, only: :show`
    # and a private method of that name with the closure's body. Spinel
    # refuses a class body's closure that calls a method without a receiver,
    # and cannot run a stored block with another `self`, so the application
    # loads the rewritten file (gen/lifted/**, gen/concerns/**) in place of
    # the one in app/, and every scanner reads that one: it sees names only.
    #
    # The contract, for any class body (a controller's, a concern's, a
    # model's):
    #
    # - `lift(file, source, macros)`: `file` is the path a refusal names,
    #   `macros` an Array of LiftRule, one per kind of declaration. For a
    #   model: `LiftRule.new(%w[after_create_commit before_save], %w[* & if
    #   unless], :self)`, `LiftRule.new(%w[validates], %w[if unless], :self)`.
    # - What a rule has no slot for is refused (`only: -> { }`), and so is a
    #   closure inside another expression, unless the rule leaves those
    #   (rule_leaves), which is what a model's validations need: an
    #   application's validator gets its options as they are written. Closures
    #   of declarations no rule names stay as they are (`scope :x, -> { }`).
    # - A closure is `-> { }`, `->(x) { }`, `-> do end`, `lambda { }`, `proc
    #   { }`, `Proc.new { }` or a trailing block, on one or several lines.
    #   The declaration starts a line, in the class body, in a block of it
    #   (`included do`) or in a class method; those of an instance method are
    #   not declarations.
    # - `with_options ... do` is taken apart whatever the macros: its options
    #   go to each declaration in it that does not give them.
    # - The body is kept as written, comments and heredocs included. A
    #   parameter that is the object becomes a local set to `self`, the one of
    #   an :argument rule the method's, an :around rule's second one the
    #   method's block. `next` in the closure's own body becomes `return`.
    #   Where the class is `self` (rule_values, :each), `self` and the class's
    #   methods called without a receiver get the class's name.
    # - Refused, with file and line, as nothing a method can do: a local of
    #   the code around the closure, `break`, `it` and `_1`, a condition's
    #   `next value`, more parameters than the declaration gives.
    # - The answer's lift_source has every line where it was. lift_text adds
    #   the methods right before their class's `end`, private;
    #   line_origins has the file's line of each of its lines.
    # - lift_changed? is false when there was nothing to do; lift_text is
    #   then the source, and the file is loaded from app/.
    # - A method's name has its declaration, line and class in it, so that
    #   neither a parent's, a subclass's nor a concern's can meet it.
    class ClosureLift
      CONDITIONS = %w[if unless].freeze
      # The options of rule_values that are a text.
      VALUE_TEXTS = %w[message too_short too_long wrong_length].freeze
      # What a method made from another name of the object adds to it.
      MADE_AFTER = %w[_changed? _was _change _will_change! _before_last_save _in_database _change_to_be_saved
                      _previously_changed? _previously_was _previous_change _before_type_cast _came_from_user? ? !
                      ].freeze
      MADE_BEFORE = %w[saved_change_to_ will_save_change_to_ restore_ clear_ build_ create_ reload_ reset_ regenerate_
                       authenticate_].freeze
      WITH_OPTIONS = "with_options"
      # Words that are no method of the object: Ruby's keywords, and what
      # Kernel gives every body and no class defines anew. A name such as
      # `format`, `p` or `sleep` may be a column's or a method's, and is
      # Kernel's in the method made as well.
      RUBY_WORDS = %w[if unless while until case when in then else elsif end do begin rescue ensure retry return next
                      break redo yield self nil true false and or not super defined? def class module for lambda proc
                      raise throw catch loop binding block_given? caller it _1 _2 _3 _4 _5 _6 _7 _8 _9 __method__ require
                      __dir__ __FILE__ __LINE__ __ENCODING__].freeze
      # What makes methods of the object by the names it is given.
      NAMED = %w[attr_accessor attr_reader attr_writer attribute has_many has_one belongs_to has_and_belongs_to_many
                 has_one_attached has_many_attached has_rich_text has_secure_token store_accessor delegate alias_method
                 alias_attribute define_method].freeze
      # The class methods of a model a block may call bare, which are none of
      # a record's.
      CLASS_CALLS = %w[all where find find_by find_by! create create! exists? pluck ids delete_all destroy_all
                       update_all insert_all upsert_all find_each find_or_create_by find_or_create_by! new count first
                       last order limit offset joins includes distinct sum average minimum maximum select none
                       table_name column_names name transaction].freeze
      # Kernel's methods that take no receiver: in a block with a parameter
      # they do not ask for the record, unless it has the name.
      KERNEL_CALLS = %w[puts print p pp putc printf format sprintf sleep rand srand warn gets select system spawn fork
                        exec exit exit! abort at_exit test trap open].freeze
      # The letters of %w[...] and its like.
      PERCENTS = %w[w i s q W I Q r x].freeze
      NOT_STATEMENTS = %w[if unless while until case begin def class module end return for self super yield].freeze

      # @param file [String] the path refusals name
      # @param source [String]
      # @param macros [Array<LiftRule>]
      # @param object_names [Array<String>] names the object answers beside those of the file
      # @param class_names [Array<String>] the same of its class
      # @param known_names [Array<String>] the methods every object has, which its class may have as well
      # @return [LiftResult]
      # @raise [ArgumentError] "<file>:<line>: ..." for what cannot be lifted
      def self.lift(file, source, macros, object_names = Array.new(0) { "" }, class_names = Array.new(0) { "" },
                    known_names = Array.new(0) { "" })
        return unchanged(source) unless worth_reading?(source, macros)

        names = Array.new(0) { "" }
        first = ClosureLift.new(file, source, macros, object_names, class_names, known_names)
        first.lift_closures(names)
        text = first.edited
        methods = first.lifted
        # One with_options at a time, the outermost first: a nested one gets
        # the outer one's options as any other declaration does.
        while text.include?(WITH_OPTIONS)
          pass = ClosureLift.new(file, text, macros)
          break unless pass.expand_first_with_options

          text = pass.edited
        end
        return unchanged(source) if text == source

        with_methods(file, text, methods)
      end

      # The names of the methods a file gives its class, or with `of_class`
      # false its object.
      def self.names_in(file, source, of_class)
        ClosureLift.new(file, source, no_rules).names_of_file(of_class)
      end

      # An empty list of rules, and of methods (a new Array each call): the
      # one place that spells the element type out for the compiler.
      def self.no_rules
        Array.new(0) { LiftRule.new([""], [""], :self) }
      end

      def self.no_methods
        Array.new(0) { LiftedMethod.new("", "", "", "", 0, 0, "", 0) }
      end

      def self.unchanged(source)
        LiftResult.new(false, source, no_methods, source, Array.new(0) { 0 })
      end

      # Whether the source has a declaration and something to lift at all.
      def self.worth_reading?(source, macros)
        return false if !CodeView.of(source).unclosed.empty?
        return true if source.include?(WITH_OPTIONS)

        blocks = source.include?("{") || source.include?("do")
        macros.each do |rule|
          next unless blocks || rule.rule_slots.include?("object")

          rule.rule_macros.each { |name| return true if source.include?(name) }
        end
        false
      end

      # lift_text: `text` with each class's methods before its `end`.
      def self.with_methods(file, text, methods)
        out = +""
        origins = Array.new(0) { 0 }
        text.lines.each_with_index do |line, n|
          own = no_methods
          methods.each { |m| own << m if m.lifted_owner_end == n + 1 }
          unless own.empty?
            pad = " " * (SourceText.indent_of(line) + 2)
            out << "\n#{pad}private\n"
            origins << own[0].lifted_line
            origins << own[0].lifted_line
          end
          own.each { |m| add_method(file, m, pad.to_s, out, origins) }
          out << line
          origins << n + 1
        end
        LiftResult.new(true, text, methods, out, origins)
      end

      def self.add_method(file, method, pad, out, origins)
        out << "\n#{pad}# #{ControllerScan.app_path(file)}:#{method.lifted_line} (#{method.lifted_macro})\n"
        params = method.lifted_params == "" ? "" : "(#{method.lifted_params})"
        out << "#{pad}def #{method.lifted_name}#{params}\n"
        3.times { origins << method.lifted_line }
        method.lifted_body.lines.each_with_index do |line, k|
          out << line
          origins << method.lifted_body_line + k
        end
        out << "#{pad}end\n"
        origins << method.lifted_line
        nil
      end

      attr_reader :lifted

      def initialize(file, source, macros, object_names = Array.new(0) { "" }, class_names = Array.new(0) { "" },
                     known_names = Array.new(0) { "" })
        @file = file
        @known_names = known_names
        # The full names of the modules read so far.
        @modules = Array.new(0) { "" }
        @object_names = object_names
        @class_names = class_names
        @macros = macros
        @tokens = LiftTokens.of(file, source)
        @lifted = ClosureLift.no_methods
        @edit_froms = Array.new(0) { 0 }
        @edit_tos = Array.new(0) { 0 }
        @edit_texts = Array.new(0) { "" }
        # The parameters of the with_options blocks: `o.before_action :a`.
        @receivers = Array.new(0) { "" }
        # The first token of the last endless class method's body.
        @endless_body = -1
      end

      # Lifts every closure of the file; `names` collects the methods' names.
      def lift_closures(names)
        places = Array.new(0) { LiftPlace.new("", 0, 0, false, Array.new(0) { "" }) }
        i = 0
        refuse_unmatched if @tokens.fault_line > 0
        while i < @tokens.token_words.size
          places.pop while !places.empty? && places.last.place_end >= 0 && i >= places.last.place_end
          i = read_at(i, places, names)
        end
        nil
      end

      # A file whose classes and blocks gen cannot match up has none lifted:
      # refused when a declaration has a closure.
      def refuse_unmatched
        @tokens.token_words.size.times do |i|
          next unless @tokens.starts_line?(i)

          at = declaration_at(i)
          next if at < 0

          k = at + 1
          k += 1 until ["\n", "", "{", "do", "->", "lambda", "proc"].include?(word(k))
          next if word(k) == "\n" || word(k) == ""

          refuse(line_at(at), "gen cannot make a method of this block: what line #{@tokens.fault_line} opens or " \
                              "closes has no counterpart it finds")
        end
        nil
      end

      # The source with the edits made, every line where it was: what a cut
      # leaves of its last line moves up to its first.
      def edited
        raw = @tokens.raw_chars
        out = +""
        owed = 0
        at = 0
        k = 0
        while at < raw.size || k < @edit_froms.size
          if k < @edit_froms.size && at >= @edit_froms[k]
            out << @edit_texts[k].to_s
            while at < @edit_tos[k]
              owed += 1 if raw[at] == "\n"
              at += 1
            end
            k += 1
          else
            if raw[at] == "\n" && owed > 0
              out << ("\n" * owed)
              owed = 0
            end
            out << raw[at].to_s
            at += 1
          end
        end
        out << ("\n" * owed) if owed > 0
        out
      end

      # Takes the first with_options block of a class body apart; false when
      # there is none.
      def expand_first_with_options
        at = first_with_options
        return false if at < 0

        call = call_at(at)
        line = line_at(at)
        self_at = word(at - 1) == "." ? at - 2 : at
        unless @tokens.starts_line?(self_at)
          refuse(line, "gen reads with_options only at the start of a line of its own in the class body")
        end
        if call.call_block < 0
          refuse(line, "gen reads with_options only with a block: with_options only: :show do ... end")
        end
        keys = Array.new(0) { "" }
        texts = Array.new(0) { "" }
        call.call_args.each do |arg|
          if arg.arg_key == "" || arg.arg_key == "*"
            refuse(line, "gen reads the options of with_options only where they are written out: with_options only: " \
                         ":show, if: :admin? do")
          end
          keys << arg.arg_key
          texts << plain_text(arg.arg_from, arg.arg_to)
        end
        open = call.call_block
        close = @tokens.close_of(open)
        if line_at(open) == line_at(close) || !@tokens.starts_line?(close) || !ends_line?(close)
          refuse(line, "write the block of with_options over several lines, a declaration on each and the end alone " \
                       "on the last")
        end
        params = Array.new(0) { "" }
        body = read_pipes(open, params, line)
        cut_lines(line, line_at(body))
        add_options(body, close, params.empty? ? "" : params[0].to_s, keys, texts)
        cut_lines(line_at(close), line_at(close))
        true
      end

      # The names of the methods the file gives the class (`def self.x`,
      # those of `class << self` and `class_methods do`, scopes), or with
      # `of_class` false those it gives the object.
      def names_of_file(of_class)
        names = Array.new(0) { "" }
        class_until = -1
        @tokens.token_words.each_with_index do |w, k|
          singleton = (w == "class" && word(k + 1) == "<<") || (w == "module" && word(k + 1) == "ClassMethods") ||
                      (w == "do" && word(k - 1) == "class_methods")
          class_until = [class_until, @tokens.close_of(k)].max if singleton
          if w == "def"
            own = def_of_class?(k)
            names << word(own ? k + 3 : k + 1) if of_class == (own || k < class_until)
          elsif w == "scope"
            i = word(k + 1) == "(" ? k + 2 : k + 1
            names << word(i + 1) if of_class && word(i) == ":"
          elsif w == "alias" && @tokens.keyword?(k) && of_class == (k < class_until)
            names << word(word(k + 1) == ":" ? k + 2 : k + 1)
          elsif NAMED.include?(w) && own_statement?(k) && of_class == (k < class_until)
            i = k + 1
            i += 1 if word(i) == "("
            prefix = w == "delegate" ? delegate_prefix(i) : ""
            # attr_writer :x makes `x=` alone.
            suffix = w == "attr_writer" ? "=" : ""
            names_listed(i).each { |name| names << "#{prefix}#{name}#{suffix}" }
          end
        end
        names
      end

      private

      # Whether the `def` at token k names what it is a method of: `self`, or
      # the class (`def Post.x`).
      def def_of_class?(k)
        word(k + 2) == "." && (word(k + 1) == "self" || ConcernMethods.constant?(word(k + 1)))
      end

      # Whether token k starts a statement, `private`'s argument included
      # (`private attr_reader :x`).
      def own_statement?(k)
        return true if @tokens.starts_line?(k) || word(k - 1) == ";"

        i = word(k - 1) == "(" ? k - 2 : k - 1
        %w[private protected public].include?(word(i)) && (@tokens.starts_line?(i) || word(i - 1) == ";")
      end

      # The names among a call's arguments from token i on, up to the first
      # that is none: `:a, :b`, `%i[a b]`, `*%i[a b]`, `[:a, :b]`.
      def names_listed(i)
        names = Array.new(0) { "" }
        loop do
          i += 1 while [",", "*", "[", "]", "\n"].include?(word(i)) && !(word(i) == "\n" && @tokens.ends_statement?(i))
          if word(i) == ":" && @tokens.joined?(i)
            names << word(i + 1)
            i += 2
          elsif word(i) == "%" && %w[i I w W].include?(word(i + 1)) && @tokens.close_of(i + 2) > i
            last = @tokens.close_of(i + 2)
            from = @tokens.to_of(i + 2)
            @tokens.raw_chars[from, @tokens.from_of(last) - from].join.split.each { |name| names << name }
            i = last + 1
          else
            return names
          end
        end
      end

      def refuse(line, why)
        msg = "#{@file}:#{line}: #{why}"
        raise ArgumentError, msg
      end

      def word(i) = @tokens.word(i)

      def line_at(i) = @tokens.line_of(@tokens.from_of(i))

      # Notes an edit, in the order of the source; of two at one offset the
      # first noted comes first.
      def edit(from, to, text)
        k = @edit_froms.size
        k -= 1 while k > 0 && @edit_froms[k - 1] > from
        @edit_froms.insert(k, from)
        @edit_tos.insert(k, to)
        @edit_texts.insert(k, text)
        nil
      end

      # Blanks whole lines, their ends kept.
      def cut_lines(first, last)
        line = first
        while line <= last
          from = @tokens.line_start(line)
          to = from
          to += 1 while to < @tokens.raw_chars.size && @tokens.raw_chars[to] != "\n"
          edit(from, to, "")
          line += 1
        end
        nil
      end

      # The source of tokens from..to on one line, without comments.
      def plain_text(from, to)
        text = @tokens.plain_chars[@tokens.from_of(from), @tokens.to_of(to) - @tokens.from_of(from)].join
        out = Array.new(0) { "" }
        text.lines.each { |line| out << line.strip unless line.strip == "" }
        out.join(" ")
      end

      # Whether only the line's end follows token i.
      def ends_line?(i) = word(i + 1) == "\n" || word(i + 1) == ""

      # Reads the token i of a class body and answers the next one to read.
      def read_at(i, places, names)
        w = word(i)
        return i + 1 if w == "\n"

        if (w == "class" || w == "module") && @tokens.keyword?(i) && @tokens.close_of(i) >= 0
          return open_class(i, places)
        end
        return read_def(i, places) if w == "def" && @tokens.keyword?(i)
        return i + 1 if places.empty?
        # The parameters of a lambda, `->(user = nil) {`, are none of the
        # class body's locals.
        return @tokens.close_of(i + 1) + 1 if w == "->" && word(i + 1) == "(" && @tokens.close_of(i + 1) > i

        note_local(i, places.last)
        if (w == "do" || w == "{") && @tokens.close_of(i) >= 0
          params = block_locals(i)
          place = places.last
          places << LiftPlace.new(place.place_owner, @tokens.close_of(i), place.place_owner_end,
                                  place.place_class_level || word(i - 1) == "class_methods",
                                  place.place_locals + params)
          return i + 1
        end
        unless @tokens.starts_line?(i) || i == @endless_body
          refuse_passed_over(i, places.last)
          return i + 1
        end

        at = declaration_at(i)
        at < 0 ? i + 1 : read_declaration(at, places.last, names)
      end

      # The token of the declaration a statement at i calls (after `self.` or
      # a with_options block's parameter), -1 when it calls none.
      def declaration_at(i)
        at = i
        at += 2 if word(i + 1) == "." && (word(i) == "self" || @receivers.include?(word(i)))
        name = word(at)
        return -1 unless name == WITH_OPTIONS || !rule_for(name).nil?
        return at if word(at + 1) == "{" || word(at + 1) == "do" || word(at + 1) == "(" || @tokens.label?(at + 1)

        # A local or a call without arguments (`layout = x`, `layout`).
        name = name.delete_suffix("!")
        code = "#{name} #{plain_text(at + 1, at + 1)}"
        code = "#{name} ::" if word(at + 1) == "::"
        code = "#{name} *x" if word(at + 1) == "*" || word(at + 1) == "**"
        code = "#{name} [" if word(at + 1) == "["
        Unread.macro_at(code, [name]) == "" ? -1 : at
      end

      # Refuses the declaration the token i calls anywhere but at the start
      # of a line (after a `;`, in a block's braces) when a closure of it
      # needs the object: read_at lifts none there.
      def refuse_passed_over(i, place)
        w = word(i)
        rule = rule_for(w)
        return nil if rule.nil? || @tokens.label?(i)

        before = word(i - 1)
        if before == "." || before == "&."
          return nil unless word(i - 2) == "self" || @receivers.include?(word(i - 2))
        elsif !@tokens.keyword?(i)
          return nil
        end
        return nil if declaration_at(i) < 0 || !left_to_lift?(call_at(i), rule, place)

        refuse(line_at(i), "gen reads #{w} only at the start of a line of its own in the class body")
      end

      # Whether a call has a closure that read_declaration would lift.
      def left_to_lift?(call, rule, place)
        call.call_args.each do |arg|
          next unless closures_in?(arg.arg_from, arg.arg_to)

          return true if !rule.rule_leaves || rule.rule_slots.include?(arg.arg_key) || !rule.rule_values.empty?
        end
        return false if call.call_block < 0

        return true if rule.rule_slots.include?("&")

        rule.rule_slots.include?("&self") && needs_self?(call.call_block, place, rule)
      end

      def rule_for(name)
        @macros.each { |rule| return rule if rule.rule_macros.include?(name) }
        nil
      end

      # Enters `class X`, `module X` or `class << self`.
      def open_class(i, places)
        close = @tokens.close_of(i)
        if word(i + 1) == "<<"
          return i + 1 if places.empty?

          place = places.last
          places << LiftPlace.new(place.place_owner, close, place.place_owner_end, true, Array.new(0) { "" })
          return i + 2
        end
        k = i + 1
        name = +""
        while SourceText.word_char?(word(k)[0, 1].to_s) || word(k) == "::"
          name << word(k)
          k += 1
          break unless @tokens.joined?(k - 1)
        end
        owner = name
        unless places.empty? || places.last.place_owner == ""
          owner = "#{places.last.place_owner}::#{name}"
        end
        @modules << owner if word(i) == "module"
        places << LiftPlace.new(owner, close, close, false, Array.new(0) { "" })
        # `class X < Y; ...; end` and the superclass are not declarations.
        k += 1 while word(k) != "\n" && word(k) != ";" && word(k) != "" && k < close
        k
      end

      # An instance method is passed over; a class method is read as the
      # class body is, its parameters among the locals.
      def read_def(i, places)
        close = @tokens.close_of(i)
        endless = close < 0 ? @tokens.endless_at(i) : -1
        own = def_of_class?(i)
        if places.empty? || !(own || places.last.place_class_level)
          return close + 1 if close >= 0

          return endless < 0 ? i + 1 : statement_end(endless + 1)
        end
        k = own ? i + 3 : i + 1
        locals = Array.new(0) { "" }
        if word(k + 1) == "("
          k = read_params(k + 1, locals)
        elsif endless < 0
          k = read_bare_params(k, locals)
        end
        place = places.last
        if endless >= 0
          places << LiftPlace.new(place.place_owner, statement_end(endless + 1), place.place_owner_end, false, locals)
          @endless_body = endless + 1
          return endless + 1
        end
        places << LiftPlace.new(place.place_owner, close, place.place_owner_end, false, locals)
        k + 1
      end

      # The names of a method's parameters in the parentheses token i opens;
      # answers the token closing them.
      def read_params(i, locals)
        close = @tokens.close_of(i)
        k = i
        while k < close
          w = word(k)
          if k == i || w == ","
            n = k + 1
            n += 1 while word(n) == "\n" || word(n) == "*" || word(n) == "**" || word(n) == "&"
            locals << word(n) if SourceText.word_char?(word(n)[0, 1].to_s)
          elsif w == ";"
            # What follows are the block's own locals, `->(a; found) { }`.
            break
          end
          k = w != "(" && @tokens.close_of(k) > k ? @tokens.close_of(k) : k + 1
        end
        close
      end

      # The same of `def self.guard role, **options`; answers the last token
      # before the line's end.
      def read_bare_params(name_at, locals)
        k = name_at
        until word(k + 1) == "\n" || word(k + 1) == ";" || word(k + 1) == ""
          if k == name_at || word(k) == ","
            n = k + 1
            n += 1 while word(n) == "*" || word(n) == "**" || word(n) == "&"
            locals << word(n) if local_name?(word(n))
          end
          k = k != name_at && @tokens.close_of(k) > k ? @tokens.close_of(k) : k + 1
        end
        k
      end

      # Notes a local the class body assigns at token i.
      def note_local(i, place)
        LiftLocals.bound_at(@tokens, i).each { |w| place.place_locals << w unless place.place_locals.include?(w) }
        nil
      end

      def local_name?(w) = LiftLocals.name?(w)

      # The token after the statement token i is in.
      def statement_end(i)
        k = i
        while k < @tokens.token_words.size
          return k if word(k) == ";" || (word(k) == "\n" && @tokens.ends_statement?(k))

          k = @tokens.close_of(k) > k ? @tokens.close_of(k) + 1 : k + 1
        end
        k
      end

      # The call whose name is token `at`.
      def call_at(at)
        paren = word(at + 1) == "(" && @tokens.joined?(at)
        return paren_call(at) if paren

        k = at + 1
        last = at
        block = -1
        while k < @tokens.token_words.size
          w = word(k)
          break if w == ";" || (w == "\n" && @tokens.ends_statement?(k))
          break if %w[if unless while until rescue and or end].include?(w) && @tokens.keyword?(k)

          if (w == "do" && @tokens.keyword?(k)) || (w == "{" && k == at + 1)
            block = k
            break
          end
          closure = closure_at(k)
          if !closure.nil? && !(word(closure.closure_open) == "do" && word(k) != "->")
            last = closure.closure_close
          elsif @tokens.close_of(k) > k
            last = @tokens.close_of(k)
          elsif w != "\n"
            last = k
          end
          k = last > k ? last + 1 : k + 1
        end
        after = block < 0 ? k : @tokens.close_of(block) + 1
        LiftCall.new(at, split_args(at + 1, last), block, false, last, after)
      end

      def paren_call(at)
        close = @tokens.close_of(at + 1)
        block = close + 1
        block = -1 unless word(block) == "{" || (word(block) == "do" && @tokens.keyword?(block))
        after = block < 0 ? close + 1 : @tokens.close_of(block) + 1
        LiftCall.new(at, split_args(at + 2, close - 1), block, true, close, after)
      end

      # The arguments of tokens from..to, split at the commas between them.
      def split_args(from, to)
        args = Array.new(0) { LiftArg.new("", 0, 0, 0) }
        start = from
        k = from
        while k <= to
          if word(k) == ","
            add_arg(args, start, k - 1)
            start = k + 1
          end
          closure = closure_at(k)
          if !closure.nil?
            k = closure.closure_close + 1
          elsif @tokens.close_of(k) > k
            k = @tokens.close_of(k) + 1
          else
            k += 1
          end
        end
        add_arg(args, start, to)
        args
      end

      def add_arg(args, from, to)
        from += 1 while from <= to && (word(from) == "\n" || word(from) == "\\")
        to -= 1 while to >= from && word(to) == "\n"
        return nil if from > to

        key = ""
        value = from
        if @tokens.label?(from)
          key = word(from)
          value = from + 2
        elsif word(from) == ":" && word(from + 2) == "=>"
          key = word(from + 1)
          value = from + 3
        elsif word(from + 1) == "=>"
          key = word(from)
          value = from + 2
        elsif word(from) == "*" || word(from) == "**" || word(from) == "&"
          key = "*"
        end
        value += 1 while word(value) == "\n"
        args << LiftArg.new(key, from, to, value)
        nil
      end

      # The closure token k begins, nil when it begins none.
      def closure_at(k)
        w = word(k)
        params = Array.new(0) { "" }
        if w == "->"
          open = k + 1
          if word(open) == "("
            open = read_params(open, params) + 1
          else
            while SourceText.word_char?(word(open)[0, 1].to_s) && word(open) != "do"
              params << word(open)
              open += 1
              open += 1 if word(open) == ","
            end
          end
          return nil if @tokens.close_of(open) < 0

          return LiftClosure.new(k, open, open + 1, @tokens.close_of(open), params)
        end
        open = k + 1
        if w == "Proc" && word(k + 1) == "." && word(k + 2) == "new"
          open = k + 3
        elsif w != "lambda" && w != "proc"
          return nil
        end
        return nil if word(k - 1) == "." || @tokens.label?(k)
        return nil unless (word(open) == "{" || word(open) == "do") && @tokens.close_of(open) >= 0

        body = pipes(open, params)
        LiftClosure.new(k, open, body, @tokens.close_of(open), params)
      end

      # The parameters after the `{` or `do` token `open`, without the block's
      # own locals (`|post; found|`); answers the first token of the body.
      def pipes(open, params)
        return open + 2 if word(open + 1) == "||"
        return open + 1 unless word(open + 1) == "|"

        k = open + 2
        name = +""
        own = false
        while word(k) != "|" && word(k) != "" && word(k) != "\n"
          own = true if word(k) == ";"
          if own
            k += 1
            next
          elsif word(k) == ","
            params << name
            name = +""
          else
            name << word(k)
          end
          k += 1
        end
        params << name unless name == ""
        k + 1
      end

      # Every name among the parameters of the block token `open` opens, those
      # of `|(a, b), *c|` too.
      def block_locals(open)
        names = Array.new(0) { "" }
        return names unless word(open + 1) == "|"

        k = open + 2
        while word(k) != "|" && word(k) != ""
          names << word(k) if local_name?(word(k)) && ["|", ",", "(", "*", "**", "&", ";", "\n"].include?(word(k - 1))
          k += 1
        end
        names
      end

      # The locals of its own a lambda names after its parameters,
      # `->(a; found) { }`.
      def lambda_locals(closure)
        names = Array.new(0) { "" }
        k = closure.closure_from + 1
        return names unless word(k) == "("

        own = false
        while k < closure.closure_open
          own = true if word(k) == ";"
          names << word(k) if own && local_name?(word(k))
          k += 1
        end
        names
      end

      # Lifts the closures of the declaration at token `at`; answers the
      # token to read next.
      def read_declaration(at, place, names)
        macro = word(at)
        block = call_at(at)
        options = macro == WITH_OPTIONS
        rule = options ? LiftRule.new([WITH_OPTIONS], CONDITIONS, :self) : rule_for(macro)
        block.call_args.each { |arg| lift_argument(arg, rule, macro, place, names) }
        return note_receiver(block) if options

        lift_block(block, rule, macro, place, names) if block.call_block >= 0
        # Nothing else on the statement is a declaration.
        block.call_next
      end

      # Reads on inside a with_options block.
      def note_receiver(call)
        return call.call_next if call.call_block < 0

        params = Array.new(0) { "" }
        pipes(call.call_block, params)
        @receivers << params[0].to_s unless params.empty?
        call.call_block
      end

      def closures_in?(from, to)
        k = from
        while k <= to
          return true unless closure_at(k).nil?

          k += 1
        end
        false
      end

      def lift_argument(arg, rule, macro, place, names)
        if arg.arg_key == "" && rule.rule_slots.include?("object") && object?(arg)
          return lift_object(arg, rule, macro, place, names)
        end
        return nil unless closures_in?(arg.arg_from, arg.arg_to)

        line = line_at(arg.arg_from)
        slot = arg.arg_key == "" ? "*" : arg.arg_key
        return lift_nested(arg, rule, macro, place, names) if rule.rule_leaves && !rule.rule_slots.include?(slot)

        taken = rule.rule_slots.include?(slot) || (slot != "*" && rule.rule_slots.include?("**"))
        unless taken && arg.arg_key != "*"
          where = arg.arg_key == "" ? "as an argument" : "in #{arg.arg_key}:"
          refuse(line, "gen makes no method of a lambda #{where} of #{macro}; write a method and give its name")
        end
        closure = closure_at(arg.arg_value)
        if !closure.nil? && closure.closure_close == arg.arg_to
          lift_closure(closure, rule, macro, slot, place, names)
          return nil
        end
        # `before_action (-> { })`, the space making them no call's.
        if word(arg.arg_value) == "(" && @tokens.close_of(arg.arg_value) == arg.arg_to
          closure = closure_at(arg.arg_value + 1)
          if !closure.nil? && closure.closure_close == arg.arg_to - 1
            name = method_of(closure, rule, macro, slot, place, names)
            edit(@tokens.from_of(arg.arg_value), @tokens.to_of(arg.arg_to), ":#{name}")
            return nil
          end
        end
        list = CONDITIONS.include?(slot) && word(arg.arg_value) == "[" && @tokens.close_of(arg.arg_value) == arg.arg_to
        found = list
        if list
          split_args(arg.arg_value + 1, arg.arg_to - 1).each do |item|
            closure = closure_at(item.arg_value)
            if !closure.nil? && closure.closure_close == item.arg_to
              lift_closure(closure, rule, macro, slot, place, names)
            elsif closures_in?(item.arg_from, item.arg_to)
              found = false
            end
          end
        end
        return nil if found

        refuse(line, "gen makes a method of a lambda only where #{macro} takes it whole (#{slot == "*" ? "" : "#{slot}: "}" \
                     "-> { ... }), not inside another expression")
      end

      # The conditions and the values in an option's Hash: `presence: { if:
      # -> { } }`, `inclusion: { in: ->(post) { } }`; or a value itself.
      def lift_nested(arg, rule, macro, place, names)
        return lift_value(arg, rule, macro, place, names) if rule.rule_values.include?(arg.arg_key)
        return nil unless word(arg.arg_value) == "{" && @tokens.close_of(arg.arg_value) == arg.arg_to

        split_args(arg.arg_value + 1, arg.arg_to - 1).each do |item|
          lift_argument(item, rule, macro, place, names) if CONDITIONS.include?(item.arg_key)
          next unless rule.rule_values.include?("#{arg.arg_key}.#{item.arg_key}")

          lift_value(item, rule, macro, place, names)
        end
        nil
      end

      # A closure that answers an option's value; one inside another
      # expression is left to the reader of the line.
      def lift_value(arg, rule, macro, place, names)
        from = arg.arg_value
        to = arg.arg_to
        if word(from) == "(" && @tokens.close_of(from) == to
          from += 1
          to -= 1
        end
        closure = closure_at(from)
        return nil if closure.nil? || closure.closure_close != to

        gives = VALUE_TEXTS.include?(arg.arg_key) ? :message : :value
        name = method_of(closure, rule, macro, arg.arg_key, place, names, gives)
        edit(@tokens.from_of(arg.arg_value), @tokens.to_of(arg.arg_to), ":#{name}")
      end

      # Whether the argument is `Audit`, `Checks::Audit` or `Audit.new(...)`.
      def object?(arg)
        k = arg.arg_from
        k += 1 if word(k) == "::"
        first = word(k)[0, 1].to_s
        return false unless first >= "A" && first <= "Z"

        k += 2 while word(k + 1) == "::" && k + 2 <= arg.arg_to
        return true if k == arg.arg_to
        return false unless word(k + 1) == "." && word(k + 2) == "new"

        k + 2 == arg.arg_to || (word(k + 3) == "(" && @tokens.close_of(k + 3) == arg.arg_to)
      end

      # `before_save Audit.new` as a method that calls its before_save with
      # the object (after_create_commit's calls after_commit, as Rails does).
      def lift_object(arg, rule, macro, place, names)
        line = line_at(arg.arg_from)
        owner_line = line_at(place.place_owner_end)
        called = macro.end_with?("_commit") ? "#{macro.split("_")[0]}_commit" : macro
        called = macro if macro == "before_commit"
        around = rule.rule_gives == :around
        body = "#{plain_text(arg.arg_from, arg.arg_to)}.#{called}(self#{around ? ", &around" : ""})"
        pad = " " * (@tokens.indent_on(owner_line) + 4)
        name = unused_name(macro, "*", line, place.place_owner, names)
        @lifted << LiftedMethod.new(place.place_owner, name, around ? "&around" : "", "#{pad}#{body}\n", line, line,
                                    macro, owner_line)
        edit(@tokens.from_of(arg.arg_from), @tokens.to_of(arg.arg_to), ":#{name}")
      end

      def lift_closure(closure, rule, macro, slot, place, names)
        name = method_of(closure, rule, macro, slot, place, names)
        edit(@tokens.from_of(closure.closure_from), @tokens.to_of(closure.closure_close), ":#{name}")
      end

      # A trailing block: its name goes after the positional arguments, or
      # under the rule's option at the end.
      def lift_block(call, rule, macro, place, names)
        line = line_at(call.call_block)
        if word(call.call_last) == "lambda" || word(call.call_last) == "proc"
          refuse(line, "Ruby gives this do ... end to #{macro}, not to #{word(call.call_last)}; write -> do ... end")
        end
        return nil if rule.rule_slots.include?("&self") && !needs_self?(call.call_block, place, rule)
        unless rule.rule_slots.include?("&") || rule.rule_slots.include?("&self")
          return nil if rule.rule_leaves

          refuse(line, "#{macro} takes no block")
        end
        # Left a block, which sees the locals around it.
        return nil if rule.rule_gives == :each && reads_outer?(call.call_block, place)

        option = rule.rule_block_option
        call.call_args.each do |arg|
          next if option == "" || arg.arg_key != option

          refuse(line, "#{macro} is given both #{option}: and a block; keep one")
        end
        params = Array.new(0) { "" }
        body = pipes(call.call_block, params)
        closure = LiftClosure.new(call.call_block, call.call_block, body, @tokens.close_of(call.call_block), params)
        name = method_of(closure, rule, macro, "&", place, names)
        # ActiveSupport's set_callback runs the block of a line before its
        # names, a controller's callbacks after them.
        first = option == "" && (rule.rule_slots.include?("&self") || macro == "validate")
        insert_argument(call, option == "" ? ":#{name}" : "#{option}: :#{name}", option == "", first)
        # `before_action() { }` keeps its parentheses.
        edit(@tokens.to_of(call.call_last), @tokens.to_of(closure.closure_close), "")
      end

      # Whether the body of the block that token `open` opens needs the object
      # as `self`: it reads `self` or an `@x`, or calls a method without a
      # receiver that is none of Ruby's own. One with a parameter may call the
      # class's methods and Kernel's so and keep the class as `self`. It is
      # refused when the object has the name of the class's method too, when
      # it needs the object for something else, and when gen finds the name on
      # neither.
      def needs_self?(open, place, rule)
        close = @tokens.close_of(open)
        given = block_locals(open)
        return true if given.empty? && reads_in_text?(open, close)
        # method_params refuses it.
        params = Array.new(0) { "" }
        pipes(open, params)
        return true if params.size > (rule.rule_gives == :around ? 2 : 1)

        sets = text_sets(@tokens.from_of(open), text_stop(open, close))
        free = free_names(open, close, place.place_locals + given + sets)
        return !free.empty? if given.empty?

        own = names_of_file(true) + @class_names + CLASS_CALLS
        theirs = names_of_file(false) + @object_names
        # The first name that both have.
        unsure = ""
        unsure_line = 0
        lost = -1
        # What needs the object, "" for nothing, and the first call of a
        # method that only the class has.
        needed = ""
        call = ""
        call_line = 0
        free.each do |k|
          case owner_of(word(k), own, theirs)
          when :both
            unsure_line = line_at(k) if unsure == ""
            unsure = word(k) if unsure == ""
          when :class
            call_line = line_at(k) if call == ""
            call = word(k) if call == ""
          when :object then needed = word(k) if needed == ""
          when :nobody then lost = k if lost < 0 && !of_defined?(k)
          end
        end
        # The `#{...}` of the heredocs.
        names = place.place_locals + given + sets + locals_in(open, close)
        text_reads(@tokens.from_of(open), text_stop(open, close)).each do |at|
          w = text_word(at)
          next if names.include?(w) || (!w.start_with?("@") && w != "self" && RUBY_WORDS.include?(w))

          whose = owner_of(w, own, theirs)
          if whose == :class
            call_line = @tokens.line_of(at) if call == ""
            call = w if call == ""
          elsif whose == :both
            unsure_line = @tokens.line_of(at) if unsure == ""
            unsure = w if unsure == ""
          elsif whose == :nobody
            next if defined_in_text?(at)

            refuse_unknown(@tokens.line_of(at), line_at(open), w, given[0].to_s, place)
          elsif whose == :object
            needed = w if needed == ""
          end
        end
        refuse_mixed(open, call_line, call, needed, given[0].to_s, place) if needed != "" && call != ""
        refuse_unsure(open, unsure_line, unsure, given[0].to_s, place) if unsure != "" && needed == ""
        refuse_unknown(line_at(lost), line_at(open), word(lost), given[0].to_s, place) if lost >= 0
        needed != ""
      end

      # Whose method a name without a receiver is, `own` being the class's
      # names and `theirs` the object's: :class, :object, :both, :kernel, or
      # :nobody when gen finds it nowhere.
      def owner_of(name, own, theirs)
        return :object if name.start_with?("@") || name == "self"
        return theirs.include?(name) ? :both : :class if own.include?(name)
        return :object if theirs.include?(name)
        return :kernel if KERNEL_CALLS.include?(name)

        @known_names.include?(name) || made_from?(name, theirs) ? :object : :nobody
      end

      # Whether the name is one made from another of `names`: title_changed?,
      # build_author, comment_ids.
      def made_from?(name, names)
        MADE_AFTER.each { |tail| return true if name.end_with?(tail) && names.include?(name.delete_suffix(tail)) }
        return true if name.end_with?("_ids") && names.include?(Inflector.pluralize(name.delete_suffix("_ids")))

        MADE_BEFORE.each do |head|
          next unless name.start_with?(head)

          base = name.delete_prefix(head)
          return true if names.include?(base) || names.include?(base.delete_suffix("?"))
        end
        false
      end

      # The tokens between open and close that are `self`, an `@x` or a
      # method called without a receiver, `names` being the locals outside.
      def free_names(open, close, names)
        found = Array.new(0) { 0 }
        names = names.dup
        # The locals so far, each with the token its scope ends at.
        ends = Array.new(names.size) { close }
        open_blocks = [close]
        k = open + 1
        while k < close
          w = word(k)
          open_blocks.pop while open_blocks.size > 1 && k > open_blocks.last
          if w == "%" && @tokens.joined?(k) && PERCENTS.include?(word(k + 1)) && @tokens.close_of(k + 2) > k
            # %w[a b]: words, no names; the others may have a `#{...}`.
            k = %w[w i s q].include?(word(k + 1)) ? @tokens.close_of(k + 2) + 1 : k + 2
            next
          end
          if w == "do" || w == "{" || w == "->"
            inner = closure_at(k)
            last = inner.nil? ? @tokens.close_of(k) : inner.closure_close
            given = inner.nil? ? block_locals(k) : inner.closure_params + lambda_locals(inner)
            given.each do |name|
              names << name
              ends << last
            end
            open_blocks << last if last > k && (w != "{" || word(k + 1) == "|")
          else
            LiftLocals.bound_at(@tokens, k).each do |name|
              names << name
              ends << open_blocks.last.to_i
            end
          end
          own = w.start_with?("@") || (w == "self" && @tokens.keyword?(k))
          found << k if own || (bare_name?(k) && !local_at?(names, ends, w, k))
          k += 1
        end
        found
      end

      # The locals that the code between open and close assigns.
      def locals_in(open, close)
        names = Array.new(0) { "" }
        k = open + 1
        while k < close
          w = word(k)
          names.concat(LiftLocals.bound_at(@tokens, k))
          names.concat(block_locals(k)) if w == "do" || w == "{"
          k += 1
        end
        names
      end

      # The names in a closure whose `self` is the class, as cuts for body_of:
      # the class's methods and `self` get the class's name. Refuses what only
      # the object has, and what gen finds on neither.
      def class_cuts(closure, macro, place, froms, tos, texts)
        given = closure.closure_params
        owner = @modules.include?(place.place_owner) ? "self.class" : place.place_owner
        own = names_of_file(true) + @class_names + CLASS_CALLS
        theirs = names_of_file(false) + @object_names
        last = closure.closure_close
        sets = text_sets(@tokens.from_of(closure.closure_body), @tokens.from_of(last))
        free_names(closure.closure_body - 1, last, place.place_locals + given + sets).each do |k|
          w = word(k)
          whose = w == "self" ? :class : owner_of(w, own, theirs)
          whose = :class if whose == :both
          next if whose == :kernel || (whose == :nobody && of_defined?(k))

          refuse_of_object(line_at(k), macro, w, given) if whose == :object
          refuse_unknown(line_at(k), line_at(closure.closure_open), w, given[0].to_s, place) if whose == :nobody
          froms << @tokens.from_of(k)
          tos << (w == "self" ? @tokens.to_of(k) : @tokens.from_of(k))
          texts << (w == "self" ? owner : "#{owner}.")
        end
        names = given + sets + locals_in(closure.closure_open, last)
        text_reads(@tokens.from_of(closure.closure_body), @tokens.from_of(last)).each do |at|
          w = text_word(at)
          next if names.include?(w) || (!w.start_with?("@") && w != "self" && RUBY_WORDS.include?(w))
          whose = owner_of(w, own, theirs)
          next if whose == :kernel || (whose == :nobody && defined_in_text?(at))

          refuse(@tokens.line_of(at), "#{w} in the text of this block of #{macro} has no receiver; write the " \
                                      "record's name or the class's before it")
        end
        nil
      end

      def refuse_of_object(line, macro, name, given)
        param = given.empty? ? "record" : given[0].to_s
        hint = "the record is the block's parameter"
        hint = "write ->(#{param}) { #{param}.#{name} }, whose parameter is the record" if given.empty?
        hint = "write #{param}.#{name}" if !given.empty? && !name.start_with?("@")
        refuse(line, "#{name} in this block of #{macro} is the record's, and `self` there is the class; #{hint}")
      end

      # Whether the block reads a local of the code around it.
      def reads_outer?(open, place)
        given = block_locals(open)
        k = open + 1
        while k < @tokens.close_of(open)
          w = word(k)
          return true if place.place_locals.include?(w) && !given.include?(w) && bare_name?(k) && word(k - 1) != "."

          k += 1
        end
        false
      end

      # A name that gen finds neither on the object nor on the class.
      def refuse_unknown(line, block_line, name, given, place)
        param = given == "" ? "record" : given
        owner = "#{class_words(place, param)}.#{name}"
        refuse(line, "gen finds #{name} in this block (line #{block_line}) neither on the record nor on the class; " \
                     "write #{param}.#{name} for the record's, or #{owner} for the class's")
      end

      # The class, as code in the block can write it: a concern has none of its
      # own.
      def class_words(place, param)
        @modules.include?(place.place_owner) ? "#{param}.class" : place.place_owner
      end

      def local_at?(names, ends, name, at)
        names.each_with_index { |n, i| return true if n == name && at <= ends[i] }
        false
      end

      def refuse_unsure(open, line, name, given, place)
        refuse(line, "#{name} in this block (line #{line_at(open)}) is a method of the class and one of the " \
                     "record; write #{given}.#{name} for the record's, or #{class_words(place, given)}.#{name} for the class's")
      end

      # A block that calls a method only the class has, and needs the object.
      def refuse_mixed(open, line, call, needed, given, place)
        own = needed.start_with?("@") || needed == "self" ? "" : "write #{given}.#{needed}, or "
        refuse(line, "#{call} in this block (line #{line_at(open)}) is a method of the class, and #{needed} there is " \
                     "the record's; #{own}write #{class_words(place, given)}.#{call}")
      end

      # Whether a heredoc opened between tokens open and close has a
      # `#{...}`, whose names are no tokens.
      def reads_in_text?(open, close)
        lines = @tokens.raw_chars.join.lines
        (line_at(open)..text_last(open, close)).any? do |n|
          @tokens.text_line?(n) && lines[n - 1].to_s.include?("\#{")
        end
      end

      # The last line of the block's code and text: the text of a heredoc
      # that the block's last line opens is below it.
      def text_last(open, close)
        last = line_at(close)
        k = close - 1
        k -= 1 while k > open && line_at(k) == last && !heredoc_at?(k)
        if k > open && line_at(k) == last
          last += 1 while @tokens.text_line?(last + 1)
        end
        last
      end

      # The offset after that line.
      def text_stop(open, close)
        last = text_last(open, close)
        last >= @tokens.line_count ? @tokens.raw_chars.size : @tokens.line_start(last + 1)
      end

      # The name at the offset `at`, with its `@`, `?` or `!`.
      def text_word(at)
        raw = @tokens.raw_chars
        out = +""
        k = at
        k -= 1 while k > 0 && raw[k - 1] == "@"
        while k < raw.size && (raw[k] == "@" || SourceText.word_char?(raw[k].to_s))
          out << raw[k].to_s
          k += 1
        end
        mark = raw[k].to_s
        out << mark if (mark == "?" || mark == "!") && raw[k + 1] != "="
        out
      end

      def heredoc_at?(k)
        (word(k) == "<<~" || word(k) == "<<-" || (word(k) == "<<" && heredoc_tag?(k + 1))) && @tokens.joined?(k)
      end

      # Whether token k is a name written without a receiver.
      def bare_name?(k)
        w = word(k)
        return false unless local_name?(w) && @tokens.keyword?(k)
        return false if ["def", "alias"].include?(word(k - 1)) || word(k - 1) == "::"
        return false if LiftLocals.flags?(@tokens, k)

        !RUBY_WORDS.include?(w)
      end

      # The locals that the `#{...}` of the heredocs between the offsets set.
      def text_sets(at, stop)
        raw = @tokens.raw_chars
        text_reads(at, stop).select { |k| raw[k, 200].join.match?(/\A[a-z_]\w*\s*(?:\|\||&&|[-+*\/|])?=(?![=~>])/) }
                            .map { |k| SourceText.word_at(raw[k, 200].join, 0) }.uniq
      end

      # of_defined? for the name at the offset `at` of a heredoc.
      def defined_in_text?(at)
        from = [at - 20, 0].max
        @tokens.raw_chars[from, at - from].join.match?(/defined\?[ (]*\z/)
      end

      # Whether token k is what a `defined?` asks about.
      def of_defined?(k) = word(k - 1) == "defined?" || (word(k - 1) == "(" && word(k - 2) == "defined?")

      # What the `prefix:` of the delegate whose arguments start at token i
      # puts before each name: "owner_" for `to: :owner, prefix: true`.
      def delegate_prefix(i)
        to = ""
        prefix = ""
        until word(i) == "" || (word(i) == "\n" && @tokens.ends_statement?(i))
          if @tokens.label?(i)
            value = word(i + 2) == ":" ? word(i + 3) : word(i + 2)
            to = value if word(i) == "to"
            prefix = value if word(i) == "prefix"
          end
          i += 1
        end
        prefix = to if prefix == "true"
        prefix == "" || prefix == "false" || prefix == "nil" ? "" : "#{prefix}_"
      end

      # Writes an argument into a call: after the positional ones (before
      # them with `first`), or last (but before a splat, which may give the
      # same option, and a block argument).
      def insert_argument(call, text, positional, first = false, joined = false)
        before = first ? 0 : call.call_args.size
        call.call_args.each_with_index do |arg, k|
          next if before < call.call_args.size

          before = k if arg.arg_key == "*" && word(arg.arg_from) != "*"
          before = k if positional && arg.arg_key != "" && arg.arg_key != "*"
        end
        if before < call.call_args.size
          at = @tokens.from_of(call.call_args[before].arg_from)
          edit(at, at, "#{text}, ")
        elsif before > 0
          at = @tokens.to_of(call.call_args[before - 1].arg_to)
          edit(at, at, ", #{text}")
        elsif call.call_paren
          at = @tokens.to_of(call.call_at + 1)
          edit(at, at, text)
        else
          at = @tokens.to_of(call.call_at)
          edit(at, at, joined ? text : " #{text}")
        end
        nil
      end

      # Adds the LiftedMethod of a closure, given what `gives` says (the
      # rule's own for :rule); answers its name.
      def method_of(closure, rule, macro, slot, place, names, gives = :rule)
        line = line_at(closure.closure_from)
        condition = CONDITIONS.include?(slot)
        gives = rule.rule_gives if gives == :rule
        gives = :self if condition
        gives = :argument if slot == "wait"
        check_shape(closure, macro, line)
        owner_line = line_at(place.place_owner_end)
        if !@tokens.starts_line?(place.place_owner_end) || owner_line == line
          refuse(line, "gen makes a method of this block only in a class whose `end` is on a line of its own")
        end
        locals = Array.new(0) { "" }
        params = method_params(closure, gives, macro, line, locals)
        check_locals(closure, place, macro)
        froms = Array.new(0) { 0 }
        tos = Array.new(0) { 0 }
        texts = Array.new(0) { "" }
        class_cuts(closure, macro, place, froms, tos, texts) if [:value, :message, :each].include?(gives)
        body = body_of(closure, condition, macro, line, froms, tos, texts)
        first = line_at(closure.closure_open)
        # A body below its opening line starts on the next one.
        if body.start_with?("\n")
          body = body[1, body.size - 1].to_s
          first += 1
        end
        pad = " " * (@tokens.indent_on(owner_line) + 4)
        body = "#{pad}#{body.lstrip}" unless first > line_at(closure.closure_open)
        body = "#{body.rstrip}\n"
        body = "" if body.strip == ""
        head = +""
        locals.each { |local| head << "#{pad}#{local} = self\n" if names_word?(body, local) }
        name = unused_name(macro, slot, line, place.place_owner, names)
        @lifted << LiftedMethod.new(place.place_owner, name, params, "#{head}#{body}", line,
                                    first - head.count("\n"), macro, owner_line)
        name
      end

      def unused_name(macro, slot, line, owner, names)
        what = CONDITIONS.include?(slot) ? "#{macro}_#{slot}" : macro
        tail = Inflector.underscore(owner).split("/").join("__")
        what = what.delete("!")
        name = "#{what}_l#{line}__#{tail}"
        k = 2
        while names.include?(name)
          name = "#{what}_l#{line}_#{k}__#{tail}"
          k += 1
        end
        names << name
        name
      end

      # Refuses a block whose `end` is not where the eye looks for it: a
      # sign that its lines were not read as Ruby reads them.
      def check_shape(closure, macro, line)
        last = line_at(closure.closure_close)
        return nil if last == line_at(closure.closure_open) || word(closure.closure_close) != "end"

        indent = @tokens.indent_on(last)
        aligned = indent == @tokens.indent_on(line_at(closure.closure_open)) ||
                  indent == @tokens.indent_on(statement_line(closure.closure_from))
        return nil if aligned && @tokens.starts_line?(closure.closure_close)

        refuse(line, "write the `end` of this block of #{macro} on a line of its own, at the indentation of the line " \
                     "that opens it")
      end

      # The line the statement of token i starts on.
      def statement_line(i)
        k = i
        k -= 1 while k > 0 && !@tokens.starts_line?(k)
        line_at(k)
      end

      # The parameters of the method, the closure's others in `locals`.
      def method_params(closure, gives, macro, line, locals)
        return own_params(closure) if gives == :own

        given = closure.closure_params
        most = { self: 1, around: 2, argument: 2, pair: 2, nothing: 0, value: 1, message: 2, each: 3 }.fetch(gives, 0)
        given.each do |name|
          next if name != "" && SourceText.word_at(name, 0) == name && !(name[0, 1] >= "0" && name[0, 1] <= "9")

          refuse(line, "gen reads only plain names as the parameters of a block of #{macro} (got #{name})")
        end
        if given.size > most
          takes = ["no parameter", "one parameter", "two parameters", "three parameters"][most].to_s
          refuse(line, "a block of #{macro} takes #{takes} here (got #{given.join(", ")})")
        end
        if gives == :message && given.size < 2 && word(closure.closure_from) != "proc" &&
           word(closure.closure_from) != "Proc"
          refuse(line, "Rails calls the lambda of a message with the record and a Hash (model:, attribute:, value:, " \
                       "count:); write ->(record, data) { ... }")
        end
        if gives == :message || gives == :each
          locals << given[0].to_s unless given.empty?
          rest = Array.new(0) { "" }
          (gives == :each ? %w[_attribute _value] : %w[_data]).each_with_index do |name, k|
            rest << (given.size > k + 1 && given[k + 1] != "_" ? given[k + 1].to_s : name)
          end
          return rest.join(", ")
        end
        return "" if given.empty?

        if gives == :argument
          locals << given[0] if given.size == 2
          return given.last.to_s
        end
        locals << given[0]
        return given[1].to_s if gives == :pair && given.size == 2

        given.size == 2 ? "&#{given[1]}" : ""
      end

      # The parameters of an :own closure as the file has them.
      def own_params(closure)
        from = closure.closure_from + 1
        to = closure.closure_open - 1
        if word(closure.closure_open + 1) == "|"
          from = closure.closure_open + 1
          to = closure.closure_body - 1
        end
        return "" if to < from || word(closure.closure_open + 1) == "||"

        text = plain_text(from, to)
        text.start_with?("(") || text.start_with?("|") ? text[1, text.size - 2].to_s : text
      end

      # Refuses a local of the code around: a method cannot see it.
      def check_locals(closure, place, macro)
        k = closure.closure_body
        while k < closure.closure_close
          w = word(k)
          outer = place.place_locals.include?(w) && !closure.closure_params.include?(w) &&
                  word(k - 1) != "." && word(k - 1) != "&." && !(word(k - 1) == ":" && @tokens.joined?(k - 1)) &&
                  !@tokens.label?(k) && !(word(k + 1) == "(" && @tokens.joined?(k))
          refuse_outer(line_at(k), macro, w) if outer
          k += 1
        end
        check_texts(closure, place, macro)
      end

      def refuse_outer(line, macro, name)
        refuse(line, "this block of #{macro} reads #{name}, a local of the code around it, which the method gen makes " \
                     "of the block cannot; write a method, or keep the value in a constant")
      end

      # check_locals for the `#{...}` of the block's heredocs, and `it` and
      # `_1` there.
      def check_texts(closure, place, macro)
        raw = @tokens.raw_chars
        text_reads(@tokens.from_of(closure.closure_body), @tokens.from_of(closure.closure_close)).each do |at|
          name = SourceText.word_at(raw[at, 80].join, 0)
          next if raw[at - 1] == "@" || "(?!".include?(raw[at + name.size].to_s)

          line = @tokens.line_of(at)
          mine = closure.closure_params.include?(name)
          refuse_outer(line, macro, name) if place.place_locals.include?(name) && !mine
          next unless closure.closure_params.empty? && (name == "it" || name == "_1")

          refuse(line, "name the parameter of this block of #{macro} (#{name} is not read)")
        end
        nil
      end

      # The offsets, from `at` to `stop`, of the names without a receiver in
      # the `#{...}` of the heredocs there (after its `@` for an @x), the
      # parameters of the blocks in it left out.
      def text_reads(at, stop)
        found = Array.new(0) { 0 }
        # Those parameters, each with how much was open where it is one.
        locals = Array.new(0) { "" }
        depths = Array.new(0) { 0 }
        raw = @tokens.raw_chars
        # What is open in the text: "#" a `#{`, "{" a brace in one, or the
        # quote of a String in one.
        open = Array.new(0) { "" }
        while at < stop
          if open.empty? && !@tokens.text_line?(@tokens.line_of(at))
            line = @tokens.line_of(at) + 1
            at = line > @tokens.line_count ? stop : @tokens.line_start(line)
            next
          end
          ch = raw[at].to_s
          quoted = !open.empty? && (open.last == "\"" || open.last == "'")
          if open.empty? || quoted
            if ch == "\\"
              at += 2
            elsif ch == "#" && raw[at + 1] == "{" && (open.empty? || open.last == "\"")
              open << "#"
              at += 2
            else
              open.pop if quoted && ch == open.last
              at += 1
            end
            next
          end
          open << ch if ch == "{" || ch == "\"" || ch == "'"
          open.pop if ch == "}"
          while !depths.empty? && depths.last > open.size
            depths.pop
            locals.pop
          end
          if ch == "|" && opens_params?(at)
            at += 1
            text = +""
            while at < stop && raw[at] != "|"
              text << raw[at].to_s
              at += 1
            end
            text.scan(/[a-z_]\w*/).each do |name|
              locals << name.to_s
              depths << open.size
            end
            at += 1
            next
          end
          before = raw[at - 1].to_s
          if !SourceText.word_char?(ch) || SourceText.word_char?(before)
            at += 1
            next
          end
          from = at
          at += 1 while at < stop && SourceText.word_char?(raw[at].to_s)
          next if ".:$".include?(before) || (raw[at] == ":" && raw[at + 1] != ":")

          name = raw[from, at - from].join
          found << from if before == "@" || (local_name?(name) && !locals.include?(name))
        end
        found
      end

      # Whether the `|` at the offset `at` of a text opens a block's
      # parameters.
      def opens_params?(at)
        raw = @tokens.raw_chars
        k = at - 1
        k -= 1 while k > 0 && raw[k] == " "
        raw[k] == "{" || (raw[k] == "o" && raw[k - 1] == "d" && !SourceText.word_char?(raw[k - 2].to_s))
      end

      # The closure's body as the method's: as written, `next` of its own
      # level a `return`, and `texts` in the places of froms...tos.
      def body_of(closure, condition, macro, line, froms, tos, texts)
        first = closure.closure_body
        last = closure.closure_close
        refuse_late_heredoc(closure, macro, line)
        raw = @tokens.raw_chars
        k = first
        while k < last
          w = word(k)
          if w == "next" && @tokens.keyword?(k)
            if condition && !["\n", ";", "if", "unless", "end", "}"].include?(word(k + 1))
              refuse(line_at(k), "`next` with a value in a condition of #{macro} is not read; write the condition as " \
                                 "one expression, or a method")
            end
            i = 0
            i += 1 while i < froms.size && froms[i] < @tokens.from_of(k)
            froms.insert(i, @tokens.from_of(k))
            tos.insert(i, @tokens.to_of(k))
            texts.insert(i, "return")
          elsif (w == "break" || w == "redo") && @tokens.keyword?(k)
            refuse(line_at(k), "`#{w}` cannot leave this block of #{macro}; write next")
          elsif closure.closure_params.empty? && unnamed_param?(k)
            refuse(line_at(k), "name the parameter of this block of #{macro} (#{w} is not read)")
          end
          k = next_own(k)
        end
        out = +""
        at = @tokens.to_of(first - 1)
        froms.each_with_index do |from, i|
          out << raw[at, from - at].join << texts[i].to_s
          at = tos[i]
        end
        out << raw[at, @tokens.from_of(last) - at].join
        out
      end

      # The token after k in the same block: a nested block, lambda, loop or
      # method is stepped over, an `if` or a bracket is not.
      def next_own(k)
        closure = closure_at(k)
        return closure.closure_close + 1 unless closure.nil?

        close = @tokens.close_of(k)
        return k + 1 if close < 0

        w = word(k)
        return close + 1 if %w[do while until for def class module].include?(w)
        return close + 1 if w == "{"

        k + 1
      end

      # `it` or `_1`, a parameter of the block that has none written.
      def unnamed_param?(k)
        w = word(k)
        return true if w.size == 2 && w.start_with?("_") && w[1, 1] >= "1" && w[1, 1] <= "9"

        w == "it" && @tokens.keyword?(k) && !SourceText.word_char?(word(k + 1)[0, 1].to_s) && word(k + 1) != "=" &&
          word(k + 1) != "("
      end

      # A heredoc opened on the block's last line has its text below the
      # block's end, where the method would not find it.
      def refuse_late_heredoc(closure, macro, line)
        last = line_at(closure.closure_close)
        k = closure.closure_close - 1
        while k >= closure.closure_body && line_at(k) == last
          if heredoc_at?(k)
            refuse(line, "the text of the heredoc is below the end of this block of #{macro}; write the block as do ... " \
                         "end over several lines")
          end
          k -= 1
        end
        nil
      end

      def heredoc_tag?(k)
        first = word(k)[0, 1].to_s
        first == "\"" || first == "'" || (first >= "A" && first <= "Z")
      end

      # Whether `text` has the word (a heredoc's too, so it may only be text).
      def names_word?(text, name)
        at = text.index(name)
        until at.nil?
          before = at.zero? ? "" : text[at - 1, 1].to_s
          return true if !SourceText.word_char?(before) && SourceText.word_at(text, at) == name

          at = text.index(name, at + 1)
        end
        false
      end

      # The first with_options a class body (not an instance method) calls.
      def first_with_options
        found = -1
        places = Array.new(0) { LiftPlace.new("", 0, 0, false, Array.new(0) { "" }) }
        i = 0
        while i < @tokens.token_words.size && found < 0
          places.pop while !places.empty? && places.last.place_end >= 0 && i >= places.last.place_end
          starts = @tokens.starts_line?(i) || word(i - 1) == ";" || i == @endless_body
          at = !places.empty? && starts ? declaration_at(i) : -1
          if at >= 0 && word(at) == WITH_OPTIONS
            found = at
          elsif word(i) == "def" || word(i) == "class" || word(i) == "module" || !places.empty?
            i = step_over(i, places)
          else
            i += 1
          end
        end
        found
      end

      # read_at without lifting.
      def step_over(i, places)
        w = word(i)
        if (w == "class" || w == "module") && @tokens.keyword?(i) && @tokens.close_of(i) >= 0
          return open_class(i, places)
        end
        return read_def(i, places) if w == "def" && @tokens.keyword?(i)

        i + 1
      end

      # read_pipes: pipes for a with_options block, one parameter at most.
      def read_pipes(open, params, line)
        body = pipes(open, params)
        refuse(line, "the block of with_options takes one parameter") if params.size > 1
        unless word(body) == "\n"
          refuse(line, "write the block of with_options over several lines, a declaration on each")
        end
        body
      end

      # Gives each declaration of a with_options block the options it does
      # not have. With a parameter only `param.declaration` gets them.
      def add_options(from, to, param, keys, texts)
        if param == ""
          add_to_bare(from, to, Array.new(0) { "" }, keys, texts)
        else
          add_to_named(from, to, param, keys, texts)
        end
      end

      # The `param.declaration` lines of tokens from...to, those in an `if`
      # or a nested with_options with a parameter of its own included.
      def add_to_named(from, to, param, keys, texts)
        i = from
        while i < to
          unless word(i) == param && !(word(i - 1) == "." || word(i - 1) == "&.") && !@tokens.label?(i) &&
                 !(word(i - 1) == ":" && @tokens.joined?(i - 1))
            inner = inner_options(i)
            if inner >= 0
              call = call_at(inner)
              names = Array.new(0) { "" }
              pipes(call.call_block, names) if call.call_block >= 0
              # Its own `param` hides this one.
              if names.include?(param)
                i = call.call_next
                next
              end
              refuse_named(call, param) if call.call_block >= 0 && names.empty?
            end
            i += 1
            next
          end
          unless word(i + 1) == "." && @tokens.starts_line?(i)
            refuse(line_at(i), "gen reads #{param}, with_options' parameter, only at the start of a line: " \
                               "#{param}.before_action :name")
          end
          edit(@tokens.from_of(i), @tokens.from_of(i + 2), "")
          give_options(i + 2, keys, texts)
          i += 2
        end
        nil
      end

      # Whether token i is with_options at the start of a statement, or after
      # a parameter there: its token, else -1.
      def inner_options(i)
        return -1 unless word(i) == WITH_OPTIONS && !@tokens.label?(i)
        return i if @tokens.starts_line?(i)

        word(i - 1) == "." && @tokens.starts_line?(i - 2) ? i : -1
      end

      # In a nested with_options without a parameter, the options of `param`
      # alone would go to its line; expanded, both would.
      def refuse_named(call, param)
        k = call.call_block + 1
        while k < @tokens.close_of(call.call_block)
          if word(k) == param && word(k + 1) == "." && @tokens.starts_line?(k)
            refuse(line_at(k), "gen does not read #{param}. inside another with_options that has no parameter; write " \
                               "the line outside it")
          end
          k += 1
        end
        nil
      end

      # The lines of a block without a parameter. In a nested with_options
      # that has one, the lines without it are still this block's; `inner`
      # is the parameters of those around.
      def add_to_bare(from, to, inner, keys, texts)
        i = from
        while i < to
          if word(i) == "\n" || word(i) == ";"
            i += 1
            next
          end
          at = i
          named = word(i + 1) == "." && inner.include?(word(i))
          at += 2 if named || (word(i) == "self" && word(i + 1) == ".")
          give_options(at, keys, texts) unless named
          call = call_at(at)
          if word(at) == WITH_OPTIONS && call.call_block >= 0
            names = Array.new(0) { "" }
            body = pipes(call.call_block, names)
            add_to_bare(body, @tokens.close_of(call.call_block), inner + names, keys, texts) unless names.empty?
          end
          i = statement_end(call.call_next)
        end
        nil
      end

      # Adds the options to the declaration at token `at`.
      def give_options(at, keys, texts)
        name = word(at)
        first = name[0, 1].to_s
        assigned = word(at + 1) == "=" || word(at + 1) == "||=" || word(at + 1) == "," || word(at + 1) == "."
        if NOT_STATEMENTS.include?(name) || !((first >= "a" && first <= "z") || first == "_") || assigned
          refuse(line_at(at), "gen takes with_options apart only around declarations, one a line " \
                              "(got #{plain_text(at, at)}); move this line out of the block")
        end
        call = call_at(at)
        given = Array.new(0) { "" }
        call.call_args.each { |arg| given << arg.arg_key }
        add = Array.new(0) { "" }
        keys.each_with_index { |key, k| add << texts[k].to_s unless given.include?(key) }
        insert_options(call, add.join(", ")) unless add.empty?
        nil
      end

      # Before a `**splat`, whose options win, as the ones given do.
      def insert_options(call, text)
        call.call_args.each do |arg|
          next unless arg.arg_key == "*" && word(arg.arg_from) != "*"

          at = @tokens.from_of(arg.arg_from)
          edit(at, at, "#{text}, ")
          return nil
        end
        # A block in braces takes its options in parentheses.
        braces = call.call_args.empty? && !call.call_paren && word(call.call_block) == "{"
        insert_argument(call, braces ? "(#{text})" : text, false, false, braces)
      end
    end
  end
end
