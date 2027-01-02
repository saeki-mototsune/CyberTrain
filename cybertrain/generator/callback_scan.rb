require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/closure_lift"
require "cybertrain/generator/query_rewrite"
require "cybertrain/generator/old_opening"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/model_scan"

module Cybertrain
  module Gen
    # One line of a controller, a concern's `included` block or a class
    # method that adds to a controller's callbacks or rescue handlers.
    #
    # decl_kind: "before", "after" or "around"; "limit" for a rate_limit,
    # http_basic_authenticate_with or allow_browser line; "rescue"; "etag",
    # which adds to neither list; or "call", a class method called in a class body, which may declare some
    # itself (decl_names is then its name). decl_skip: a skip_* line.
    # decl_options: the options as written ("only: [:show]", "**options").
    # decl_conditions: the methods of its if: and unless:. decl_within: the
    # class method it stands in, "" in the class body. decl_place: its file
    # and line, for a refusal. decl_text: the whole statement. decl_call and
    # decl_called_at: the class method through which a class body declares
    # it and the line of that call, "" for a line of the body itself.
    # decl_included_at: the `include` line that brings a concern's. maybe?:
    # whether it may not run as often as it is written: it has an `if`
    # modifier, or stands in an `if` or a loop.
    class CallbackDecl
      attr_reader :decl_macro, :decl_kind, :decl_skip, :decl_names, :decl_options, :decl_conditions, :decl_line,
                  :decl_place, :decl_within, :decl_text, :decl_call, :decl_called_at, :decl_included_at

      def initialize(decl_macro, decl_kind, decl_skip, decl_names, decl_options, decl_conditions, decl_line,
                     decl_place, decl_within, decl_text)
        @decl_macro = decl_macro
        @decl_kind = decl_kind
        @decl_skip = decl_skip
        @decl_names = decl_names
        @decl_options = decl_options
        @decl_conditions = decl_conditions
        @decl_line = decl_line
        @decl_place = decl_place
        @decl_within = decl_within
        @decl_text = decl_text
        @decl_call = ""
        @decl_called_at = ""
        @decl_included_at = ""
        @maybe = false
      end

      def maybe? = @maybe

      def note_maybe(maybe)
        @maybe = true if maybe
        nil
      end

      # Notes the call that declares it: the outermost one, so the first
      # noted stays.
      def note_call(name, place)
        return nil unless @decl_call == ""

        @decl_call = name
        @decl_called_at = place
        nil
      end

      def note_include(place)
        @decl_included_at = place
        nil
      end

      # The line of a class body that declares it.
      def decl_spot = @decl_called_at == "" ? @decl_place : @decl_called_at

      # Whether it is a before, after or around callback, or a skip of one.
      def decl_named?
        @decl_kind == "before" || @decl_kind == "after" || @decl_kind == "around"
      end

      # The same line as `call` declares it: with the call's options in
      # place of its `**` ones, and maybe not run where the call may not.
      def called_by(call)
        merged = Array.new(0) { "" }
        splat = false
        @decl_options.each do |text|
          if text.start_with?("**")
            splat = true
          else
            merged << text
          end
        end
        call.decl_options.each { |text| merged << text } if splat
        called = CallbackDecl.new(@decl_macro, @decl_kind, @decl_skip, @decl_names, merged, @decl_conditions,
                                  @decl_line, @decl_place, "", @decl_text)
        called.note_maybe(@maybe || call.maybe?)
        called.note_call(call.decl_call, call.decl_called_at) unless call.decl_call == ""
        called.note_call(call.decl_macro, call.decl_place)
        called
      end

      # The same line, brought in by the `include` at `place`.
      def included_at(place)
        copy = CallbackDecl.new(@decl_macro, @decl_kind, @decl_skip, @decl_names, @decl_options, @decl_conditions,
                                @decl_line, @decl_place, @decl_within, @decl_text)
        copy.note_maybe(@maybe)
        copy.note_call(@decl_call, @decl_called_at) unless @decl_call == ""
        copy.note_include(place)
        copy
      end
    end

    # Reads the declarations of a class body, an `included` block or a
    # `class_methods` one, a line at a time in order: which statement each
    # line starts and which method it stands in. An instance method's lines
    # hold none.
    class CallbackReader
      # `def x`, `def self.x`, with its visibility before it.
      METHOD = /\A(?:(?:private|protected|public|private_class_method)\s+)?def\s+(self\.)?([A-Za-z_]\w*[?!]?)?/
      SINGLETON = /\A\s*class\s*<<\s*self\b/
      LEAVES = /\b(?:return|next)\b/

      attr_reader :decls

      # @param class_methods [Boolean] whether a plain `def` is a class
      #   method's (`class_methods do`)
      def initialize(path, view, class_methods)
        @path = path
        @view = view
        @class_methods = class_methods
        @decls = CallbackScan.no_decls
        # The indentation of the open method and of `class << self`, -1
        # outside one, and the class method's name.
        @method_indent = -1
        @singleton_indent = -1
        @within = ""
        # The last line (an index) of the statement being read.
        @read_to = -1
        # Whether a line above in the class method may leave it.
        @left = false
      end

      # Line `number` (1-based) of the view.
      def follow_line(number)
        at = number - 1
        code = @view.codes[at].to_s
        line = code.strip
        return nil if at <= @read_to || line == ""

        indent = SourceText.indent_of(code)
        if @method_indent >= 0
          if indent <= @method_indent && SourceText.closing_end?(line)
            @method_indent = -1
            @within = ""
            @left = false
            return nil
          end
          return nil if @within == ""
        elsif @singleton_indent >= 0 && indent <= @singleton_indent && SourceText.closing_end?(line)
          @singleton_indent = -1
          return nil
        elsif line.match?(SINGLETON)
          @singleton_indent = indent
          return nil
        elsif line.match?(ControllerScan::DEF_OPEN) || line.start_with?("private_class_method def ")
          open_method(at, line, indent)
          return nil
        end
        @left = true if @within != "" && line.match?(LEAVES)
        @read_to = @view.statement_end(at)
        note(@view.text_of(at, @read_to), @view.code_of(at, @read_to), number)
      end

      private

      def note(text, code, number)
        place = "#{@path}:#{@view.origin_of(number)}"
        decl = CallbackScan.callback_decl(text, code, number, place, @within)
        refuse_buried(code, place)
        return nil if decl.nil?

        CallbackScan.refuse_empty_default(decl, @view, @path)
        decl.note_maybe(@left || CallbackScan.modifier_at(code) < code.size)
        decl.note_maybe(CallbackScan.branch_lines(@view).include?(number))
        @decls << decl
        nil
      end

      # Raises ArgumentError for a declaration that does not start its
      # statement, and for a with_options ClosureLift left.
      def refuse_buried(code, place)
        name = Unread.buried_macro(code, CallbackScan::CALLED)
        name = "with_options" if name == "" && code.match?(/\A(?:self\.)?with_options\b/)
        return nil if name == ""

        raise ArgumentError, "#{place}: #{Unread.hidden_text(name)}"
      end

      def open_method(at, line, indent)
        m = line.match(METHOD)
        own = !m.nil? && !m[1].nil?
        name = m.nil? || !(own || @class_methods || @singleton_indent >= 0) ? "" : m[2].to_s
        # ControllerScan.one_line_def? does not know private_class_method.
        hidden = line.start_with?("private_class_method") && CallbackScan.endless_body(line) >= 0
        unless hidden || ControllerScan.one_line_def?(@view.codes, at + 1)
          @method_indent = indent
          @within = name
          return nil
        end
        @read_to = @view.statement_end(at)
        code = @view.code_of(at, @read_to)
        body = CallbackScan.endless_body(code)
        if body < 0
          # `def self.guard; before_action { x }; end`.
          refuse_buried(code, "#{@path}:#{@view.origin_of(at + 1)}") if name != ""
          return nil
        end

        text = @view.text_of(at, @read_to)
        if body >= code.size && @read_to + 1 < @view.codes.size
          # `def self.guard(**options) =`, its body on the next line.
          from = @read_to + 1
          @read_to = @view.statement_end(from)
          text = @view.text_of(from, @read_to)
          code = @view.code_of(from, @read_to)
          body = 0
        end
        return nil if name == ""

        @within = name
        note(text[body, text.size - body].to_s, code[body, code.size - body].to_s, at + 1)
        @within = ""
        nil
      end
    end

    # Where a class's forgery check runs, its lines followed as
    # Controller.chain_for plays them back: what may run before a check that
    # has a condition, and whether a failed one may let the action run
    # (`with: :null_session` or `:reset_session`). What gen cannot tell
    # counts as so.
    class ForgeryPlace
      # check_line: the check's last line with a condition, nil while the
      # check is the first callback or is skipped. weak: whether the
      # parents' way may be one of the two.
      attr_reader :check_line

      def initialize(weak)
        @weak = weak
        @check_line = nil
        @conditional = false
        # "kind name" of each before and around callback, and its place.
        @keys = Array.new(0) { "" }
        @spots = Array.new(0) { "" }
        @ahead = ""
      end

      # What may run before the check; "" when it needs no refusal.
      def refused_for = @weak && @conditional ? @ahead : ""

      # Notes callbacks gen has not read.
      # @return [nil]
      def note_unread(owner)
        @keys << "unread #{owner}"
        @spots << "what #{owner} declares"
        nil
      end

      # @return [nil]
      def follow(decl)
        if decl.decl_kind == "limit"
          @keys << "limit #{decl.decl_place}"
          @spots << "#{decl.decl_macro} (#{decl.decl_place})"
        end
        return nil unless decl.decl_kind == "before" || decl.decl_kind == "around"

        decl.decl_names.each do |name|
          if name == CallbackScan::FORGERY_CHECK
            decl.decl_skip ? skip_check(decl) : place_check(decl)
          else
            follow_name(decl, "#{decl.decl_kind} #{name}", "#{decl.decl_kind}_action :#{name} (#{decl.decl_place})")
          end
        end
        nil
      end

      def follow_name(decl, key, spot)
        at = @keys.index(key) || -1
        if !decl.decl_skip
          return nil if at >= 0

          @keys << key
          @spots << spot
        elsif at >= 0 && every_time?(decl)
          @keys.delete_at(at)
          @spots.delete_at(at)
        end
        nil
      end

      def skip_check(decl)
        @conditional = false if every_time?(decl)
        nil
      end

      # Whether a skip leaves its callback out of every request.
      def every_time?(decl)
        !decl.maybe? && CallbackScan.skips_every_action?(decl.decl_options)
      end

      def place_check(decl)
        asks = false
        first = decl.decl_macro.start_with?("prepend_")
        decl.decl_options.each do |option|
          first = option == "prepend: true" if option.start_with?("prepend:")
          asks = true if asks?(option)
          note_way(option, decl.maybe?)
        end
        # A `**` may hold a condition, and take `prepend: true` back.
        decl.decl_options.each { |option| first = false if option.start_with?("**") }
        if asks
          # A line that may not run leaves an earlier place possible.
          return nil if decl.maybe? && refused_for != ""

          @conditional = true
          @check_line = decl
          @ahead = first || @spots.empty? ? "" : @spots[0]
        elsif !decl.maybe?
          @conditional = false
        end
        nil
      end

      def asks?(option)
        return true if option.start_with?("**")
        return false unless option.start_with?("if:") || option.start_with?("unless:")

        value = option[option.index(":").to_i + 1, option.size].to_s.strip
        value != "nil" && value != "[]"
      end

      # What a `with:` makes of a failed check; `with: nil` keeps the
      # parent's way.
      def note_way(option, maybe)
        @weak = true if option == "with: :null_session" || option == "with: :reset_session" || option.start_with?("**")
        @weak = false if option == "with: :exception" && !maybe
        nil
      end
    end

    # The callback declarations gen reads, and the order they have at run
    # time (Cybertrain::Controller.chain_for), put together from the files.
    module CallbackScan
      # Names with their kind, `skip_` taken off.
      BEFORE = %w[before_action prepend_before_action append_before_action].freeze
      AFTER = %w[after_action prepend_after_action append_after_action].freeze
      AROUND = %w[around_action prepend_around_action append_around_action].freeze
      SKIPS = %w[skip_before_action skip_after_action skip_around_action].freeze
      # The other declarations with one line in the callback list.
      LIMITS = %w[rate_limit http_basic_authenticate_with allow_browser].freeze
      # The declarations of the forgery check, a before callback every
      # controller has (Cybertrain::Callback::FORGERY_CHECK): one more of it
      # and a skip.
      FORGERY = %w[protect_from_forgery skip_forgery_protection].freeze
      FORGERY_CHECK = "verify_authenticity_token"
      # The framework's own class method that skips a callback.
      OPENS = %w[allow_unauthenticated_access].freeze
      # Every declaration that adds to a controller's callbacks or handlers.
      CALLED = (BEFORE + AFTER + AROUND + SKIPS + LIMITS + FORGERY +
                OPENS + %w[rescue_from with_options]).freeze
      # The names ClosureLift makes are its own: the controller reads them as
      # a closure's (Cybertrain::Callback::CLOSURE_NAME), which replaces no
      # earlier callback.
      RESERVED = /\b(?:prepend_|append_)?(?:before|after|around)_action_l\d+(?:_\d+)?__\w*/
      SYMBOL = /\A:([A-Za-z_]\w*[?!]?)\z/
      OPTION = /\A([a-z_]\w*):\s*(.*)\z/m
      ROCKET = /\A:([a-z_]\w*)\s*=>\s*(.*)\z/m
      # `guard`, `guard only: :show`, `self.guard(:x)`.
      CALL = /\A(?:self\.)?([a-z_]\w*[?!]?)(?:\z|\(|\s+(?![=.,&|+*\/<>-]))/
      # `send(:before_action, :x)`: a declaration gen would not see.
      SENT = /\A(?:self\.)?(?:send|public_send|__send__)\b.*:(?:\w*_action|rescue_from)\b/
      # `helper do ... end` and `helper { ... }`.
      HELPER_BLOCK = /\A(?:self\.)?helper(?:\s*\{|\s+do\b|\(.*\)\s*(?:\{|do\b)|\s+[:A-Z"'].*\s(?:do\b|\{))/m
      WRAP_PARAMETERS = /\A(?:self\.)?wrap_parameters(?:\s*\(|\s+(?=[:a-zA-Z\["'{*]))(?!\s*false\b)/
      # `only: only`: a class method's parameter handed on.
      PASSED_ONLY = /\Aonly:\s*([a-z_]\w*)\z/
      DEF_LINE = /\A\s*(?:(?:private|public|private_class_method)\s+)?def\s/
      # A declaration of the forgery check without an argument.
      BARE_FORGERY = /\A(?:self\.)?(protect_from_forgery|skip_forgery_protection)(?:\s*\z|\s+(?:if|unless)\s)/
      # A block ClosureLift left, which would be no declaration of gen's.
      BARE_BLOCK = /\A(?:self\.)?(?:\w+_action|rescue_from|etag)\s*(?:\{|do\b)/
      # The controllers whose own callbacks are none, so that a skip of a
      # name gen finds nowhere skips nothing.
      BASES = %w[Cybertrain::Controller ActionController::Base ActionController::API].freeze

      # An empty list of declarations (a new Array each call): the one place
      # that spells the element type out for the compiler.
      def self.no_decls
        Array.new(0) { CallbackDecl.new("", "", false, [""], [""], [""], 0, "", "", "") }
      end

      # The closures a controller's declarations take.
      def self.lift_rules
        rules = ClosureLift.no_rules
        rules << LiftRule.new(BEFORE + AFTER, %w[* & if unless], :self)
        rules << LiftRule.new(AROUND, %w[* & if unless], :around)
        rules << LiftRule.new(SKIPS + FORGERY + OPENS, %w[if unless], :self)
        rules << LiftRule.new(%w[rescue_from], %w[with &], :argument, "with")
        rules << LiftRule.new(%w[rate_limit], %w[with by if unless], :nothing)
        rules << LiftRule.new(%w[allow_browser], %w[block if unless], :nothing)
        rules << LiftRule.new(%w[layout], %w[*], :self)
        rules << LiftRule.new(%w[etag], %w[&], :nothing)
        rules
      end

      # The source of a controller's or a controller concern's file as the
      # application loads it and the scans read it; a model's concern goes
      # by a model's rules (ModelLift).
      def self.lifted(file, source)
        path = ControllerScan.app_path(file)
        return ModelLift.lifted(file, source) if ConcernScan.of_models?(path)

        written = source
        source = QueryRewrite.of(path, source)
        key = "#{path}\n#{source}"
        found = @lifts[key]
        return found unless found.nil?

        source.lines.each_with_index do |line, n|
          next unless line.include?("_action_l") && line.match?(RESERVED)

          msg = "#{path}:#{n + 1}: names like before_action_l3__posts are gen's, for the methods it makes of blocks; " \
                "choose another"
          raise ArgumentError, msg
        end
        opening = OldOpening.line_in(path, source)
        if opening == 0
          found = ClosureLift.lift(path, source, lift_rules)
          if source != written && !found.lift_changed?
            found = ClosureLift.with_methods(path, source, ClosureLift.no_methods)
          end
        else
          text = OldOpening.rewritten(source, opening)
          found = ClosureLift.lift(path, text, lift_rules)
          unless found.lift_changed?
            origins = Array.new(text.lines.size) { |n| n + 1 }
            found = LiftResult.new(true, text, ClosureLift.no_methods, text, origins)
          end
        end
        SourceView.of(path, found.lift_text).number_lines(found.line_origins) if found.lift_changed?
        @lifts[key] = found
        found
      end

      # What lifted answered, by the path and the source: the scans of one
      # run read a file several times.
      @lifts = { "" => ClosureLift.unchanged("") }

      # The lines (1-based) of a view inside an `if`, a loop or a block, whose
      # body may run never or several times.
      def self.branch_lines(view)
        found = @branches[view.view_source]
        return found unless found.nil?

        lines = Array.new(0) { 0 }
        tokens = LiftTokens.of("", view.view_source)
        tokens.token_words.size.times do |i|
          close = tokens.close_of(i)
          next unless close > i && tokens.branch?(i)

          line = tokens.line_of(tokens.from_of(i)) + 1
          last = tokens.line_of(tokens.from_of(close))
          while line < last
            lines << line unless lines.include?(line)
            line += 1
          end
        end
        @branches[view.view_source] = lines
        lines
      end

      # The lines (1-based) of a view in its instance methods.
      def self.method_lines(view)
        lines = Array.new(0) { 0 }
        tokens = LiftTokens.of("", view.view_source)
        tokens.token_words.size.times do |i|
          next unless tokens.word(i) == "def" && tokens.keyword?(i) && tokens.word(i + 2) != "."

          line = tokens.line_of(tokens.from_of(i))
          close = tokens.close_of(i)
          last = close < 0 ? line : tokens.line_of(tokens.from_of(close))
          if close < 0 && tokens.endless_at(i) >= 0
            # The body may start on the line after the `=`.
            last = tokens.line_of(tokens.from_of(tokens.endless_at(i) + 1))
            last += 1 if tokens.word(tokens.endless_at(i) + 1) == "\n"
            last = view.statement_end(last - 1) + 1
          end
          while line <= last
            lines << line
            line += 1
          end
        end
        lines
      end

      # branch_lines by the source.
      @branches = { "" => Array.new(0) { 0 } }

      # Where the body of the endless def `code` starts (its size when the
      # body is on the next line), -1 for another def.
      def self.endless_body(code)
        depth = 0
        i = 0
        while i < code.size
          ch = code[i, 1].to_s
          depth += 1 if ch == "(" || ch == "[" || ch == "{"
          depth -= 1 if ch == ")" || ch == "]" || ch == "}"
          if depth.zero? && ch == "=" && i > 0 && (code[i - 1, 1] == " " || code[i - 1, 1] == ")")
            i += 1
            i += 1 while i < code.size && code[i, 1] == " "
            return i
          end
          i += 1
        end
        -1
      end

      def self.kind_of(macro)
        name = macro.delete_prefix("skip_")
        return "before" if BEFORE.include?(name)
        return "after" if AFTER.include?(name)
        return "around" if AROUND.include?(name)
        return "limit" if LIMITS.include?(name)
        return "before" if FORGERY.include?(macro)

        name == "rescue_from" ? "rescue" : ""
      end

      # The declaration of a statement that starts on line `number` (text
      # and code: SourceView#text_of and #code_of), nil when it is none.
      # Raises ArgumentError for one that names no method gen can see.
      # `within` is the class method around it.
      def self.callback_decl(text, code, number, place, within)
        if code.match?(/\A(?:self\.)?(?:send|public_send|__send__)\b/) && text.match?(SENT)
          msg = "#{place}: gen does not see a declaration made with send; write it out (before_action :name)"
          raise ArgumentError, msg
        end
        refuse_unsupported(code, place)
        macro = Unread.macro_at(code, ControllerScan::MACROS + LIMITS)
        bare = code.match(BARE_FORGERY)
        macro = bare[1].to_s if bare
        if macro == "" && code.match?(BARE_BLOCK)
          raise ArgumentError, "#{place}: gen could not make a method of this block; write a method and give its name"
        end
        return called_decl(text, code, number, place, within) if macro == ""

        text = text.delete_prefix("self.")
        code = code.delete_prefix("self.")
        kind = kind_of(macro)
        return etag_decl(text, code, number, place, within) if macro == "etag"

        if macro == "layout" && within != ""
          raise ArgumentError, "#{place}: gen reads layout in the class body only, not in the class method #{within}"
        end
        return nil if kind == ""

        parts = parts_of(text, macro, code)
        names = Array.new(0) { "" }
        options = Array.new(0) { "" }
        named = kind == "before" || kind == "after" || kind == "around"
        parts.each do |part|
          option = option_of(part)
          m = part.match(SYMBOL)
          if option != ""
            options << option
          elsif FORGERY.include?(macro)
            raise ArgumentError, "#{place}: #{macro} takes options only (got #{part}): with:, only:, except:, if:, unless:"
          elsif kind == "rescue" && part.start_with?("&")
            raise ArgumentError, "#{place}: rescue_from takes its handler as with: :name or as a block (got #{part})"
          elsif m && named
            names << m[1].to_s
          elsif named
            refuse_name(macro, place)
          end
        end
        read_forgery(macro, options, names, place) if FORGERY.include?(macro)
        check_store(options, place) if macro == "rate_limit"
        ControllerScan.handler_names(text).each { |n| names << n } if kind == "rescue" || kind == "limit"
        conditions = Array.new(0) { "" }
        read_conditions(macro, options, place, conditions) unless macro == "rate_limit" || kind == "rescue"
        CallbackDecl.new(macro, kind, macro.start_with?("skip_") && named, names, options, conditions, number, place,
                         within, text)
      end

      # An `etag` line, whose block ClosureLift has made a method of.
      def self.etag_decl(text, code, number, place, within)
        names = Array.new(0) { "" }
        parts_of(text, "etag", code).each do |part|
          m = part.match(SYMBOL)
          raise ArgumentError, "#{place}: etag takes a block: etag { current_user&.id }" if m.nil?

          names << m[1].to_s
        end
        CallbackDecl.new("etag", "etag", false, names, Array.new(0) { "" }, Array.new(0) { "" }, number, place, within,
                         text)
      end

      # Raises ArgumentError for a declaration of Rails' that would change
      # nothing here although it asks for something.
      def self.refuse_unsupported(code, place)
        if code.match?(HELPER_BLOCK)
          msg = "#{place}: helper takes no block; write its methods in a module of app/helpers, or in the controller " \
                "with helper_method :name"
          raise ArgumentError, msg
        end
        return nil unless code.match?(WRAP_PARAMETERS)

        msg = "#{place}: a JSON body's keys are not nested under the controller's name here; read them from params " \
              "(params.permit(:title)) and delete this line (only wrap_parameters false is taken)"
        raise ArgumentError, msg
      end

      FORGERY_WITH = %w[:exception :null_session :reset_session nil].freeze
      FORGERY_OPTIONS = /\A(?:only|except|if|unless):|\A\*\*/

      # What a line of the forgery check declares or skips, into names, and
      # `raise: false` into a skip's options: it never raises. Raises
      # ArgumentError for an option the controller would not honour.
      def self.read_forgery(macro, options, names, place)
        names << FORGERY_CHECK
        if macro == "skip_forgery_protection"
          options << "raise: false"
          return nil
        end
        options.each do |option|
          next if option.match?(FORGERY_OPTIONS) || option.start_with?("prepend:") || option == "store: :session"
          next if option.start_with?("with:") && FORGERY_WITH.include?(option[5, option.size - 5].to_s.strip)

          msg = "#{place}: protect_from_forgery #{option} is not supported: with: takes :exception, :null_session or " \
                ":reset_session, and the token is kept in the session"
          raise ArgumentError, msg
        end
        nil
      end

      # Raises ArgumentError for a rate_limit's store: that is not one of
      # CyberTrain's.
      def self.check_store(options, place)
        options.each do |option|
          next unless option.start_with?("store:")

          value = option[6, option.size - 6].to_s.strip
          next if value == ":cache" || value == ":memory"

          msg = "#{place}: rate_limit store: #{value} is not supported: requests are counted in Cybertrain::Cache " \
                "(store: :cache, the default) or in the process (store: :memory)"
          raise ArgumentError, msg
        end
        nil
      end

      def self.refuse_name(macro, place)
        block = macro.start_with?("skip_") ? "" : ", or a block"
        msg = "#{place}: #{macro} takes a method's name as a Symbol#{block}: #{macro} :name, only: [:show]"
        raise ArgumentError, msg
      end

      # A call of what may be a class method that declares callbacks.
      def self.called_decl(text, code, number, place, within)
        m = code.match(CALL)
        return nil if m.nil? || SourceText.closing_end?(code) || KEYWORDS.include?(m[1].to_s)

        text = text.delete_prefix("self.")
        name = m[1].to_s
        options = Array.new(0) { "" }
        conditions = Array.new(0) { "" }
        parts_of(text, name, code.delete_prefix("self.")).each do |part|
          option = option_of(part)
          next if option == ""

          options << option
          option_methods(option).each { |n| conditions << n } if option.start_with?("if:") || option.start_with?("unless:")
        end
        CallbackDecl.new(name, "call", false, [name], options, conditions, number, place, within, text)
      end

      # Ruby's own words and the declarations that are no class method's.
      KEYWORDS = %w[if unless while until case when else elsif begin rescue ensure for def class module do then return
                    private public protected include extend prepend included class_methods attr_accessor attr_reader
                    attr_writer].freeze

      # The arguments of a statement, a modifier (`... if x`) left out.
      def self.parts_of(text, macro, code)
        stop = modifier_at(code)
        ModelScan.call_parts(text[0, stop].to_s.rstrip, macro, code[0, stop].to_s.rstrip)
      end

      # Where a modifier starts in code, its size without one.
      def self.modifier_at(code)
        depth = 0
        i = 0
        while i < code.size
          ch = code[i, 1].to_s
          depth += 1 if ch == "(" || ch == "[" || ch == "{"
          depth -= 1 if ch == ")" || ch == "]" || ch == "}"
          return i if depth.zero? && ch == " " && (code[i, 4] == " if " || code[i, 8] == " unless ")

          i += 1
        end
        code.size
      end

      # "only: :show" for `only: :show` and `:only => :show`; a `**splat` as
      # written; "" for another argument.
      def self.option_of(part)
        return part if part.start_with?("**")

        m = part.match(OPTION)
        m = part.match(ROCKET) if m.nil?
        m.nil? || m[2].to_s.start_with?(":") && part.start_with?("#{m[1]}::") ? "" : "#{m[1]}: #{m[2]}"
      end

      # The methods an if: and an unless: name, into `out`. Raises for a
      # value that is neither a Symbol nor an Array of them (nor nil).
      def self.read_conditions(macro, options, place, out)
        options.each do |option|
          next unless option.start_with?("if:") || option.start_with?("unless:")

          key = option.start_with?("if:") ? "if" : "unless"
          names = option_methods(option)
          value = option[key.size + 1, option.size - key.size - 1].to_s.strip
          if names.empty? && value != "nil" && value != "[]"
            msg = "#{place}: #{key}: of #{macro} takes a method's name as a Symbol, a lambda, or an Array of them " \
                  "(got #{value})"
            raise ArgumentError, msg
          end
          names.each { |n| out << n unless out.include?(n) }
        end
        nil
      end

      # The names of an option's value: `:a`, `[:a, :b]` or `%i[a b]`; []
      # for anything else.
      def self.option_methods(option)
        at = option.index(":").to_i
        option_names(option[at + 1, option.size - at - 1].to_s.strip)
      end

      # The names of `:a`, `[:a, :b]` or `%i[a b]` (`%i(a b)`), [] for anything
      # else.
      def self.option_names(value)
        list = value
        if value.start_with?("%i") && %w|[] () {} <>|.include?("#{value[2, 1]}#{value[value.size - 1, 1]}")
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

      # The methods run_callback runs for these declarations: the before and
      # after callbacks, and the ones rescue_from, rate_limit and
      # allow_browser answer with. A skip's are not among them.
      def self.callback_methods(decls)
        names = Array.new(0) { "" }
        decls.each do |d|
          next if d.decl_skip || d.decl_kind == "around" || d.decl_kind == "call" || d.decl_kind == "etag"

          # The controller runs the forgery check itself (Controller#run_one).
          d.decl_names.each { |n| names << n unless names.include?(n) || n == FORGERY_CHECK }
          next unless d.decl_macro == "rate_limit"

          ControllerScan.rate_limit_refs_of(d.decl_place, d.decl_text).each do |ref|
            n = ref.rate_limit_method
            names << n if ref.rate_limit_option == "with" && !names.include?(n)
          end
        end
        names
      end

      # The methods run_around runs.
      def self.around_methods(decls)
        names = Array.new(0) { "" }
        decls.each do |d|
          next if d.decl_skip || d.decl_kind != "around"

          d.decl_names.each { |n| names << n unless names.include?(n) }
        end
        names
      end

      # What the rate_limit lines among `decls` name.
      def self.rate_limits_in(decls)
        refs = ControllerScan.no_rate_limit_refs
        decls.each do |d|
          next unless d.decl_macro == "rate_limit"

          ControllerScan.rate_limit_refs_of(d.decl_place, d.decl_text).each { |ref| refs << ref }
        end
        refs
      end

      # What the class method `name` declares, of `decls`.
      def self.decls_within(decls, name)
        out = no_decls
        decls.each { |d| out << d if d.decl_within == name }
        out
      end

      # Raises ArgumentError for a skip in a class method that is given one
      # of the method's parameters as its only: and an empty Array as that
      # parameter's default, as allow_unauthenticated_access of CyberTrain
      # 0.4 did: an empty only: was "every action" then and is "no action"
      # now, as in Rails, so the default has to say which.
      def self.refuse_empty_default(decl, view, path)
        return nil if decl.decl_within == "" || !(decl.decl_skip || base_skip?(decl))

        name = ""
        decl.decl_options.each do |option|
          m = option.match(PASSED_ONLY)
          name = m[1].to_s if m
        end
        return nil if name == ""

        at = decl.decl_line - 1
        at -= 1 while at > 0 && !view.codes[at].to_s.match?(DEF_LINE)
        line = view.code_of(at, view.statement_end(at))
        return nil unless line.match?(/[(,\s]#{name}(?::|\s*=)\s*\[\s*\]/)

        msg = "#{path}:#{view.origin_of(at + 1)}: #{decl.decl_within} skips for no action when #{name} is its default " \
              "[], as in Rails (up to CyberTrain 0.6 that was every action); write #{name}: nil for every action"
        raise ArgumentError, msg
      end

      # The names of the class methods in `decls` that declare callbacks or
      # rescue handlers, themselves or through another of them.
      def self.declaring_methods(decls)
        names = Array.new(0) { "" }
        before = -1
        while before < names.size
          before = names.size
          decls.each do |d|
            next if d.decl_within == "" || names.include?(d.decl_within)

            names << d.decl_within if d.decl_kind != "call" || names.include?(d.decl_macro) || base_skip?(d)
          end
        end
        names
      end

      # Whether a concern's class methods declare callbacks: gen then writes
      # them all as the including controller's own (ControllersEmitter).
      def self.declares_in_class_methods?(concern)
        return false if concern.class_method_names.empty?

        names = declaring_methods(concern.concern_callback_decls)
        concern.class_method_names.each { |n| return true if names.include?(n) }
        false
      end

      # allow_unauthenticated_access, the framework's own class method.
      def self.base_skip?(decl) = OPENS.include?(decl.decl_macro)

      # The lines a class adds to its callback and rescue lists, in the
      # order they have there: its own, each concern's at the `include`, and
      # what the class methods it calls declare.
      def self.lines_of(info, infos, concerns)
        from = Array.new(0) { 0 }
        own = ConcernScan.own_concerns(info, infos, concerns, from)
        path = ControllerScan.app_path(info.file)
        out = no_decls
        placed = 0
        info.callback_decls.each do |d|
          next if d.decl_within != ""

          while placed < own.size && info.include_lines[from[placed]] < d.decl_line
            place = "#{path}:#{info.include_lines[from[placed]]}"
            body = body_lines(own[placed].concern_callback_decls, info, infos, concerns)
            body.each { |c| out << c.included_at(place) }
            placed += 1
          end
          expand_decl(d, info, infos, concerns, Array.new(0) { "" }).each { |c| out << c }
        end
        while placed < own.size
          place = "#{path}:#{info.include_lines[from[placed]]}"
          body_lines(own[placed].concern_callback_decls, info, infos, concerns).each { |c| out << c.included_at(place) }
          placed += 1
        end
        out
      end

      # A concern's `included` lines, its calls taken apart.
      def self.body_lines(decls, info, infos, concerns)
        out = no_decls
        decls.each do |d|
          next if d.decl_within != ""

          expand_decl(d, info, infos, concerns, Array.new(0) { "" }).each { |c| out << c }
        end
        out
      end

      # The lines of the class's own body above line `line`, calls taken
      # apart (ConcernsEmitter counts them for concern_insert_at).
      def self.lines_above(info, line, infos, concerns)
        out = no_decls
        info.callback_decls.each do |d|
          next if d.decl_within != "" || d.decl_line >= line

          expand_decl(d, info, infos, concerns, Array.new(0) { "" }).each { |c| out << c }
        end
        out
      end

      # The declaration itself, or those of the class method it calls, as
      # Ruby finds it: the class's, its concerns', then its parents'. []
      # for a call of anything else.
      def self.expand_decl(decl, info, infos, concerns, stack)
        out = no_decls
        if decl.decl_kind != "call"
          out << decl
          return out
        end
        name = decl.decl_macro
        return out if stack.include?(name)

        found = method_decls(name, info, infos, concerns)
        if found.empty? && base_skip?(decl)
          skip = CallbackDecl.new("skip_before_action", "before", true, ["require_authentication"], decl.decl_options,
                                  Array.new(0) { "" }, decl.decl_line, decl.decl_place, "", decl.decl_text)
          skip.note_maybe(decl.maybe?)
          skip.note_call(decl.decl_call, decl.decl_called_at) unless decl.decl_call == ""
          out << skip
        end
        inner = stack.dup
        inner << name
        found.each do |d|
          expand_decl(d.called_by(decl), info, infos, concerns, inner).each { |c| out << c }
        end
        out
      end

      def self.method_decls(name, info, infos, concerns)
        seen = Array.new(0) { "" }
        current = info
        until current.nil? || seen.include?(current.class_name)
          seen << current.class_name
          found = decls_within(current.callback_decls, name)
          return found unless found.empty?

          ConcernScan.expand(current.includes, concerns).reverse.each do |c|
            found = decls_within(c.concern_callback_decls, name)
            return found unless found.empty?
          end
          current = ConcernScan.controller_named(infos, current.superclass_name)
        end
        no_decls
      end

      # Every declaration of the class and of the concerns it brings in, the
      # class methods' included.
      def self.decls_with_concerns(info, infos, concerns)
        out = no_decls
        info.callback_decls.each { |d| out << d }
        ConcernScan.own_concerns(info, infos, concerns).each { |c| c.concern_callback_decls.each { |d| out << d } }
        out
      end

      # How many of `decls` are callback lines, rescue handlers and skips,
      # as concern_insert_at counts them.
      def self.callback_count(decls)
        n = 0
        decls.each { |d| n += 1 if (d.decl_named? || d.decl_kind == "limit") && !d.decl_skip }
        n
      end

      def self.rescue_count(decls)
        n = 0
        decls.each { |d| n += 1 if d.decl_kind == "rescue" }
        n
      end

      def self.skip_count(decls)
        n = 0
        decls.each { |d| n += 1 if d.decl_skip }
        n
      end

      # The class and its scanned parents, the topmost first.
      def self.ancestry(info, infos)
        out = [info]
        seen = [info.class_name]
        parent = ConcernScan.controller_named(infos, info.superclass_name)
        until parent.nil? || seen.include?(parent.class_name)
          seen << parent.class_name
          out.unshift(parent)
          parent = ConcernScan.controller_named(infos, parent.superclass_name)
        end
        out
      end

      # The callbacks that may run for `action`, the chain of the class
      # played back as Controller.chain_for does: a method declared again
      # replaces the earlier one, and a skip takes it out when it is sure to
      # cover the action (a condition may not hold).
      def self.running(info, infos, concerns, action)
        names = Array.new(0) { "" }
        kinds = Array.new(0) { "" }
        runs = Array.new(0) { false }
        ancestry(info, infos).each do |klass|
          lines_of(klass, infos, concerns).each do |d|
            next unless d.decl_named?

            d.decl_names.each do |name|
              at = -1
              names.each_with_index { |n, k| at = k if n == name && kinds[k] == d.decl_kind }
              next if d.decl_skip && (at < 0 || !surely_skips?(d.decl_options, action))

              # A closure's callback replaces none (Controller.drop_duplicate).
              if at >= 0 && (d.decl_skip || !":#{name}".match?(RESERVED))
                names.delete_at(at)
                kinds.delete_at(at)
                runs.delete_at(at)
              end
              next if d.decl_skip

              names << name
              kinds << d.decl_kind
              runs << runs_for?(d.decl_options, action, true)
            end
          end
        end
        out = Array.new(0) { "" }
        names.each_with_index { |name, k| out << name if runs[k] && !out.include?(name) && name != FORGERY_CHECK }
        out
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

      # Whether a skip with these options covers the action whatever its
      # conditions say: each option of a skip widens it, as in Rails.
      def self.surely_skips?(options, action)
        lists = false
        others = false
        options.each do |text|
          if text.start_with?("only:") || text.start_with?("except:")
            lists = true
          elsif !text.start_with?("raise:")
            others = true
          end
        end
        lists ? runs_for?(options, action, false) : !others
      end

      # Raises ArgumentError for a skip of a callback nothing declares: Rails
      # raises for it when the class loads, and the controller here would at
      # its first request. Not for `raise: false`, nor under a parent gen
      # did not scan. A skip in a class method is judged where it is called.
      def self.check_skips(info, infos, concerns)
        chain = ancestry(info, infos)
        return nil unless BASES.include?(chain[0].superclass_name)

        known = ["before #{FORGERY_CHECK}"]
        chain.each do |klass|
          klass.callback_decls.each { |d| note_names(d, known) }
          ConcernScan.own_concerns(klass, infos, concerns).each do |c|
            c.concern_callback_decls.each { |d| note_names(d, known) }
          end
        end
        lines_of(info, infos, concerns).each do |d|
          next unless d.decl_skip && !d.decl_options.include?("raise: false")

          d.decl_names.each do |name|
            next if known.include?("#{d.decl_kind} #{name}")

            msg = "#{d.decl_place}: #{d.decl_macro} :#{name} in #{info.class_name}: no #{d.decl_kind}_action :#{name} " \
                  "in the controller, its parents or its concerns (raise: false allows it)"
            raise ArgumentError, msg
          end
        end
        nil
      end

      # Raises ArgumentError for a skip that finds nothing where it stands,
      # which raises at the class's first request: one written above the
      # declaration it is for, in one class, and one below a skip that took
      # the callback out for every action (a parent's, a concern's or the
      # class's own) when nothing declares it again in between.
      def self.check_skip_order(info, infos, concerns)
        chain = ancestry(info, infos)
        return nil unless BASES.include?(chain[0].superclass_name)

        known = ["before #{FORGERY_CHECK}"]
        # The callbacks taken out, and beside each the line that did it.
        gone = Array.new(0) { "" }
        gone_at = Array.new(0) { "" }
        chain.each do |klass|
          next if klass.class_name == info.class_name

          lines_of(klass, infos, concerns).each { |d| follow_skips(d, known, gone, gone_at) }
        end
        lines = lines_of(info, infos, concerns)
        lines.each_with_index do |d, k|
          if d.decl_skip && !d.maybe? && !d.decl_options.include?("raise: false")
            d.decl_names.each do |name|
              key = "#{d.decl_kind} #{name}"
              next if known.include?(key)

              refuse_repeated_skip(d, name, info, gone_at[gone.index(key).to_i]) if gone.include?(key)
              below = declared_below(lines, k + 1, d.decl_kind, name)
              next if below == ""

              stands = d.decl_call == "" ? "#{d.decl_macro} :#{name} stands" : skipped_by_call(d, name)
              msg = "#{d.decl_spot}: #{stands} above the #{d.decl_kind}_action :#{name} it is for (#{below}), which " \
                    "raises when it runs; write it below"
              raise ArgumentError, msg
            end
          end
          follow_skips(d, known, gone, gone_at)
        end
        nil
      end

      def self.refuse_repeated_skip(decl, name, info, earlier)
        called = decl.decl_call != ""
        already = "skipped for every action already (#{earlier}), and a second skip raises when it runs in " \
                  "#{info.class_name}"
        msg = if earlier == decl.decl_spot
          "#{called ? decl.decl_call : decl.decl_macro} skips :#{name} twice in #{info.class_name}, and the second " \
          "raises; skip it once"
        elsif called
          "#{skipped_by_call(decl, name)}, which is #{already}; delete this call, or give the skip raise: false"
        else
          ":#{name} is #{already}; delete this one"
        end
        raise ArgumentError, "#{decl.decl_spot}: #{msg}"
      end

      # "open_all skips :a (app/controllers/application_controller.rb:11)":
      # the call, and the line that skips.
      def self.skipped_by_call(decl, name) = "#{decl.decl_call} skips :#{name} (#{decl.decl_place})"

      # Plays one line on what is known and what is gone. A skip that may
      # not run, or not for every action, takes nothing out for certain; a
      # declaration that may not run counts as one.
      def self.follow_skips(decl, known, gone, gone_at)
        return nil unless decl.decl_named?

        whole = decl.decl_skip && !decl.maybe? && skips_every_action?(decl.decl_options)
        decl.decl_names.each do |name|
          key = "#{decl.decl_kind} #{name}"
          if !decl.decl_skip
            known << key unless known.include?(key)
            drop_gone(key, gone, gone_at)
          elsif whole && name != FORGERY_CHECK && known.include?(key)
            known.delete(key)
            drop_gone(key, gone, gone_at)
            gone << key
            gone_at << decl.decl_spot
          end
        end
        nil
      end

      def self.drop_gone(key, gone, gone_at)
        return nil unless gone.include?(key)

        at = gone.index(key).to_i
        gone.delete_at(at)
        gone_at.delete_at(at)
        nil
      end

      # Whether a skip with these options takes its callbacks out of the
      # chain. `only: nil` is no option, but `if: nil` makes a skip that
      # never applies, as in Rails (Callback#skips_always?).
      def self.skips_every_action?(options)
        options.each do |text|
          return false unless text.start_with?("raise:") || text.match?(/\A(?:only|except):\s*nil\z/)
        end
        true
      end

      def self.declared_below(lines, from, kind, name)
        k = from
        while k < lines.size
          d = lines[k]
          if d.decl_named? && !d.decl_skip && d.decl_kind == kind && d.decl_names.include?(name)
            return d.decl_spot if d.decl_included_at == ""

            return "#{d.decl_spot}, included at #{d.decl_included_at}"
          end
          k += 1
        end
        ""
      end

      # Raises ArgumentError for a declaration that may not run above an
      # `include` whose concern declares some: gen/concerns.rb places the
      # concern's by the count of those above it.
      def self.check_splices(info, infos, concerns)
        from = Array.new(0) { 0 }
        own = ConcernScan.own_concerns(info, infos, concerns, from)
        spliced = no_decls
        own.each_with_index do |c, n|
          body = body_lines(c.concern_callback_decls, info, infos, concerns)
          line = info.include_lines[from[n]]
          above = lines_above(info, line, infos, concerns)
          spliced.each { |d| above << d }
          above.each do |d|
            # It adds no callback to count.
            next if d.decl_kind == "etag"

            beside = d.decl_kind == "rescue" ? rescue_count(body) : callback_count(body) + skip_count(body)
            next unless d.maybe? && beside > 0

            msg = "#{d.decl_place}: this #{d.decl_macro} may not run, and gen places what #{c.concern_name} declares " \
                  "(include, #{ControllerScan.app_path(info.file)}:#{line}) by the lines above it; ask the condition in " \
                  "if: :name, or write the line below the include"
            raise ArgumentError, msg
          end
          body.each { |d| spliced << d }
        end
        nil
      end

      # Raises ArgumentError for a forgery check with a condition that would
      # run below a before or around callback and then let the action run
      # (`with: :null_session` or `:reset_session`): the callback has read
      # the session of the forged request by then. Without a condition the
      # check is first, and `:exception` stops the action wherever it runs.
      def self.check_forgery_place(info, infos, concerns)
        chain = ancestry(info, infos)
        scanned = BASES.include?(chain[0].superclass_name)
        place = ForgeryPlace.new(!scanned)
        place.note_unread(chain[0].superclass_name) unless scanned
        chain.each do |klass|
          modules = unread_modules(klass, concerns)
          lines_of(klass, infos, concerns).each do |d|
            note_modules(place, modules, own_line(klass, d))
            place.follow(d)
          end
          note_modules(place, modules, 0)
        end
        ahead = place.refused_for
        line = place.check_line
        return nil if ahead == "" || line.nil?

        first = FORGERY.include?(line.decl_macro) ? "add prepend: true" : "write prepend_before_action"
        msg = "#{line.decl_place}: #{line.decl_macro} with an if: or unless: checks the token at its own place, and " \
              "#{ahead} runs before it: it would read the session that with: :null_session or :reset_session is to keep " \
              "from a forged request; #{first}, or drop the condition"
        raise ArgumentError, msg
      end

      # "LINE NAME" per module a class includes that gen has not read as a
      # concern, or that one of its concerns includes: it may declare
      # callbacks of its own (`self.included`).
      def self.unread_modules(info, concerns)
        out = Array.new(0) { "" }
        info.includes.each_with_index do |name, k|
          read = ConcernScan.expand([name], concerns)
          known = Array.new(0) { "" }
          read.each { |c| known << c.concern_name }
          out << "#{info.include_lines[k]} #{name}" unless known.include?(name)
          read.each do |c|
            c.concern_includes.each { |n| out << "#{info.include_lines[k]} #{n}" unless known.include?(n) }
          end
        end
        info.unread_includes.each { |text| out << text }
        out
      end

      # Notes the modules above `line` (0: all of them) and takes them out.
      def self.note_modules(place, modules, line)
        while !modules.empty? && (line == 0 || modules[0].to_i < line)
          text = modules[0]
          place.note_unread(text[text.index(" ").to_i + 1, text.size].to_s)
          modules.delete_at(0)
        end
        nil
      end

      # The line of a declaration in the class's own body, 0 for one that a
      # concern or a class method brings in, whose `include` or call gen does
      # not look for here.
      def self.own_line(info, decl)
        info.callback_decls.each do |d|
          return d.decl_line if d.decl_within == "" && d.decl_kind != "call" && d.decl_place == decl.decl_place
        end
        0
      end

      def self.note_names(decl, known)
        return nil if !decl.decl_named? || decl.decl_skip

        decl.decl_names.each { |name| known << "#{decl.decl_kind} #{name}" }
        nil
      end
    end
  end
end
