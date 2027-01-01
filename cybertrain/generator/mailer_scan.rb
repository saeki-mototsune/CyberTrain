require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/inflector"
require "cybertrain/generator/helper_scan"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/mailer_body"
require "cybertrain/generator/mailer_lift"

module Cybertrain
  module Gen
    # One action of a mailer class: its name, its parameter list as
    # written between the parentheses (`user, greeting = "Hi", copy: false`,
    # "" for none), and the arguments that pass those parameters on
    # (`user, greeting, copy: copy`). A `*` or `**` without a name has one
    # there.
    class MailerAction
      attr_reader :action_name, :action_params, :action_args

      def initialize(action_name, action_params, action_args)
        @action_name = action_name
        @action_params = action_params
        @action_args = action_args
      end
    end

    # What the scan found for one mailer class (docs/design.md D98, D292):
    # its full name and file, its superclass's full name
    # ("Cybertrain::Mailer::Base", "ActionMailer::Base", "ApplicationMailer"
    # or another mailer), what its body declares and defines (MailerBody), the
    # keyword of each enclosing name segment (JobInfo#scope_keywords) and its
    # name as its line has it (JobInfo#own_name).
    class MailerInfo
      attr_reader :mailer_file, :mailer_name, :mailer_super, :mailer_body, :mailer_scopes, :mailer_own

      def initialize(mailer_file, mailer_name, mailer_super, mailer_body, mailer_scopes, mailer_own)
        @mailer_file = mailer_file
        @mailer_name = mailer_name
        @mailer_super = mailer_super
        @mailer_body = mailer_body
        @mailer_scopes = mailer_scopes
        @mailer_own = mailer_own
      end

      def mailer_actions = @mailer_body.mailer_actions

      def mailer_ivars = @mailer_body.mailer_ivars

      # The name of a layout written as a String, "" for none.
      def mailer_layout_name
        code = @mailer_body.mailer_layout_code
        code.start_with?("\"") ? code[1, code.size - 2].to_s : ""
      end

      # Whether a method answers the layout's name.
      def mailer_layout_method? = @mailer_body.mailer_layout_code.end_with?(".to_s")
    end

    # Reads app/mailers/**/*.rb as text (docs/design.md D4, D98), as JobScan
    # reads app/jobs: every class that descends from Cybertrain::Mailer::Base
    # (directly, through ApplicationMailer, or through another mailer
    # class), wherever it sits in a file. Per class: the public instance
    # `def`s (its actions; everything after a `private` or `protected` line
    # up to a `public` one is skipped, and so is `private def x`), each
    # with its parameter list on its line (or continued over the lines its
    # parentheses stay open), the `@name =` assignments of its whole body,
    # its declarations (MailerDeclarations) and those of the concerns of
    # app/mailers/concerns it includes. The files are read as MailerLift
    # leaves them: a closure is a method's name. A module (the mailers
    # `generate authentication` writes) or a class that descends from none of
    # these is left alone. A superclass must load before its subclass:
    # application_mailer.rb loads first, then the other files in path order.
    module MailerScan
      class Error < StandardError
      end

      BASE = "Cybertrain::Mailer::Base"
      # BASE and its other name (cybertrain/action_mailer.rb).
      BASES = [BASE, "ActionMailer::Base"].freeze
      MACROS = MailerLift::MACROS

      # The instance methods Mailer::Base defines and gen/mailers.rb writes:
      # an action may not take one of these names (script/check-reserved-names
      # keeps the list in step with cybertrain/mailer/base.rb).
      RESERVED_ACTIONS = ["action_name", "attachments", "call_helper_method", "default_i18n_subject",
                          "email_address_with_name", "find_view", "headers", "helper_method?", "mail", "mail_format=",
                          "mail_halted?", "mail_halts?", "mail_options", "mail_rescued?", "mail_views",
                          "mailer_class_name", "mailer_default", "mailer_default_names",
                          "mailer_layout", "mailer_path", "mailer_result", "mailer_setup", "mailer_view_dirs",
                          "message", "missing_view", "params", "process", "render", "render_named", "render_parts", "render_view",
                          "rescue_mail", "view_assigns"]

      # The class methods gen/mailers.rb writes, Mailer::Base's macros, and
      # the class's own constructor: no action may be named so either.
      RESERVED_CLASS_METHODS = ["after_action", "around_action", "before_action", "default", "helper", "helper_method",
                                "html_body?", "layout", "new", "rescue_from", "skip_after_action", "skip_around_action",
                                "skip_before_action", "with"]
      # A `def` behind a visibility or `helper_method`, in order.
      DEF_LINE = /\A((?:(?:private|protected|public|helper_method)\s+)*)def\s/
      INCLUDE = /\Ainclude[\s(]+([A-Z][\w:]*(?:\s*,\s*[A-Z][\w:]*)*)\s*\)?\z/

      def self.empty_action
        MailerAction.new("", "", "")
      end

      def self.empty_info
        MailerInfo.new("", "", "", MailerBody.new, Array.new(0) { "" }, "")
      end

      # The text of a file of app/mailers as the scan reads it.
      def self.mailer_text(path)
        MailerLift.lifted(path, SourceText.ruby_text(path)).lift_text
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Every mailer class under dir (app/mailers), in load order.
      def self.scan_dir(dir)
        infos = Array.new(0) { empty_info }
        files = SourceText.ruby_files(dir)
        return infos if files.empty?

        base_file = "#{dir}/application_mailer.rb"
        ordered = Array.new(0) { "" }
        ordered << base_file if files.include?(base_file)
        files.each { |path| ordered << path unless path == base_file || MailerLift.concern?(path) }
        spans = Array.new(0) { JobScan.empty_class }
        ordered.each { |path| JobScan.class_definitions(path, mailer_text(path)).each { |d| spans << d } }
        parents = mailer_parents(spans)
        return infos if parents.all? { |parent| parent == "" }

        names = Array.new(0) { "" }
        concerns = Array.new(0) { MailerBody.new }
        errors = error_classes(dir, files, base_file)
        files.each do |path|
          next unless MailerLift.concern?(path)

          names << JobScan.concern_name(path, "#{dir}/concerns/")
          concerns << scan_concern(path, names.last.to_s, errors)
        end
        spans.each_with_index do |d, i|
          next if parents[i] == ""

          check_parent(d, spans, parents[i], ordered)
          view = mailer_view(d.defined_file, mailer_text(d.defined_file))
          refuse_outside(d.defined_file, view)
          body = MailerBody.new
          read_body(body, view, d, names, concerns, errors) unless d.defined_one_line
          infos << MailerInfo.new(d.defined_file, d.defined_name, parents[i], body, d.defined_scopes, d.defined_own)
        end
        infos
      end

      # What a `rescue_from` may name (JobScan.resolve_class): the classes of
      # the application, and the files that are loaded before the mailers.
      class ErrorClasses
        attr_reader :known_classes, :known_early, :known_base

        def initialize(known_classes, known_early, known_base)
          @known_classes = known_classes
          @known_early = known_early
          @known_base = known_base
        end
      end

      def self.error_classes(dir, files, base_file)
        app = File.dirname(dir)
        root = File.dirname(app)
        early = SourceText.ruby_files("#{app}/models") + SourceText.ruby_files("#{app}/jobs")
        JobScan.config_files(root).each { |path| early << path unless early.include?(path) }
        sources = SourceText.ruby_files(app)
        (SourceText.ruby_files("#{root}/lib") + early).each { |path| sources << path unless sources.include?(path) }
        defined = Array.new(0) { JobScan.empty_class }
        sources.each do |path|
          text = files.include?(path) ? mailer_text(path) : SourceText.ruby_text(path)
          JobScan.class_definitions(path, text).each { |d| defined << d }
        end
        ErrorClasses.new(defined, early, base_file)
      end

      # SourceView's refusal as an Error of this scan.
      def self.mailer_view(file, source)
        SourceView.of(file, source)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Raises Error for a macro of a mailer's file outside every class,
      # where read_body does not look (D190), and for one on a `class` line.
      def self.refuse_outside(file, view)
        spans = Unread.class_spans(view)
        at = Unread.outside_line(view, MACROS, spans)
        unless at == 0
          macro = Unread.macro_at(view.codes[at - 1].to_s.strip, MACROS)
          raise Error, "#{file}:#{view.origin_of(at)}: " + Unread.outside_text(view, macro)
        end
        spans.each do |span|
          hidden = Unread.hidden_macro(view.codes[span.span_first - 1].to_s.strip, MACROS, false)
          raise Error, "#{file}:#{view.origin_of(span.span_first)}: " + Unread.hidden_text(hidden) if hidden != ""
        end
        nil
      end

      # Per span, its superclass's full name when it is a mailer class (BASE
      # or another span that is one), else "" (JobScan.job_parents' fixed
      # point).
      def self.mailer_parents(spans)
        parents = Array.new(0) { "" }
        spans.each { parents << "" }
        changed = true
        while changed
          changed = false
          spans.each_with_index do |d, i|
            next unless parents[i] == ""

            parent = mailer_parent(d, spans, parents)
            next if parent == ""

            parents[i] = parent
            changed = true
          end
        end
        parents
      end

      def self.mailer_parent(d, spans, parents)
        written = d.defined_super
        return "" if written == ""

        name = written.start_with?("::") ? written[2, written.size - 2].to_s : written
        return name if BASES.include?(name)

        JobScan.lexical_candidates(written, d.defined_name).each do |candidate|
          spans.each_with_index do |other, j|
            next unless other.defined_name == candidate

            return parents[j] == "" ? "" : candidate
          end
        end
        ""
      end

      # A mailer whose mailer superclass loads after it is refused.
      def self.check_parent(d, spans, parent, ordered)
        return nil if BASES.include?(parent)

        spans.each do |p|
          next unless p.defined_name == parent
          return nil if p.defined_file == d.defined_file && p.defined_line < d.defined_line
          if p.defined_file != d.defined_file && ordered.index(p.defined_file).to_i < ordered.index(d.defined_file).to_i
            return nil
          end

          message = "#{d.defined_file}:#{d.defined_line}: #{d.defined_super} is defined in #{p.defined_file}, which does not " \
                    "load before this mailer -- define it in app/mailers/application_mailer.rb, above it in this file, " \
                    "or in a file that sorts before this one"
          raise Error, message
        end
        nil
      end

      # What the concern `name` declares in its `included do` and defines.
      def self.scan_concern(path, name, errors)
        view = mailer_view(path, mailer_text(path))
        body = MailerBody.new
        none = Array.new(0) { "" }
        own = name.split("::").last.to_s
        view.codes.each_with_index do |code, i|
          if code.match?(JobLift::INCLUDED)
            block = DefinedClass.new(name, path, i + 1, "", SourceText.indent_of(code), false, none)
            read_body(body, view, block, none, Array.new(0) { body }, errors)
          elsif code.match?(JobLift::CLASS_METHODS)
            body.mailer_modules << name
          elsif code.strip.start_with?("module ") && code.strip.split("::").last.to_s.delete_prefix("module ") == own
            block = DefinedClass.new(name, path, i + 1, "", SourceText.indent_of(code), false, none)
            read_body(body, view, block, none, Array.new(0) { body }, errors)
          end
        end
        body
      end

      # Reads the body of mailer class `d` into `body`: its declarations,
      # actions, methods and instance variables, with nested classes and
      # modules skipped (a nested mailer is a span of its own) and method
      # bodies read for instance variables only.
      def self.read_body(body, view, d, names, concerns, errors)
        file = d.defined_file
        skip_indent = -1
        def_indent = -1
        hidden = false
        i = d.defined_line
        while i < view.codes.size
          code = view.codes[i].to_s
          at = i
          i += 1
          line = code.strip
          next if line == ""

          indent = SourceText.indent_of(code)
          if skip_indent >= 0
            skip_indent = -1 if indent == skip_indent && SourceText.closing_end?(line)
            next
          end
          break if indent <= d.defined_indent && SourceText.closing_end?(line)

          ControllerScan.ivar_names(view.assignment_code(at)).each do |n|
            body.mailer_ivars << n unless body.mailer_ivars.include?(n)
          end
          place = "#{file}:#{view.origin_of(at + 1)}"
          macro = Unread.macro_at(line, MACROS)
          if def_indent >= 0
            raise Error, "#{place}: " + Unread.swallowed_text(macro) if macro != "" && indent <= def_indent

            def_indent = -1 if indent <= def_indent && SourceText.closing_end?(line)
            next
          end
          behind = Unread.hidden_macro(line, MACROS, macro == "")
          raise Error, "#{place}: " + Unread.hidden_text(behind) if behind != ""

          if SourceText.opens_block?(line) || code.match?(JobLift::INCLUDED) || code.match?(JobLift::CLASS_METHODS)
            skip_indent = indent unless SourceText.one_line_block?(line)
            next
          end
          hidden = line != "public" if %w[private protected public].include?(line)
          if macro != ""
            last = view.statement_end(at)
            defines = line.match?(DEF_LINE)
            last = at if defines
            i = last + 1
            from = errors_at(errors, d, view, at)
            declare(body, macro, view.text_of(at, last), view.code_of(at, last), place, from)
            next unless defines
          end
          included = line.match(INCLUDE)
          unless included.nil?
            included[1].to_s.split(",").each { |written| include_concern(body, d, written.strip, names, concerns) }
            next
          end
          words = line.match(DEF_LINE)
          next if words.nil?

          read_def(body, view, d, at, words[1].to_s, hidden)
          def_indent = indent if ModelScan.def_opens_body?(line.delete_prefix(words[1].to_s))
        end
        nil
      end

      def self.include_concern(body, d, written, names, concerns)
        JobScan.lexical_candidates(written, "#{d.defined_name}::_").each do |name|
          k = names.index(name)
          next if k.nil?

          body.absorb(concerns[k])
          return nil
        end
        nil
      end

      def self.errors_at(errors, d, view, at)
        JobErrorNames.new(d.defined_file, at + 1, view.origin_of(at + 1), d.defined_name, errors.known_classes,
                          errors.known_early, errors.known_base)
      end

      def self.declare(body, macro, text, code, place, errors)
        MailerDeclarations.read_declaration(body, macro, text, code, place, errors)
      rescue ArgumentError => e
        raise Error, e.message
      rescue JobScan::Error => e
        # JobScan.resolve_class's refusal.
        text = e.message.sub("before this job", "before this mailer")
        raise Error, text.sub("app/jobs/application_job.rb", "app/mailers/application_mailer.rb")
      end

      # Notes the method that line `at` (an index) defines; `words` stands
      # before its `def`.
      def self.read_def(body, view, d, at, words, hidden)
        text = view.lines[at].to_s.strip
        text = text[words.size, text.size - words.size].to_s
        k = at + 1
        while HelperScan.open_parens(text) > 0 && k < view.lines.size
          text = "#{text} #{view.lines[k].to_s.strip}"
          k += 1
        end
        line = view.origin_of(at + 1)
        name = ModelScan.def_name(text)
        if name == ""
          reserved_class_method!(d.defined_file, line, text) if text.start_with?("def self.")
          return nil
        end
        body.mailer_methods[name] = MailerMethod.new(d.defined_file, line, text)
        hidden = words.include?("private ") || words.include?("protected ") || (hidden && !words.include?("public "))
        return nil if hidden || !action_name?(name) || name.match?(MailerDeclarations::LIFTED)
        # A module's method is no action of the concern itself, but of the
        # class that includes it, as in Rails.
        return nil if body.mailer_actions.any? { |a| a.action_name == name }

        body.mailer_actions << action_at(d.defined_file, line, text, name)
        nil
      end

      # A name an action may have: a plain method name (not a setter, an
      # operator or `initialize`); a reserved one raises.
      def self.action_name?(name)
        return false if name == "" || name == "initialize" || name.end_with?("=")

        first = name[0, 1]
        first == "_" || (first >= "a" && first <= "z")
      end

      # The MailerAction of a `def` (its parameter list joined over lines).
      def self.action_at(file, lineno, text, name)
        if RESERVED_ACTIONS.include?(name) || RESERVED_CLASS_METHODS.include?(name)
          message = "#{file}:#{lineno}: #{name} is a method of Cybertrain::Mailer::Base or one gen/mailers.rb writes; " \
                    "give the action another name"
          raise Error, message
        end
        rest = text[4, text.size - 4].to_s.lstrip
        rest = rest[name.size, rest.size - name.size].to_s
        params = ""
        if rest.start_with?("(")
          params = HelperScan.inside_parens(rest).strip
        elsif rest.start_with?(" ") && !rest.lstrip.start_with?("=") && !rest.lstrip.start_with?(";") &&
              !rest.lstrip.start_with?("#") && rest.strip != ""
          params = MailerScan.before_semicolon(HelperScan.strip_comment(rest)).strip
        end
        written = Array.new(0) { "" }
        args = Array.new(0) { "" }
        HelperScan.split_params(params).each do |raw_param|
          param = raw_param.strip
          next if param == ""

          if param.start_with?("&") || param == "..."
            message = "#{file}:#{lineno}: #{name}: a mailer action takes no block and no `...`: its mail may be built " \
                      "later, by a job"
            raise Error, message
          end
          param = "*rest__args" if param == "*"
          param = "**rest__options" if param == "**"
          written << param
          km = param.match(/\A([a-z_]\w*):/)
          if param.start_with?("*")
            args << param
          elsif km
            args << "#{km[1]}: #{km[1]}"
          else
            om = param.match(/\A([a-z_]\w*)/)
            raise Error, "#{file}:#{lineno}: #{name}: cannot read the parameter '#{param}'" if om.nil?

            args << om[1].to_s
          end
        end
        MailerAction.new(name, written.join(", "), args.join(", "))
      end

      # `text` up to its first `;` outside quotes and brackets (the end of a
      # parenthesis-free parameter list: `def welcome user; mail(...); end`).
      def self.before_semicolon(text)
        depth = 0
        quote = ""
        i = 0
        while i < text.size
          ch = text[i, 1]
          if quote != "" && ch == "\\"
            i += 1 # an escaped character inside a String ("a\";b")
          elsif quote != ""
            quote = "" if ch == quote
          elsif ch == "\"" || ch == "'"
            quote = ch
          elsif ch == "(" || ch == "[" || ch == "{"
            depth += 1
          elsif ch == ")" || ch == "]" || ch == "}"
            depth -= 1
          elsif ch == ";" && depth <= 0
            return text[0, i].to_s
          end
          i += 1
        end
        text
      end

      # `def self.with` and the like collide with the generated class methods.
      def self.reserved_class_method!(file, lineno, text)
        name = ModelScan.word_at(text, 9)
        return nil unless RESERVED_CLASS_METHODS.include?(name)

        raise Error, "#{file}:#{lineno}: #{name} is a class method gen/mailers.rb writes into every mailer; give the method another name"
      end

      # The subject a mail without one gets when the dictionary has none
      # ("welcome_email" -> "Welcome email"), as Mailer::Base.default_subject
      # writes it.
      def self.humanized(action)
        words = action.tr("_", " ")
        return "" if words.empty?

        "#{words[0, 1].to_s.upcase}#{words[1, words.size - 1]}"
      end

      # The view directory of a mailer ("Admin::NoticeMailer" -> "admin/notice_mailer").
      def self.view_path(name)
        Inflector.underscore(name)
      end

      # As JobScan.class_names.
      def self.class_names(root)
        scan_dir("#{root}/app/mailers").map { |info| JobScan::WrittenName.new(info.mailer_name, info.mailer_own) } +
          JobScan.concern_names("#{root}/app/mailers/concerns")
      end

      # As JobScan.framework_files, for the classes the `rescue_from`s name.
      def self.framework_files(infos)
        files = Array.new(0) { "" }
        infos.each do |info|
          info.mailer_body.mailer_rescues.each do |taken|
            taken.taken_errors.each do |name|
              file = JobScan.framework_file(name)
              next if file == "" || files.include?(file) || JobScan::PRELOADED_FILES.include?(file)

              files << file
            end
          end
        end
        files.sort
      end

      # The directories of app/views the class's views are in, each with its
      # "/": what an ancestor prepends after the class's own, and what it
      # appends before.
      def self.view_dirs(info, infos)
        dirs = [""]
        ([info] + ancestors(info, infos)).reverse.each do |owner|
          dirs = owner.mailer_body.mailer_prepended + dirs + owner.mailer_body.mailer_appended
        end
        dirs.uniq
      end

      # Where the views of its actions may be ("user_mailer",
      # "mailers/user_mailer").
      def self.view_paths(info, infos)
        view_dirs(info, infos).map { |dir| "#{dir}#{view_path(info.mailer_name)}" }
      end

      # The mailers `info` inherits from, nearest first.
      def self.ancestors(info, infos)
        out = Array.new(0) { empty_info }
        name = info.mailer_super
        while !BASES.include?(name) && out.size < infos.size
          found = false
          infos.each do |other|
            next unless other.mailer_name == name

            out << other
            name = other.mailer_super
            found = true
            break
          end
          break unless found
        end
        out
      end
    end
  end
end
