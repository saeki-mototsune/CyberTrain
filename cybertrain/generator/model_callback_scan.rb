require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # One callback line of a model file or of a concern: `before_save :a,
    # :b, if: :c`, `after_commit(on: :create) { |post| ... }` or
    # `skip_callback :save, :before, :a`. decl_event and decl_kind are what
    # the macro stands for (:save, :before); decl_names the methods it
    # names, decl_conditions those of its if: and unless:.
    class ModelCallbackDecl
      attr_reader :decl_file, :decl_line_number, :decl_macro, :decl_event, :decl_kind, :decl_names, :decl_conditions,
                  :decl_skip, :decl_required

      def initialize(file, line, macro, event, kind, names, conditions, skip, required)
        @decl_file = file
        @decl_line_number = line
        @decl_macro = macro
        @decl_event = event
        @decl_kind = kind
        @decl_names = names
        @decl_conditions = conditions
        @decl_skip = skip
        @decl_required = required
      end

      def self.none
        Array.new(0) do
          ModelCallbackDecl.new("", 0, "", :save, :before, Array.new(0) { "" }, Array.new(0) { "" }, false, true)
        end
      end
    end

    # What ModelCallbackScan reads of one file: its callback lines, the
    # methods it defines, the modules it includes, and whether it may get
    # methods gen cannot see (`delegate`, `define_method`).
    class ModelCallbackSource
      # source_deferred: the names an STI parent's callback lines give that
      # only its subclasses define (ModelValidation.check_callbacks);
      # source_deferred_conditions: those of its `validates` lines' if: and
      # unless:; source_queries: the names ending in `?` in the class body
      # and in the methods gen makes of its closures (`if: -> { title? }`);
      # source_supers: the methods that call super, and source_writers those
      # like `title=`, both with their `=`.
      attr_reader :source_supers, :source_writers
      attr_reader :source_decls, :source_methods, :source_includes, :source_deferred, :source_deferred_conditions,
                  :source_queries

      def initialize
        @source_deferred = Array.new(0) { "" }
        @source_deferred_conditions = Array.new(0) { "" }
        @source_queries = Array.new(0) { "" }
        @source_supers = Array.new(0) { "" }
        @source_writers = Array.new(0) { "" }
        @source_decls = ModelCallbackDecl.none
        @source_methods = Array.new(0) { "" }
        @source_includes = Array.new(0) { "" }
        @open = false
      end

      def open_source? = @open

      def open_source!
        @open = true
        nil
      end

      # Whether some line declares a callback of event.
      def declares_event?(event)
        @source_decls.any? { |d| !d.decl_skip && d.decl_event == event }
      end

      # Whether some line needs a generated hook.
      def names_methods?
        @source_decls.any? { |d| !(d.decl_names.empty? && d.decl_conditions.empty?) }
      end

      def merge_source(other)
        other.source_decls.each { |d| @source_decls << d }
        other.source_methods.each { |m| @source_methods << m unless @source_methods.include?(m) }
        other.source_includes.each { |m| @source_includes << m unless @source_includes.include?(m) }
        other.source_queries.each { |m| @source_queries << m unless @source_queries.include?(m) }
        other.source_supers.each { |m| @source_supers << m unless @source_supers.include?(m) }
        other.source_writers.each { |m| @source_writers << m unless @source_writers.include?(m) }
        @open = true if other.open_source?
        nil
      end
    end

    # Reads the callback macros of Cybertrain::Model as text. Their lines
    # run as they stand when the program loads (Model.before_save); gen
    # needs the names they give, for the generated run_callback, run_around
    # and callback_condition?, which Spinel has no `send` to replace.
    #
    # A line is read wherever it is: in the class body, under an `if`, in a
    # class method that declares callbacks. A name gen cannot read (a
    # lambda, `*NAMES`, a variable) raises ArgumentError with the file and
    # line.
    module ModelCallbackScan
      SKIP = "skip_callback"

      # Every macro of Cybertrain::Model that adds a line to its callbacks.
      NAMES = %w[before_validation after_validation before_save after_save around_save before_create after_create
                 around_create before_update after_update around_update before_destroy after_destroy around_destroy
                 after_touch after_find after_initialize after_commit after_create_commit after_update_commit
                 after_destroy_commit after_save_commit after_rollback before_commit skip_callback].freeze

      # Those that take on:.
      WITH_CONTEXT = %w[before_validation after_validation after_commit after_rollback before_commit].freeze

      EVENTS = %w[validation save create update destroy touch before_commit commit rollback find initialize].freeze

      # Calls in a class body that define the methods they name; a name gen
      # cannot read lets every name through (note_named_methods).
      NAMING_CALLS = %w[delegate define_method alias_method def_delegators def_delegator def_instance_delegator
                        def_instance_delegators].freeze

      # Calls in a class body that may give the model methods gen does not
      # see, so that a name nothing defines is let through.
      OPEN_CALLS = %w[delegate_missing_to extend class_eval class_exec module_eval instance_eval prepend].freeze

      # One of these calls, or an attr_reader, further along a line
      # (`%w[a b].each { |n| define_method(n) { 1 } }`), and one made
      # through `send` or on another receiver.
      INNER_NAMES = "attr_[a-z]+|delegate|delegate_missing_to|define_method|alias_method|extend|prepend|" \
                    "def_(?:instance_)?delegators?"
      INNER_CALL = /(?:\A|[^.:\w])(?:#{INNER_NAMES})(?:[\s(]|\z)/
      INNER_EVAL = /\b(?:class_eval|class_exec|module_eval|instance_eval)\b|\bsend[\s(]+:/
      INNER_INCLUDE = /[^.:\w]include[\s(]/

      # The module an `include` line names that gen cannot read.
      UNREAD_MODULE = "a module"

      # Whether the stripped code of a line calls one of the macros, which
      # adds a line to the class's callbacks.
      def self.callback_line?(code)
        text = code.start_with?("self.") ? code[5, code.size - 5].to_s : code
        name = SourceText.word_at(text, 0)
        return false unless NAMES.include?(name)

        rest = text[name.size, text.size - name.size].to_s.lstrip
        ["=", ".", "||", ","].none? { |mark| rest.start_with?(mark) }
      end

      # The macros that stand for a callback at their line with one of these
      # options, which a line further down may give.
      ASSOCIATIONS = /\A(?:has_many|has_one|belongs_to|delegated_type|with_options)\b/
      ASSOCIATION_CALLBACKS = /\b(?:dependent|default):/

      # Whether the lines of a concern's `included` body declare a callback:
      # with a macro, a has_secure_token (a before_create) or an association
      # that has one.
      def self.declares_callbacks?(lines)
        options = lines.any? { |line| line.match?(ASSOCIATION_CALLBACKS) }
        lines.any? do |line|
          text = line.strip
          callback_line?(text) || text.start_with?("has_secure_token") || (options && text.match?(ASSOCIATIONS))
        end
      end

      # Lines from..to (1-based) of a file.
      def self.scan_lines(file, view, from, to)
        out = ModelCallbackSource.new
        i = from - 1
        i = 0 if i < 0
        # The indents of the instance method and of the class methods' block
        # (`class << self`, `class_methods do`) the line is in, -1 for none.
        in_method = -1
        in_class_methods = -1
        # Whether that method is one gen made of a closure.
        in_lifted = false
        # Of a method of that block, -1 for none.
        in_singleton = -1
        method = ""
        while i < to && i < view.codes.size
          code = view.codes[i].to_s.strip
          indent = SourceText.indent_of(view.codes[i].to_s)
          if in_class_methods < 0
            note_methods(out, view, i, code)
          elsif in_singleton >= 0
            # A class method may give the class methods as it runs.
            out.open_source! if code.match?(INNER_CALL) || code.match?(INNER_EVAL) || code.match?(INNER_INCLUDE)
            in_singleton = -1 if indent <= in_singleton && SourceText.closing_end?(code)
          elsif SourceText.def_opens_body?(code)
            in_singleton = indent
          end
          if in_lifted || (in_method < 0 && !code.start_with?("def ")) || code.match?(ModelLift::RESERVED)
            note_queries(out, view.lines[i].to_s)
          end
          found = in_method < 0 ? code.match(/(?:\A|\s)def\s+([^\s(;=]+=?)/) : nil
          method = found[1].to_s unless found.nil?
          out.source_writers << method if !found.nil? && method.end_with?("=") && in_class_methods < 0
          if method != "" && in_class_methods < 0 && code.match?(/(?:\A|[^.:\w@])super\b(?!:)/)
            out.source_supers << method unless out.source_supers.include?(method)
          end
          if in_method >= 0
            in_lifted = false if indent <= in_method && SourceText.closing_end?(code)
            in_method = -1 if indent <= in_method && SourceText.closing_end?(code)
          elsif in_class_methods >= 0 && indent <= in_class_methods && SourceText.closing_end?(code)
            in_class_methods = -1
          elsif in_class_methods < 0 && (code.start_with?("class << self") || code.match?(/\Aclass_methods\s+do\b/))
            in_class_methods = indent unless SourceText.one_line_block?(code)
          elsif in_class_methods < 0 && SourceText.def_opens_body?(code) && !code.match?(/\Adef\s+(?:self|[A-Z]\w*)\./)
            in_method = indent
            in_lifted = code.match?(ModelLift::RESERVED)
          elsif callback_line?(code)
            last = view.statement_end(i)
            out.source_decls << decl_of(file, i + 1, view.text_of(i, last), view.code_of(i, last))
          else
            hidden = Unread.hidden_macro(code, NAMES, true)
            refuse(file, i + 1, Unread.hidden_text(hidden)) if hidden != "" && !code.start_with?("def ")
          end
          i += 1
        end
        out
      end

      def self.note_queries(out, line)
        return nil unless line.include?("?")

        line.scan(/\b([a-z_]\w*\?)/) do |found|
          name = found[0].to_s
          out.source_queries << name unless out.source_queries.include?(name)
        end
        nil
      end

      # The last line (1-based) of the module or class that opens on line
      # `first`.
      def self.closing_line(view, first)
        indent = SourceText.indent_of(view.codes[first - 1].to_s)
        i = first
        while i < view.codes.size
          code = view.codes[i].to_s
          return i + 1 if SourceText.indent_of(code) <= indent && SourceText.closing_end?(code.strip)

          i += 1
        end
        view.codes.size
      end

      # The methods a line defines: `def x` anywhere on it (`private def x`,
      # `memoize def x`), attr_reader and its kin.
      def self.note_methods(out, view, at, code)
        found = code.match(/(?:\A|[\s(;])def\s+([^\s(;=]+)/)
        out.source_methods << found[1].to_s if found
        word = SourceText.word_at(code, 0)
        if word.start_with?("attr_") || NAMING_CALLS.include?(word)
          note_named_methods(out, word, call_arguments(view, at, word))
        elsif word == "alias"
          found = code.match(/\Aalias\s+:?([^\s:]+)\s/)
          found ? out.source_methods << found[1].to_s : out.open_source!
        elsif word == "include"
          call_arguments(view, at, word).each { |part| out.source_includes << module_named(part) }
        elsif OPEN_CALLS.include?(word)
          out.open_source! unless code.match?(/\Aextend[\s(]+(::)?ActiveSupport::Concern\)?\z/)
        else
          out.open_source! if code.match?(INNER_CALL) || code.match?(INNER_EVAL)
          out.source_includes << UNREAD_MODULE if code.match?(INNER_INCLUDE)
        end
        nil
      end

      # The arguments, as written, of the call that starts the statement.
      def self.call_arguments(view, at, word)
        last = view.statement_end(at)
        text = view.text_of(at, last)
        code = view.code_of(at, last)
        from = arguments_from(code, word.size)
        to = arguments_end(code, from)
        split_arguments(text[from, to - from].to_s, code[from, to - from].to_s)
      end

      # The methods that attr_reader and its kin or one of NAMING_CALLS
      # defines. One that names them in a way gen does not read
      # (`*NAMES`, an interpolated name, `prefix:`) may define any.
      def self.note_named_methods(out, word, parts)
        names = Array.new(0) { "" }
        parts.each do |part|
          key = option_key(part)
          if key == ""
            found = part.match(/\A(?::|:?"|:?')([A-Za-z_]\w*[?!=]?)["']?\z/)
            names << (found ? found[1].to_s : "")
          elsif key == "prefix"
            names << ""
          end
        end
        case word
        when "define_method", "alias_method" then names = names[0, 1].to_a
        when "def_delegator", "def_instance_delegator" then names = [names.size > 1 ? names[names.size - 1] : ""]
        when "def_delegators", "def_instance_delegators" then names = names.size > 1 ? names[1, names.size].to_a : [""]
        end
        names.each { |name| name == "" ? out.open_source! : out.source_methods << name }
        nil
      end

      # The last segment of the module an argument of `include` names.
      def self.module_named(part)
        found = part.match(/\A(?:::)?(?:[A-Z]\w*::)*([A-Z]\w*)\z/)
        found ? found[1].to_s : UNREAD_MODULE
      end

      def self.refuse(file, line, why)
        raise ArgumentError, "#{file}:#{line}: #{why}"
      end

      # The event a macro stands for: :save of before_save, :commit of
      # after_create_commit.
      def self.event_of(macro)
        return :before_commit if macro == "before_commit"
        return :commit if macro.end_with?("_commit")

        macro[macro.index("_").to_i + 1, macro.size].to_s.to_sym
      end

      def self.kind_of(macro)
        return :before if macro.start_with?("before_")

        macro.start_with?("around_") ? :around : :after
      end

      # The declaration of a statement; without names for a block alone.
      def self.decl_of(file, line, text, code)
        if code.start_with?("self.")
          text = text[5, text.size - 5].to_s
          code = code[5, code.size - 5].to_s
        end
        macro = SourceText.word_at(code, 0)
        from = arguments_from(code, macro.size)
        to = arguments_end(code, from)
        rest = code[to, code.size - to].to_s
        hidden = Unread.hidden_macro(rest, NAMES, false)
        refuse(file, line, Unread.hidden_text(hidden)) if hidden != ""
        parts = split_arguments(text[from, to - from].to_s, code[from, to - from].to_s)
        skip = macro == SKIP
        event = skip ? :save : event_of(macro)
        kind = skip ? :before : kind_of(macro)
        names = Array.new(0) { "" }
        conditions = Array.new(0) { "" }
        required = true
        parts.each do |part|
          next if part == "" || (part.start_with?("&") && part.size > 1)

          key = option_key(part)
          if key == ""
            literal_names(file, line, macro, part).each { |name| names << name }
            next
          end
          value = option_value(part)
          case key
          when "if", "unless"
            condition_names(file, line, key, value).each { |name| conditions << name }
          when "prepend"
            refuse_option(file, line, macro, key) if skip
          when "on"
            refuse_option(file, line, macro, key) unless WITH_CONTEXT.include?(macro)
          when "raise"
            refuse_option(file, line, macro, key) unless skip
            required = value == "true"
          else refuse_option(file, line, macro, key)
          end
        end
        if skip
          event = names.empty? ? :none : names.shift.to_sym
          unless EVENTS.include?(event.to_s)
            refuse(file, line, "skip_callback takes the event first, one of #{EVENTS.map { |e| ":#{e}" }.join(", ")}: " \
                               "skip_callback :save, :before, :method")
          end
          kind = names.shift.to_sym if !names.empty? && %w[before after around].include?(names[0])
        end
        ModelCallbackDecl.new(file, line, macro, event, kind, names, conditions, skip, required)
      end

      # Where the arguments start: after the macro's "(" or its space.
      def self.arguments_from(code, at)
        code[at, 1] == "(" ? at + 1 : at
      end

      # Where they end: the matching ")" of a call with parentheses, else a
      # block (`do`, or a `{` that nothing comes before), a modifier `if` or
      # `unless`, a `;`, or the statement's end.
      def self.arguments_end(code, from)
        paren = from > 0 && code[from - 1, 1] == "("
        depth = 0
        seen = false
        i = from
        while i < code.size
          ch = code[i, 1].to_s
          if ch == ")" || ch == "]" || ch == "}"
            return i if depth == 0

            depth -= 1
          elsif ch == "(" || ch == "[" || ch == "{"
            return i if ch == "{" && !seen && !paren

            depth += 1
          elsif depth == 0 && !paren && (ch == ";" || modifier_at?(code, i))
            return i
          end
          seen = true unless ch == " "
          i += 1
        end
        code.size
      end

      def self.modifier_at?(code, at)
        return false unless code[at, 1] == " "

        word = SourceText.word_at(code, at + 1)
        return false unless %w[do if unless while until].include?(word)

        code[at + 1 + word.size, 1] != ":"
      end

      def self.split_arguments(text, code)
        parts = Array.new(0) { "" }
        depth = 0
        from = 0
        i = 0
        while i < code.size
          ch = code[i, 1].to_s
          if ch == "(" || ch == "[" || ch == "{"
            depth += 1
          elsif ch == ")" || ch == "]" || ch == "}"
            depth -= 1
          elsif ch == "," && depth == 0
            parts << text[from, i - from].to_s.strip
            from = i + 1
          end
          i += 1
        end
        parts << text[from, text.size - from].to_s.strip
        parts
      end

      # "if" of `if: :x`, `"if": :x` or `:if => :x`; "" for an argument that
      # is no option.
      def self.option_key(part)
        found = part.match(/\A(?::([a-z_]+)\s*=>|([a-z_]+):|"([a-z_]+)":)/)
        return "" unless found
        return "" if part[found[0].to_s.size, 1] == ":"

        "#{found[1]}#{found[2]}#{found[3]}"
      end

      def self.option_value(part)
        at = part.index("=>")
        at = at.nil? || !part.start_with?(":") ? part.index(":", 1).to_i + 1 : at + 2
        part[at, part.size - at].to_s.strip
      end

      # The names of one argument: `:a`, `"a"`, `*%i[a b]`, `*[:a, :b]`.
      def self.literal_names(file, line, macro, part)
        if part.start_with?("*") && !part.start_with?("**")
          list = literal_list(part[1, part.size - 1].to_s.strip)
          return list unless list.empty?
        end
        name = literal_name(part)
        return [name] if name != ""

        refuse(file, line, "#{macro} takes method names or a block, and gen cannot read #{part}: write a method of " \
                           "the model and name it (#{macro} #{macro == SKIP ? ":save, :before, " : ""}:my_method)")
      end

      # The names of an if: or unless: value.
      def self.condition_names(file, line, key, value)
        return Array.new(0) { "" } if value == "nil"

        name = value.start_with?(":") ? literal_name(value) : ""
        return [name] if name != ""

        list = literal_list(value)
        return list unless list.empty?

        refuse(file, line, "#{key}: takes a method name (a Symbol) or an Array of them, and gen cannot read #{value}: " \
                           "write a method of the model and name it (#{key}: :my_condition?)")
      end

      # The names of `[:a, :b]`, `%i[a b]` or `%w[a b]`; none for anything
      # else.
      def self.literal_list(text)
        out = Array.new(0) { "" }
        words = text.match(/\A%[iw][\[({<|!]([^\[\](){}<>|!#\\]*)[\])}>|!]\z/)
        if words
          words[1].to_s.split(" ").each { |word| out << word }
          return out
        end
        return out unless text.start_with?("[") && text.end_with?("]")

        inner = text[1, text.size - 2].to_s
        inner.split(",").each do |part|
          next if part.strip == ""

          name = literal_name(part.strip)
          return Array.new(0) { "" } if name == ""

          out << name
        end
        out
      end

      # The name of `:a`, `:a?`, `:"a"` or `"a"`; "" for anything else.
      def self.literal_name(text)
        found = text.match(/\A(?::([^\s"'#,.()\[\]{}:]+)|:?"([^\s"#\\]+)"|:?'([^\s'\\]+)')\z/)
        return "" unless found

        name = "#{found[1]}#{found[2]}#{found[3]}"
        name.match?(/\A[A-Za-z_][A-Za-z0-9_]*[?!]?\z/) || !name.ascii_only? ? name : ""
      end

      def self.refuse_option(file, line, macro, key)
        refuse(file, line, "#{macro} has no option #{key}:")
      end
    end
  end
end
