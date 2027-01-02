require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/inflector"
require "cybertrain/generator/helper_scan"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/callback_scan"
require "cybertrain/generator/query_rewrite"

module Cybertrain
  module Gen
    # One `layout` line of a controller or of a concern's `included` block:
    # layout_name is the name (`layout "admin"`: "admin"; `layout false`,
    # `layout nil` and the method form: ""), layout_method the method of
    # `layout :choose_layout` ("" otherwise), layout_only / layout_except
    # the action names of `only:` / `except:`, layout_line its line number,
    # layout_inherit whether it is `layout nil`, the parent's layout, and
    # layout_place the file and line, for a refusal.
    class LayoutDecl
      attr_reader :layout_name, :layout_method, :layout_only, :layout_except, :layout_line, :layout_inherit,
                  :layout_place

      def initialize(layout_name, layout_method, layout_only, layout_except, layout_line, layout_inherit = false,
                     layout_place = "")
        @layout_place = layout_place
        @layout_inherit = layout_inherit
        @layout_name = layout_name
        @layout_method = layout_method
        @layout_only = layout_only
        @layout_except = layout_except
        @layout_line = layout_line
      end

      # Whether it applies to every action.
      def unconditional?
        @layout_only.empty? && @layout_except.empty?
      end
    end

    # One method a `rate_limit` line names: rate_limit_option is
    # "by", "with", "if" or "unless", rate_limit_method the method's name,
    # rate_limit_place the line ("app/controllers/x.rb:3"), for a refusal.
    class RateLimitRef
      attr_reader :rate_limit_option, :rate_limit_method, :rate_limit_place

      def initialize(rate_limit_option, rate_limit_method, rate_limit_place)
        @rate_limit_option = rate_limit_option
        @rate_limit_method = rate_limit_method
        @rate_limit_place = rate_limit_place
      end
    end

    # Follows `private`, `protected` and `public` through the body of a
    # class or a module, for the names of its methods that are not public.
    # A nested class and `class << self` are passed over: their methods are
    # not the body's, so they count as hidden.
    class VisibilityReader
      WORD = /\A(private|protected|public)\b(?!\s*=)(.*)\z/m
      NESTED = /\A(?:class|module)\b/
      SYMBOLS = /:([a-z_]\w*[?!]?)/
      WORDS = /%i[\[({]([^\])}]*)/

      attr_reader :hidden_names

      def initialize
        @hidden = false
        @nested_indent = -1
        @hidden_names = Array.new(0) { "" }
        @open_names = Array.new(0) { "" }
      end

      # A line of the body that is in no method, `code` without comments.
      def follow_line(code, indent)
        if @nested_indent >= 0
          @nested_indent = -1 if indent <= @nested_indent && SourceText.closing_end?(code)
          return nil
        end
        if code.match?(NESTED)
          @nested_indent = indent unless SourceText.one_line_block?(code)
          return nil
        end
        m = code.match(WORD)
        return nil if m.nil?

        rest = m[2].to_s.strip
        hides = m[1].to_s != "public"
        if rest == ""
          @hidden = hides
        elsif !rest.start_with?("def ")
          names = rest.scan(SYMBOLS).map { |found| found[0].to_s }
          words = rest.match(WORDS)
          words[1].to_s.split.each { |name| names << name } if words
          names.each { |name| note(name, hides) }
        end
        nil
      end

      # The `def name` of a line, its visibility written before it or not.
      def follow_def(name, code)
        m = code.match(WORD)
        if @nested_indent < 0
          note(name, m.nil? ? @hidden : m[1].to_s != "public")
        elsif !@open_names.include?(name) && !@hidden_names.include?(name)
          @hidden_names << name
        end
        nil
      end

      private

      def note(name, hides)
        @hidden_names.delete(name)
        @open_names.delete(name)
        hides ? @hidden_names << name : @open_names << name
        nil
      end
    end

    # What the lexical scan found in one controller file.
    class ControllerInfo
      attr_reader :file, :class_name, :superclass_name, :ivars, :callbacks,
                  :includes, :include_lines,
                  :method_names, :module_prefix, :helper_methods, :helper_method_lines, :defs, :def_errors, :layouts,
                  :rate_limit_refs, :unread_includes, :callback_decls, :lift_text, :lift_changed, :hidden_defs,
                  :opening_line

      # includes: the module names of the class's `include` lines, in the
      # order Ruby includes them (`include A, B` includes B first, so B's
      # `included` block runs first: the names of one line are reversed).
      # include_lines: per include, its line number. method_names: the
      # class's instance `def`s. module_prefix: the modules around the
      # class line ("Admin"; "" at the top level).
      # helper_methods: the names of the class's `helper_method` lines,
      # in order, each once, and helper_method_lines the line of each;
      # defs: a HelperDef per instance `def` (its
      # parameters when HelperScan.parse_def reads them, else the name and
      # line); def_errors: per def, HelperScan's message when it could not
      # read the parameters ("" when it could), so a helper_method naming
      # that def is refused with it. layouts: a LayoutDecl per `layout`
      # line of the class, in order. rate_limit_refs: a RateLimitRef per
      # method its `rate_limit` lines name with by:, with:, if: or unless:.
      # unread_includes: "LINE CODE" per `include` of another shape
      # (`include(A)`, one over two lines), refused when it names a concern.
      # callbacks: the methods run_callback runs (before and after
      # callbacks, rate_limit's and rescue_from's with:, allow_browser's
      # block:). callback_decls: a CallbackDecl per declaration, in order.
      # lift_text: the source the scan read, its closures lifted
      # (ClosureLift), and lift_changed whether that differs from the file.
      # hidden_defs: the names of the defs that are not public.
      # opening_line: the line of the class method OldOpening reads, or 0.
      def initialize(file, class_name, superclass_name, ivars, callbacks,
                     includes = Array.new(0) { "" }, include_lines = Array.new(0) { 0 },
                     method_names = Array.new(0) { "" }, module_prefix = "")
        @file = file
        @class_name = class_name
        @superclass_name = superclass_name
        @ivars = ivars
        @callbacks = callbacks
        @includes = includes
        @include_lines = include_lines
        @method_names = method_names
        @module_prefix = module_prefix
        @helper_methods = Array.new(0) { "" }
        @helper_method_lines = Array.new(0) { 0 }
        @defs = HelperScan.no_helper_defs
        @def_errors = Array.new(0) { "" }
        @layouts = ControllerScan.no_layout_decls
        @rate_limit_refs = ControllerScan.no_rate_limit_refs
        @unread_includes = Array.new(0) { "" }
        @callback_decls = CallbackScan.no_decls
        @hidden_defs = Array.new(0) { "" }
        @lift_text = ""
        @lift_changed = false
        @opening_line = 0
      end

      def read_from(lift_text, lift_changed, opening_line)
        @opening_line = opening_line
        @lift_text = lift_text
        @lift_changed = lift_changed
        nil
      end

      # A superclass written bare inside a module, once every controller is
      # scanned (ControllerScan.resolve_superclasses).
      def resolve_superclass(name)
        @superclass_name = name
        nil
      end
    end

    # Reads app/controllers/*.rb line by line (no parsing, design D4), as
    # SourceView gives them (no comments, no heredoc bodies): the `class X <
    # Y` line, every instance variable the code assigns (ivar_names), and
    # its callback declarations (CallbackReader). The closures among their
    # arguments are methods by then (ClosureLift), so what it reads is
    # names. A declaration may run over several lines; one gen cannot read,
    # or would not see, is refused with its file and line (D190; the
    # grammar is in docs/guide/how-it-works.md).
    #
    # It also follows `module A` / `module A::B` lines, each closed by the
    # `end` at its own indentation, so `module Admin` around `class
    # ArticlesController < ApplicationController` is Admin::ArticlesController
    # (the compact `class Admin::ArticlesController` too), and reads the
    # class's `include` lines (concerns), its `helper_method`
    # lines and instance `def`s.
    module ControllerScan
      CLASS_LINE = /\A\s*class\s+([A-Z][\w:]*)\s*<\s*((?:::)?[A-Z][\w:]*)/
      MODULE_LINE = /\A\s*module\s+([A-Z][\w:]*)\s*(?:#.*)?\z/
      INCLUDE_LINE = /\A\s*include\s+([A-Z][\w:]*(?:\s*,\s*[A-Z][\w:]*)*)\s*(?:#.*)?\z/
      # The macros whose arguments gen reads.
      MACROS = %w[before_action after_action around_action prepend_before_action prepend_after_action
                  prepend_around_action append_before_action append_after_action append_around_action
                  skip_before_action skip_after_action skip_around_action rescue_from helper_method layout rate_limit
                  allow_browser protect_from_forgery skip_forgery_protection etag].freeze
      # A method's definition with its visibility before it.
      VISIBILITY = /\A(?:private|protected|public)\s+(?=def\s)/
      # A line opening a method, `private def x` too.
      DEF_OPEN = /\A(?:(?:private|protected|public)\s+)?def\s/
      DEF_NAME = /\A\s*def\s+(?!self\.)([a-z_]\w*[?!]?)/
      RATE_LIMIT_CALL = /\A\s*rate_limit\b/
      # A rate_limit option that names a method, up to its value.
      RATE_LIMIT_BY = /(?:\A|[\s,(])by:\s*/
      RATE_LIMIT_WITH = /(?:\A|[\s,(])with:\s*/
      RATE_LIMIT_IF = /(?:\A|[\s,(])if:\s*/
      RATE_LIMIT_UNLESS = /(?:\A|[\s,(])unless:\s*/
      RATE_LIMIT_SYMBOL = /\A:([a-z_]\w*[?!]?)/
      RATE_LIMIT_NIL = /\Anil\b/
      IVAR_TARGET = /\A@([a-z_]\w*)\z/
      # The variable right before an assignment's operator, `x.y && @a`.
      LAST_IVAR = /(?:\A|[^@\w])@([a-z_]\w*)\z/
      # `rescue Foo => @error`, `for @x in list`.
      RESCUE_IVAR = /\brescue\b[^;]*=>\s*@([a-z_]\w*)/
      FOR_IVAR = /\A\s*for\s+@([a-z_]\w*)\s+in\b/
      # What may stand before the first target of `@a, @b = ...`.
      STATEMENT_WORDS = %w[if elsif unless while until when then do else begin ensure and or not in case].freeze
      # A Symbol argument; `:only => ...` is an option.
      SYMBOL_ARG = /\A:([A-Za-z_]\w*[?!]?)(?!\w)(?!\s*=>)\s*,?\s*/
      RESCUE_WITH = /\A\s*rescue_from\b.*(?:\bwith:\s*|:with\s*=>\s*):(\w+[?!]?)/
      # The method an allow_browser line answers with.
      BROWSER_BLOCK = /\A\s*allow_browser\b.*[\s,(]block:\s*:(\w+[?!]?)/
      BROWSER_BLOCK_OPTION = /[\s,(]block:/
      HELPER_METHOD_CALL = /\A\s*helper_method\b\s*\(?\s*/
      # `layout` followed by the start of an argument: `(`, a quote, `:`,
      # `false` or `nil`, or one gen refuses (a lambda, a constant). A local
      # named layout (`layout ||= x`, `layout if x`, `layout, b = x`) is no
      # declaration.
      LAYOUT_CALL = /\A\s*layout(?:\s*\(|\s+(?=["':A-Z]|->|false\b|nil\b|lambda\b|proc\b))\s*/
      # What follows `layout`: "admin" / 'admin', false, :choose_layout, or
      # nil.
      LAYOUT_ARG = /\A(?:"([^"'\#\\]*)"|'([^"'\#\\]*)'|(false)\b|:([a-z_]\w*[?!]?)|(nil)\b)\s*/
      # `only: [:a, :b]`, `except: %i[a b]`, `only: :a`.
      LAYOUT_OPTION = /\A,\s*(only|except):\s*(\[[^\]]*\]|%i\[[^\]]*\]|:\w+[?!]?)\s*/
      LAYOUT_UNREADABLE = "layout takes a name (layout \"admin\"), false, nil, a lambda, or a method's name (layout :choose_layout), " \
                          "then only: or except:"

      # An empty list of rate_limit references (a new Array each call):
      # the one place that spells the element type out for the compiler.
      def self.no_rate_limit_refs
        Array.new(0) { RateLimitRef.new("", "", "") }
      end

      # An empty list of layout declarations, likewise.
      def self.no_layout_decls
        Array.new(0) { LayoutDecl.new("", "", [], [], 0) }
      end

      # nil when the source has no `class X < Y` line. When a file defines
      # several classes, the one named after the file wins
      # (posts_controller.rb -> PostsController).
      def self.scan_source(file, source)
        expected = Inflector.camelize(File.basename(file, ".rb"))
        class_name = ""
        superclass_name = ""
        prefix = ""
        ivars = []
        includes = Array.new(0) { "" }
        include_lines = Array.new(0) { 0 }
        method_names = Array.new(0) { "" }
        helper_methods = Array.new(0) { "" }
        helper_method_lines = Array.new(0) { 0 }
        defs = HelperScan.no_helper_defs
        def_errors = Array.new(0) { "" }
        layouts = ControllerScan.no_layout_decls
        unread_includes = Array.new(0) { "" }
        path = app_path(file)
        lift = CallbackScan.lifted(file, source)
        view = SourceView.of(path, lift.lift_text)
        lines = view.lines
        chosen = 0
        # The open modules (full names) and their indentation.
        modules = Array.new(0) { "" }
        module_indents = Array.new(0) { 0 }
        # The chosen class's body: its indentation while open, -1 otherwise.
        class_indent = -1
        # The open multi-line `def`'s indentation inside the class, -1 outside one.
        def_indent = -1
        reader = CallbackReader.new(path, view, false)
        visibility = VisibilityReader.new
        number = 0
        lines.each do |line|
          number += 1
          stripped = line.strip
          next if stripped == ""

          indent = SourceText.indent_of(line)
          if class_indent >= 0 && indent <= class_indent && SourceText.closing_end?(stripped)
            class_indent = -1
            def_indent = -1
            next
          end
          if class_indent < 0 && !module_indents.empty? && indent <= module_indents.last &&
             SourceText.closing_end?(stripped)
            modules.pop
            module_indents.pop
            next
          end
          mm = line.match(MODULE_LINE)
          if mm && class_indent < 0
            modules << (modules.empty? ? mm[1].to_s : "#{modules.last}::#{mm[1]}")
            module_indents << indent
            next
          end

          m = line.match(CLASS_LINE)
          if m && class_indent < 0
            outer = modules.empty? ? "" : modules.last.to_s
            full = outer == "" ? m[1].to_s : "#{outer}::#{m[1]}"
            if class_name == "" || full.split("::").last == expected
              class_name = full
              chosen = number
              superclass_name = m[2].to_s
              prefix = outer
              includes = Array.new(0) { "" }
              include_lines = Array.new(0) { 0 }
              method_names = Array.new(0) { "" }
              helper_methods = Array.new(0) { "" }
              helper_method_lines = Array.new(0) { 0 }
              defs = HelperScan.no_helper_defs
              def_errors = Array.new(0) { "" }
              layouts = ControllerScan.no_layout_decls
              unread_includes = Array.new(0) { "" }
              reader = CallbackReader.new(path, view, false)
              visibility = VisibilityReader.new
              class_indent = indent unless stripped.include?(";")
              def_indent = -1
            end
          elsif class_indent >= 0
            refuse_unread(file, view, number, def_indent)
            reader.follow_line(number)
            im = line.match(INCLUDE_LINE)
            if im
              # Module#include takes its arguments last to first.
              im[1].to_s.split(",").reverse.each do |name|
                includes << name.strip
                include_lines << number
              end
            elsif Unread.include_line?(view.codes[number - 1].to_s.strip)
              unread_includes << "#{number} #{view.code_of(number - 1, view.statement_end(number - 1))}"
            end
            visibility.follow_line(view.codes[number - 1].to_s.strip, indent) if def_indent < 0
            dm = stripped.sub(VISIBILITY, "").match(DEF_NAME)
            if dm
              visibility.follow_def(dm[1].to_s, stripped)
              method_names << dm[1].to_s
              defs << def_at(file, lines, number, def_errors)
            end
            helper_method_names(statement_at(view, number)).each do |n|
              next if helper_methods.include?(n)

              helper_methods << n
              helper_method_lines << number
            end
            # Declarations are class-body lines: not a method's (a local
            # named layout is no declaration).
            if def_indent >= 0
              def_indent = -1 if indent <= def_indent && SourceText.closing_end?(stripped)
            elsif stripped.match?(DEF_OPEN)
              def_indent = indent unless one_line_def?(lines, number)
            else
              decl = layout_decl(file, number, statement_at(view, number))
              layouts << decl unless decl.nil?
            end
          end
          ivar_names(view.assignment_code(number - 1)).each { |n| ivars << n unless ivars.include?(n) }
        end
        return nil if class_name == ""

        refuse_outside(file, view, chosen)
        info = ControllerInfo.new(file, class_name, superclass_name, ivars, CallbackScan.callback_methods(reader.decls),
                                  includes, include_lines, method_names, prefix)
        info.read_from(lift.lift_text, lift.lift_changed?, OldOpening.line_in(path, source))
        reader.decls.each { |d| info.callback_decls << d }
        rate_limit_refs = CallbackScan.rate_limits_in(reader.decls)
        helper_methods.each { |n| info.helper_methods << n }
        helper_method_lines.each { |n| info.helper_method_lines << n }
        defs.each { |d| info.defs << d }
        def_errors.each { |e| info.def_errors << e }
        layouts.each { |d| info.layouts << d }
        rate_limit_refs.each { |r| info.rate_limit_refs << r }
        unread_includes.each { |t| info.unread_includes << t }
        visibility.hidden_names.each { |n| info.hidden_defs << n }
        info
      end

      # The statement on line `number` (1-based) of `view`, whole: a
      # declaration's lines joined, any other line as it is.
      def self.statement_at(view, number)
        line = view.lines[number - 1].to_s
        return line if Unread.macro_at(view.codes[number - 1].to_s.strip, MACROS) == ""

        view.text_of(number - 1, view.statement_end(number - 1))
      end

      # The HelperDef of the `def` on line `number` (1-based) of `lines`,
      # its parameter list joined over the lines it runs on: the parameters
      # when HelperScan.parse_def reads them, else the name and line alone
      # (a `*rest` or `...` parameter), and HelperScan's message appended to
      # errors ("" when it read them).
      def self.def_at(file, lines, number, errors)
        text = lines[number - 1].to_s.strip.sub(VISIBILITY, "")
        j = number
        while HelperScan.open_parens(text) > 0 && j < lines.size
          text = "#{text} #{lines[j].to_s.strip}"
          j += 1
        end
        name = HelperScan.def_name(file, number, text)
        parsed = HelperDef.new(name, number, [], [], [], [], "")
        error = ""
        begin
          parsed = HelperScan.parse_def(app_path(file), number, text)
        rescue HelperScan::Error => e
          parsed = HelperDef.new(name, number, [], [], [], [], "")
          error = e.message
        end
        errors << error
        parsed
      end

      # Whether the `def` on line `number` (1-based) of `lines` has no body
      # lines of its own: an endless def or `def x; ...; end`, its
      # parameter list joined over the lines it runs on.
      def self.one_line_def?(lines, number)
        text = lines[number - 1].to_s.strip.sub(/\A(?:private|protected|public)\s+/, "")
        j = number
        while HelperScan.open_parens(text) > 0 && j < lines.size
          text = "#{text} #{lines[j].to_s.strip}"
          j += 1
        end
        return true if HelperScan.endless?(text)

        code = HelperScan.strip_comment(text)
        code.include?(";") && (code.end_with?(" end") || code.end_with?(";end"))
      end

      # The names a `helper_method :a, :b` line declares ([] for any other line).
      def self.helper_method_names(line)
        names = Array.new(0) { "" }
        m = line.match(HELPER_METHOD_CALL)
        return names unless m

        rest = line[m.end(0), line.size - m.end(0)].to_s
        while (s = rest.match(SYMBOL_ARG))
          names << s[1].to_s
          rest = rest[s.end(0), rest.size - s.end(0)].to_s
        end
        names
      end

      # The methods a `rate_limit` statement names with by:, with:, if: and
      # unless:. `by: :client_ip` and `by: :remote_addr` name the client's
      # address, not a method, and `nil` names none. The options are matched
      # outside quoted Strings, so `alert: "try again with: care"` names
      # nothing. Raises ArgumentError, naming `place`, for one of those
      # options given anything but a Symbol or nil.
      def self.rate_limit_refs_of(place, statement)
        refs = ControllerScan.no_rate_limit_refs
        text = SourceText.blank_quoted(statement)
        by = rate_limit_option_value(place, text, RATE_LIMIT_BY, "by")
        refs << RateLimitRef.new("by", by, place) unless by.empty? || by == "client_ip" || by == "remote_addr"
        with = rate_limit_option_value(place, text, RATE_LIMIT_WITH, "with")
        refs << RateLimitRef.new("with", with, place) unless with.empty?
        cond = rate_limit_option_value(place, text, RATE_LIMIT_IF, "if")
        refs << RateLimitRef.new("if", cond, place) unless cond.empty?
        cond = rate_limit_option_value(place, text, RATE_LIMIT_UNLESS, "unless")
        refs << RateLimitRef.new("unless", cond, place) unless cond.empty?
        refs
      end

      # The method name `option:` gives in a rate_limit statement ("" when
      # the option is absent or nil).
      def self.rate_limit_option_value(place, text, pattern, option)
        m = text.match(pattern)
        return "" if m.nil?

        rest = text[m.end(0), text.size - m.end(0)].to_s
        return "" if rest.match?(RATE_LIMIT_NIL)

        s = rest.match(RATE_LIMIT_SYMBOL)
        if s.nil?
          msg = "#{place}: rate_limit #{option}: takes a method's name (#{option}: :name)"
          raise ArgumentError, msg
        end
        s[1].to_s
      end

      def self.blank_quoted(text) = SourceText.blank_quoted(text)

      # The LayoutDecl of a `layout` line (line `number` of `file`); nil for
      # any other line. Raises ArgumentError, naming the line, for a
      # `layout` call gen cannot read (a constant, an interpolated String).
      def self.layout_decl(file, number, line)
        m = line.match(LAYOUT_CALL)
        return nil unless m

        msg = "#{app_path(file)}:#{number}: #{LAYOUT_UNREADABLE}"
        rest = line[m.end(0), line.size - m.end(0)].to_s.strip
        parens = line.match?(/\A\s*layout\s*\(/)
        a = rest.match(LAYOUT_ARG)
        raise ArgumentError, msg unless a

        name = a[1].to_s
        name = a[2].to_s if a[1].nil?
        method = a[4].to_s
        only = Array.new(0) { "" }
        except = Array.new(0) { "" }
        rest = rest[a.end(0), rest.size - a.end(0)].to_s
        while (o = rest.match(LAYOUT_OPTION))
          list = o[2].to_s
          names = list.scan(/[a-z_]\w*[?!]?/)
          names.shift if list.start_with?("%i")
          if o[1].to_s == "only"
            names.each { |n| only << n.to_s }
          else
            names.each { |n| except << n.to_s }
          end
          rest = rest[o.end(0), rest.size - o.end(0)].to_s
        end
        # Then `)` for the parenthesised form, and a comment, quotes and all.
        tail = parens ? /\A\s*\)\s*(?:#.*)?\z/ : /\A\s*(?:#.*)?\z/
        raise ArgumentError, msg unless rest.match?(tail)

        LayoutDecl.new(name, method, only, except, number, !a[5].nil?, "#{app_path(file)}:#{number}")
      end

      # Every controller under dir (recursively), sorted by file path. The
      # files under dir/concerns are concerns (ConcernScan), not controllers.
      def self.scan_dir(dir)
        infos = []
        concerns_dir = "#{dir}/concerns/"
        SourceText.ruby_files(dir).each do |path|
          next if path.start_with?(concerns_dir)

          source = SourceText.ruby_text(path)
          next if ConcernScan.concern_file?(path, source)

          info = scan_source(path, source)
          infos << info unless info.nil?
        end
        resolve_superclasses(infos)
        ConcernScan.resolve_controller_includes(infos, ConcernScan.scan_dir(dir, infos.map { |info| info.file }))
        infos
      end

      # A superclass written bare inside `module Admin` names Admin::X when
      # a scanned controller has that name (the nearest enclosing module
      # first, as Ruby looks it up), else the top-level class.
      def self.resolve_superclasses(infos)
        infos.each do |info|
          prefix = info.module_prefix
          name = info.superclass_name
          if name.start_with?("::")
            info.resolve_superclass(name[2, name.size - 2].to_s)
            next
          end
          next if prefix == ""

          parts = prefix.split("::")
          while parts.size > 0
            candidate = "#{parts.join("::")}::#{name}"
            found = false
            infos.each { |other| found = true if other.class_name == candidate }
            if found
              info.resolve_superclass(candidate)
              break
            end
            parts.pop
          end
        end
        nil
      end

      # "app/controllers/x.rb" for a path under the project root (messages
      # name files as the application sees them, and gen/concerns/** and the
      # manifest are keyed by it). The root is the one Runner is working on
      # (use_root): the path after it, never after an "/app/" that is part
      # of the root itself.
      @root = ""

      def self.use_root(root)
        QueryRewrite.use_root(root)
        @root = root
      end

      def self.app_path(file)
        return file if file.start_with?("app/")

        base = "#{@root}/"
        return file[base.size, file.size - base.size].to_s if @root != "" && file.start_with?(base)

        i = file.index("/app/")
        i.nil? ? file : file[i + 1, file.size - i - 1].to_s
      end

      # The instance variables a line of code (SourceView#codes, or
      # assignment_code for targets continued over lines) assigns, in order:
      # `@x = `, `@x ||= ` and the other operators, every target of `@a,
      # (@b, *@c), d.e = ...`, `rescue Foo => @x` and `for @x in`.
      def self.ivar_names(code)
        names = Array.new(0) { "" }
        return names unless code.include?("@")

        m = code.match(FOR_IVAR)
        names << m[1].to_s if m
        m = code.match(RESCUE_IVAR)
        names << m[1].to_s if m
        i = 0
        while i < code.size
          if code[i, 1] != "="
            i += 1
            next
          end
          nxt = code[i + 1, 1].to_s
          if nxt == "=" || nxt == "~" || nxt == ">"
            # ==, ===, =~, =>
            i += code[i, 3] == "===" ? 3 : 2
            next
          end
          left = i.zero? ? "" : code[0, i].to_s
          i += 1
          prev = left == "" ? "" : left[left.size - 1, 1].to_s
          shift = left.end_with?("<<") || left.end_with?(">>")
          next if prev == "!" || ((prev == "<" || prev == ">") && !shift)

          if shift || left.end_with?("||") || left.end_with?("&&") || left.end_with?("**")
            last_ivar(left[0, left.size - 2].to_s.rstrip, names)
          elsif prev != "" && "+-*/%|&^".include?(prev)
            last_ivar(left[0, left.size - 1].to_s.rstrip, names)
          else
            targets(left.rstrip, names)
          end
        end
        names
      end

      # Adds the variable `left` ends with, if it ends with one.
      def self.last_ivar(left, names)
        m = left.match(LAST_IVAR)
        names << m[1].to_s if m
        nil
      end

      # Adds the variables `left = ...` assigns: every target of a multiple
      # assignment, the last word of anything else (`foo(@a, @b = 1)`).
      def self.targets(left, names)
        parts = HelperScan.split_params(target_list(left))
        if parts.size == 1 && !parts[0].to_s.strip.start_with?("(") && !parts[0].to_s.strip.start_with?("*")
          last_ivar(left, names)
          return nil
        end
        parts.each_with_index do |raw, k|
          next if target?(raw.strip) || (raw.strip == "" && k > 0 && k == parts.size - 1)

          last_ivar(left, names)
          return nil
        end
        parts.each { |raw| target_names(raw.strip, names) }
        nil
      end

      # The text after which `left` can only be the targets of a multiple
      # assignment, "" when they are something else's (an argument list, an
      # Array, the value of another assignment).
      def self.target_list(left)
        depth = 0
        k = left.size - 1
        while k >= 0
          ch = left[k, 1].to_s
          if ch == ")" || ch == "]" || ch == "}"
            depth += 1
          elsif depth > 0
            depth -= 1 if ch == "(" || ch == "[" || ch == "{"
          elsif ch == "=" || ch == "["
            return ""
          elsif ch == "("
            return "" unless group?(left[0, k].to_s)

            break
          elsif ch == "{" || ch == ";" || ch == "|"
            break
          end
          k -= 1
        end
        text = left[k + 1, left.size - k - 1].to_s
        [" then ", " do "].each do |word|
          at = text.rindex(word)
          text = text[at + word.size, text.size - at - word.size].to_s unless at.nil?
        end
        text = text.strip
        word = SourceText.word_at(text, 0)
        while STATEMENT_WORDS.include?(word) && text[word.size, 1] == " "
          text = text[word.size, text.size - word.size].to_s.strip
          word = SourceText.word_at(text, 0)
        end
        text
      end

      # Whether a `(` after `before` groups, rather than opening a call's
      # arguments: `if (@a, @b = x)`, not `foo(@a, b = 1)`.
      def self.group?(before)
        text = before.rstrip
        return true if text == ""

        last = text[text.size - 1, 1].to_s
        return false if last == ")" || last == "]" || last == "}" || last == "?"
        # `save!(@a, b = 1)` is a call; `!(@a, @b = x)` groups.
        bang = last == "!" && text.size == before.size && text.size > 1
        return false if bang && SourceText.word_char?(text[text.size - 2, 1].to_s)
        return true unless SourceText.word_char?(last)
        return false if text.size == before.size

        k = text.size
        k -= 1 while k > 0 && SourceText.word_char?(text[k - 1, 1].to_s)
        STATEMENT_WORDS.include?(text[k, text.size - k].to_s)
      end

      # Whether `text` can be a target: `@a`, `b`, `*c`, `(d, e)`, `f.g`,
      # `h[:i]`; not `foo @a` (a call's argument).
      def self.target?(text)
        body = text.start_with?("*") ? text[1, text.size - 1].to_s.strip : text
        return text == "*" if body == ""

        first = body[0, 1].to_s
        return false unless first == "@" || first == "$" || first == "(" || first == ":" || SourceText.word_char?(first)

        depth = 0
        body.each_char do |ch|
          depth += 1 if ch == "(" || ch == "[" || ch == "{"
          depth -= 1 if ch == ")" || ch == "]" || ch == "}"
          return false if depth == 0 && ch == " "
        end
        true
      end

      # Adds the variables of one target, those of a nested list included.
      def self.target_names(text, names)
        body = text.start_with?("*") ? text[1, text.size - 1].to_s.strip : text
        if body.start_with?("(") && body.end_with?(")")
          HelperScan.split_params(body[1, body.size - 2].to_s).each { |raw| target_names(raw.strip, names) }
          return nil
        end
        m = body.match(IVAR_TARGET)
        names << m[1].to_s if m
        nil
      end

      # Why gen cannot read the declaration `text` (one statement of a
      # class body, `code` its code) that calls `macro`, "" when it can.
      # The callbacks, rate_limit and layout have readers of their own.
      def self.unread_text(macro, text, code)
        case macro
        when "rescue_from"
          return "" if text.match?(RESCUE_WITH) || code.include?("{") || code.include?("&") || code.include?(" do")

          "rescue_from takes a class and a method's name as a Symbol, or a block: rescue_from Klass, with: :name"
        when "helper_method"
          rest = after_symbols(text[macro.size, text.size - macro.size].to_s)
          return "" if rest == "" || rest == ")" || rest.start_with?("if ") || rest.start_with?("unless ")

          "helper_method takes the methods' names as Symbols: helper_method :name, :other"
        when "layout" then LAYOUT_UNREADABLE
        when "allow_browser"
          return "" if !code.match?(BROWSER_BLOCK_OPTION) || text.match?(BROWSER_BLOCK)

          "allow_browser takes a method's name as block: (block: :old_browser), or a lambda"
        else ""
        end
      end

      # What follows the Symbol arguments at the start of `args`.
      def self.after_symbols(args)
        rest = args.strip
        rest = rest[1, rest.size - 1].to_s.lstrip if rest.start_with?("(")
        count = 0
        while (s = rest.match(SYMBOL_ARG))
          count += 1
          comma = s[0].to_s.include?(",")
          rest = rest[s.end(0), rest.size - s.end(0)].to_s
          break unless comma
        end
        rest
      end

      # Raises ArgumentError for a declaration of the class body that would
      # be lost (Unread): line `number` (1-based) of `view`, inside a method
      # when def_indent is its indentation, not -1.
      def self.refuse_unread(file, view, number, def_indent)
        line = view.codes[number - 1].to_s
        code = line.strip
        macro = Unread.macro_at(code, MACROS)
        why = ""
        if def_indent >= 0
          return nil if macro == "" || SourceText.indent_of(line) > def_indent

          why = Unread.swallowed_text(macro)
        else
          last = view.statement_end(number - 1)
          whole = view.code_of(number - 1, last)
          hidden = Unread.hidden_macro(whole, MACROS, macro == "")
          if hidden != ""
            why = Unread.hidden_text(hidden)
          elsif macro != ""
            text = view.text_of(number - 1, last)
            why = unread_text(macro, text, whole) unless macro == "layout" && text.match?(LAYOUT_CALL)
          end
        end
        return nil if why == ""

        msg = "#{app_path(file)}:#{view.origin_of(number)}: #{why}"
        raise ArgumentError, msg
      end

      # Raises ArgumentError for what a file holds outside the controller
      # class gen reads, on line `chosen`: a declaration outside every
      # class, one on a `class` line, another controller that needs gen.
      def self.refuse_outside(file, view, chosen)
        spans = Unread.class_spans(view)
        at = Unread.outside_line(view, MACROS, spans)
        why = at == 0 ? "" : Unread.outside_text(view, Unread.macro_at(view.codes[at - 1].to_s.strip, MACROS))
        spans.each do |span|
          next unless why == ""
          next unless span.span_first == chosen || span.span_super.end_with?("Controller") ||
                      (span.span_super != "" && span.span_name.end_with?("Controller"))

          at = span.span_first
          hidden = Unread.hidden_macro(view.codes[at - 1].to_s.strip, MACROS, false)
          hidden = Unread.buried_macro(view.codes[at - 1].to_s.strip, CallbackScan::CALLED) if hidden == ""
          if hidden != ""
            why = Unread.hidden_text(hidden)
          elsif at != chosen && controller_needs_gen?(view, span)
            why = "gen reads one controller a file; move #{span.span_name} to a file named after it"
          end
        end
        return nil if why == ""

        msg = "#{app_path(file)}:#{view.origin_of(at)}: #{why}"
        raise ArgumentError, msg
      end

      # Whether the class of `span` has what gen/controllers.rb is written
      # from: a declaration or an instance variable.
      def self.controller_needs_gen?(view, span)
        i = span.span_first
        while i < span.span_last
          return true if Unread.macro_at(view.codes[i].to_s.strip, MACROS) != ""
          return true unless ivar_names(view.assignment_code(i)).empty?

          i += 1
        end
        false
      end

      # The method a rescue_from's with: or an allow_browser's block: names.
      def self.handler_names(statement)
        names = Array.new(0) { "" }
        m = statement.match(RESCUE_WITH)
        m = SourceText.blank_quoted(statement).match(BROWSER_BLOCK) if m.nil?
        names << m[1].to_s if m
        names
      end

      # Keeps file order but moves each class after its superclass, so the
      # file is loadable top to bottom (CRuby needs the superclass defined).
      def self.parents_first(infos)
        pending = infos.dup
        ordered = []
        until pending.empty?
          ready = pending.select { |i| ConcernScan.controller_named(pending, i.superclass_name).nil? }
          ready = pending.dup if ready.empty?   # a cycle: give up on ordering
          ready.each do |i|
            ordered << i
            pending.delete(i)
          end
        end
        ordered
      end
    end
  end
end
