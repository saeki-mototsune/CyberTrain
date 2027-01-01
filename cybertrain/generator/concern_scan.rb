require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/helper_scan"
require "cybertrain/generator/concern_hook"
require "cybertrain/generator/declaration_lines"
require "cybertrain/generator/concern_methods"

module Cybertrain
  module Gen
    # What the lexical scan found in one concern: a module of
    # app/controllers/concerns (or a module-only file elsewhere under
    # app/controllers) written the Rails way,
    #
    #     module AdminGate
    #       extend ActiveSupport::Concern
    #       include Stamped
    #
    #       included do
    #         before_action :require_admin
    #       end
    #
    #       class_methods do
    #         def per_page = 50
    #       end
    #
    #       def require_admin = ...
    #     end
    #
    # included_body: the lines between `included do` and its `end`, as
    # written, and included_line_numbers the line number of each;
    # class_method_lines: those of `class_methods do`, and
    # class_method_body_lines the lines' numbers in the file;
    # class_method_names / class_method_line_numbers its `def`s;
    # concern_includes / include_line_numbers: the module's own `include`
    # lines; concern_ivars: the `@x =` of its methods; concern_callbacks: the
    # methods run_callback runs for them (CallbackScan.callback_methods);
    # concern_defs: its instance methods (a HelperDef each: the parameters
    # when HelperScan.parse_def reads them, else the name and line);
    # concern_def_errors: per def, HelperScan's message when it could not
    # read the parameters ("" when it could);
    # concern_callback_decls: a CallbackDecl per declaration of the `included`
    # body and of the class methods, in order (decl_within tells them
    # apart); concern_lift_text: the source the scan read, its closures
    # lifted (ClosureLift); block_starts /
    # block_ends: the first and last line numbers of each `included do ...
    # end` and `class_methods do ... end` block (the lines gen/concerns/**
    # leaves blank); concern_layouts: a LayoutDecl per `layout` line of the
    # `included` body (its line number in the concern's file);
    # concern_rate_limit_refs: a RateLimitRef per method the body's
    # `rate_limit` lines name with by:, with:, if: or unless: (the with:
    # names are in concern_callbacks too); concern_unread_includes: the
    # module's `include`s of another shape (ControllerInfo#unread_includes);
    # concern_hidden_defs: the names of its methods that are not public;
    # concern_scopes: the lines that open it, the outer first, without a
    # superclass ("class Post", "module Expiry"; "module Post::Expiry").
    class ConcernInfo
      attr_reader :concern_file, :concern_name, :concern_line, :included_body,
                  :included_line_numbers, :class_method_lines,
                  :class_method_names, :class_method_line_numbers, :concern_includes, :include_line_numbers,
                  :concern_ivars, :concern_callbacks, :concern_defs, :concern_def_errors, :concern_callback_decls,
                  :concern_lift_text,
                  :block_starts, :block_ends, :concern_layouts, :concern_rate_limit_refs,
                  :concern_unread_includes, :concern_hidden_defs, :class_method_body_lines, :concern_scopes

      def initialize(concern_file, concern_name, concern_line)
        @concern_file = concern_file
        @concern_name = concern_name
        @concern_line = concern_line
        @included_body = Array.new(0) { "" }
        @included_line_numbers = Array.new(0) { 0 }
        @class_method_lines = Array.new(0) { "" }
        @class_method_body_lines = Array.new(0) { 0 }
        @class_method_names = Array.new(0) { "" }
        @class_method_line_numbers = Array.new(0) { 0 }
        @concern_includes = Array.new(0) { "" }
        @include_line_numbers = Array.new(0) { 0 }
        @concern_ivars = Array.new(0) { "" }
        @concern_callbacks = Array.new(0) { "" }
        @concern_defs = HelperScan.no_helper_defs
        @concern_def_errors = Array.new(0) { "" }
        @concern_callback_decls = CallbackScan.no_decls
        @concern_lift_text = ""
        @block_starts = Array.new(0) { 0 }
        @block_ends = Array.new(0) { 0 }
        @concern_layouts = ControllerScan.no_layout_decls
        @concern_rate_limit_refs = ControllerScan.no_rate_limit_refs
        @concern_unread_includes = Array.new(0) { "" }
        @concern_hidden_defs = Array.new(0) { "" }
        @concern_scopes = Array.new(0) { "" }
      end

      # From the names of the modules open at its line, each a full one, and
      # the class around them ("" for none).
      def open_in(modules, wrapper)
        @concern_scopes << "class #{wrapper}" unless wrapper == ""
        outer = wrapper
        modules.each do |name|
          @concern_scopes << "module #{outer == "" ? name : name.delete_prefix("#{outer}::")}"
          outer = name
        end
        nil
      end

      # The source the scan read.
      def read_from(lift_text)
        @concern_lift_text = lift_text
        nil
      end

      # Once the body is read: what its declarations name.
      def name_callbacks
        CallbackScan.callback_methods(@concern_callback_decls).each { |n| @concern_callbacks << n }
        CallbackScan.rate_limits_in(@concern_callback_decls).each { |ref| @concern_rate_limit_refs << ref }
        nil
      end
    end

    # A module that extends ActiveSupport::Concern: its full name, the line
    # and the indentation it starts at.
    class ConcernPlace
      # place_extends: the line of its `extend`. place_class: the class
      # around it, "" for none. place_beside: the classes of the file outside
      # it. place_word / place_block: its first `included` or other block of
      # a concern, and the line of it (0 for none). place_scopes: as
      # ConcernInfo's concern_scopes. place_wrapped: whether nothing but the
      # module stands in the class around it.
      attr_reader :place_name, :place_line, :place_indent, :place_extends, :place_class, :place_beside, :place_word,
                  :place_block, :place_scopes, :place_wrapped

      def initialize(place_name, place_line, place_indent)
        @place_name = place_name
        @place_line = place_line
        @place_indent = place_indent
        @place_extends = 0
        @place_class = ""
        @place_beside = Array.new(0) { "" }
        @place_word = ""
        @place_block = 0
        @place_scopes = Array.new(0) { "" }
        @place_wrapped = false
      end

      def assign_extend_line(line)
        @place_extends = line
        nil
      end

      def assign_class(name, wrapped)
        @place_class = name
        @place_wrapped = wrapped
        nil
      end

      def assign_block(word, line)
        @place_word = word
        @place_block = line
        nil
      end
    end

    # Reads an application's concerns line by line, as ControllerScan reads
    # its controllers (no parsing: a block ends at the `end` of its own
    # indentation; what it cannot read is refused, D190), and expands `include` lines into the concerns they
    # bring in (Gen::ConcernsEmitter writes the result).
    module ConcernScan
      INCLUDED_OPEN = /\A\s*included\s+do\s*(?:\|\s*\w*\s*\|)?\s*(?:#.*)?\z/
      CLASS_METHODS_OPEN = /\A\s*class_methods\s+do\s*(?:#.*)?\z/
      # The blocks of ActiveSupport::Concern, in any spelling.
      BLOCKS = %w[included class_methods prepended].freeze
      CLASS_METHODS_MODULE = /\A\s*module\s+ClassMethods\b/

      # An empty list of concerns (a new Array each call): the one place
      # that spells the element type out for the compiler.
      def self.no_concern_infos
        Array.new(0) { ConcernInfo.new("", "", 0) }
      end

      # Every concern under dir (an app/controllers): the files of
      # dir/concerns, then each other file under dir that is a concern or
      # defines no controller class, sorted by file within each group.
      # controller_files: the files a scan already found a controller class
      # in, not read again.
      def self.scan_dir(dir, controller_files = Array.new(0) { "" })
        resolved(files_in(dir, controller_files))
      end

      # The same of several folders, whose concerns may include each other.
      # class_files: files that hold a class, whatever module is around it.
      def self.scan_dirs(dirs, class_files)
        infos = ConcernScan.no_concern_infos
        dirs.each { |dir| files_in(dir, class_files).each { |info| infos << info } }
        resolved(infos)
      end

      # Whether the application's file is one of the models' or the form
      # objects', whose concerns are read alike.
      def self.of_models?(path) = path.start_with?("app/models/") || path.start_with?("app/forms/")

      def self.files_in(dir, controller_files)
        infos = ConcernScan.no_concern_infos
        concerns_dir = "#{dir}/concerns/"
        files = SourceText.ruby_files(dir)
        files.each do |path|
          next unless path.start_with?(concerns_dir)

          source = SourceText.ruby_text(path)
          concern_file?(path, source)
          info = scan_source(path, source)
          infos << info unless info.nil?
        end
        files.each do |path|
          next if path.start_with?(concerns_dir) || controller_files.include?(path)

          source = SourceText.ruby_text(path)
          next unless concern_file?(path, source) || !holds_class?(path, source)

          info = scan_source(path, source)
          infos << info unless info.nil?
        end
        infos
      end

      # The concerns with the names of their `include` lines resolved.
      def self.resolved(infos)
        infos.each do |info|
          nesting = lookup_nesting(info.concern_name, enclosing(info.concern_name))
          place = ControllerScan.app_path(info.concern_file)
          info.concern_unread_includes.each { |t| refuse_unread_include(t, infos, place) }
          info.concern_includes.each_with_index do |name, k|
            info.concern_includes[k] = resolve_include(name, nesting, infos, "#{place}:#{info.include_line_numbers[k]}: ")
          end
        end
        infos
      end

      # Whether the source defines a class that inherits from another: a
      # controller's, a model's.
      def self.holds_class?(path, source)
        app = ControllerScan.app_path(path)
        # A controller's file is read as one, for what gen refuses in it.
        return !ControllerScan.scan_source(path, source).nil? unless of_models?(app)

        SourceView.of(app, source).lines.any? { |line| line.match?(ControllerScan::CLASS_LINE) }
      end

      # Whether the source is a concern's: one of its modules extends
      # ActiveSupport::Concern, and the file is not that of another class
      # (what else stands there, `class Refused < StandardError; end`, is
      # plain Ruby).
      # @raise [ArgumentError] for a concern gen would lose: one in a class's
      #   own file, or beside another concern
      def self.concern_file?(path, source)
        places = places_in(path, source)
        return false if places.empty?

        base = File.basename(path, ".rb").delete("_")
        place = places[0]
        owner = place.place_class
        # A class around the module alone is the module's namespace, in any
        # file but the class's own.
        owner = "" if place.place_wrapped && owner.split("::").last.to_s.downcase != base
        owner = own_class(place, base) if owner == "" && place.place_name.split("::").last.to_s.downcase != base
        places.each do |other|
          next if (owner == "" && other.equal?(place)) || other.place_block == 0

          why = owner == "" ? "beside #{place.place_name}" : "in the file of #{owner}"
          raise ArgumentError, "#{ControllerScan.app_path(path)}:#{other.place_line}: gen reads a concern from a file of " \
                               "its own, and #{other.place_name}, whose #{other.place_word} block it would lose, " \
                               "stands #{why}; move the module to a file of its name"
        end
        owner == ""
      end

      # The class the file is named for, among those beside the module of
      # `place`; "" for none.
      def self.own_class(place, base)
        place.place_beside.each { |name| return name if name.split("::").last.to_s.downcase == base }
        ""
      end

      # The modules of the source that extend ActiveSupport::Concern, the
      # outer first.
      def self.places_in(path, source)
        found = Array.new(0) { ConcernPlace.new("", 0, 0) }
        return found unless source.include?("ActiveSupport::Concern")

        tokens = LiftTokens.of(path, source)
        if tokens.fault_line > 0 && source.match?(/^[ \t]*extend\b.*ActiveSupport::Concern\b/)
          raise ArgumentError, "#{ControllerScan.app_path(path)}:#{tokens.fault_line}: gen cannot read this concern: what " \
                               "the line opens or closes has no counterpart it finds"
        end
        opens = Array.new(0) { 0 }
        tokens.token_words.each_with_index do |w, k|
          opens << k if (w == "module" || w == "class") && tokens.keyword?(k) && tokens.word(k + 1) != "<<" &&
                        tokens.close_of(k) > k
        end
        opens.each do |k|
          next unless tokens.word(k) == "module"

          at = extends_at(tokens, k)
          next if at < 0

          line = tokens.line_of(tokens.from_of(k))
          place = ConcernPlace.new(name_at(tokens, opens, k), line, tokens.indent_on(line))
          place.assign_extend_line(tokens.line_of(tokens.from_of(at)))
          opens.each do |other|
            if other <= k && tokens.close_of(other) >= tokens.close_of(k)
              place.place_scopes << "#{tokens.word(other)} #{written_name(tokens, other)}"
            end
            next unless tokens.word(other) == "class"

            if other < k && tokens.close_of(other) > k
              place.assign_class(name_at(tokens, opens, other), wraps?(tokens, other, k))
            elsif other < k || other > tokens.close_of(k)
              place.place_beside << name_at(tokens, opens, other)
            end
          end
          block_in(tokens, k, place)
          found << place
        end
        found
      end

      # The `extend ActiveSupport::Concern` of the module's own body, -1 for
      # none.
      def self.extends_at(tokens, open)
        k = open + 1
        while k < tokens.close_of(open)
          if tokens.word(k) == "extend" && (tokens.starts_line?(k) || tokens.word(k - 1) == ";")
            i = k + 1
            i += 1 while [",", "(", "::"].include?(tokens.word(i)) || SourceText.word_char?(tokens.word(i)[0, 1].to_s)
            (k + 1...i).each do |n|
              return k if tokens.word(n) == "ActiveSupport" && tokens.word(n + 2) == "Concern"
            end
          end
          k = tokens.close_of(k) > k ? tokens.close_of(k) + 1 : k + 1
        end
        -1
      end

      # The full name of the module or class that token k opens.
      def self.name_at(tokens, opens, k)
        parts = Array.new(0) { "" }
        opens.each do |open|
          next unless open <= k && tokens.close_of(open) >= tokens.close_of(k)

          parts << written_name(tokens, open)
        end
        parts.join("::")
      end

      # The name written after the `module` or `class` at token `open`.
      def self.written_name(tokens, open)
        i = open + 1
        name = +""
        while tokens.word(i) == "::" || SourceText.word_char?(tokens.word(i)[0, 1].to_s)
          break if name != "" && tokens.word(i) != "::" && tokens.word(i - 1) != "::"

          name << tokens.word(i)
          i += 1
        end
        name.delete_prefix("::")
      end

      # The class that a file holds as the namespace of the one module in it,
      # "" for none.
      def self.wrapper_in(path, source)
        return "" unless source.match?(/^class\s+[A-Z]/) && source.match?(/^\s+module\s+[A-Z]/)

        tokens = LiftTokens.of(path, source)
        base = File.basename(path, ".rb").delete("_")
        tokens.token_words.each_with_index do |w, k|
          next unless w == "class" && tokens.keyword?(k) && tokens.starts_line?(k) && tokens.close_of(k) > k

          name = written_name(tokens, k)
          return "" if name == "" || name.split("::").last.to_s.downcase == base

          inner = k + 1
          inner += 1 while inner < tokens.close_of(k) && tokens.word(inner) != "module"
          return inner < tokens.close_of(k) && wraps?(tokens, k, inner) ? name : ""
        end
        ""
      end

      # Whether the class at token `open` holds the module at token `inner`
      # and nothing else: the class is there as a namespace.
      def self.wraps?(tokens, open, inner)
        after = tokens.close_of(inner) + 1
        after += 1 while ["\n", ";"].include?(tokens.word(after))
        return false unless after == tokens.close_of(open)

        k = open + 1
        k += 1 while k < inner && !["\n", ";"].include?(tokens.word(k))
        k += 1 while ["\n", ";"].include?(tokens.word(k))
        k == inner
      end

      # Notes the first of the module's blocks that only a concern gen reads
      # has the use of.
      def self.block_in(tokens, open, place)
        k = open + 1
        while k < tokens.close_of(open)
          w = tokens.word(k)
          if BLOCKS.include?(w) && ["do", "{"].include?(tokens.word(k + 1))
            place.assign_block(w, tokens.line_of(tokens.from_of(k)))
            return nil
          end
          k = tokens.close_of(k) > k ? tokens.close_of(k) + 1 : k + 1
        end
        nil
      end

      # "Admin::Gate" -> "Admin"; "Gate" -> "".
      def self.enclosing(full_name)
        parts = full_name.split("::")
        parts.pop
        parts.join("::")
      end

      # The modules Ruby searches for a constant written in the body of
      # `owner` (a full name), nearest first: owner itself, then the
      # modules of `prefix` (the `module` lines around it, innermost
      # first). The top level is left out. As ControllerScan's
      # resolve_superclasses, a `module A::B` line counts as A and A::B.
      def self.lookup_nesting(owner, prefix)
        out = Array.new(0) { "" }
        out << owner unless owner == ""
        parts = prefix == "" ? Array.new(0) { "" } : prefix.split("::")
        while parts.size > 0
          out << parts.join("::")
          parts.pop
        end
        out
      end

      # The concern an `include name` in a body with that nesting brings
      # in, by its full name, looked up as Ruby looks up the constant:
      # "#{outer}::#{name}" for each module of the nesting, nearest first,
      # then the name as written. A name that is no concern is returned
      # as written (`include Comparable` stays plain Ruby), unless its last
      # segment is a concern's: Ruby would then include some other module,
      # or raise NameError, and the concern's `included` body would be
      # lost without a word, so gen stops. `place` ("file:line: ")
      # prefixes the message.
      def self.resolve_include(name, nesting, concerns, place)
        # From the top level, wherever the line stands.
        return name.delete_prefix("::") if name.start_with?("::")

        nesting.each do |outer|
          candidate = "#{outer}::#{name}"
          return candidate unless find(concerns, candidate).nil?
        end
        return name unless find(concerns, name).nil?

        refuse_unreached(name, nesting, concerns, place)
        name
      end

      def self.refuse_unreached(name, nesting, concerns, place)
        last = name.split("::").last.to_s
        matches = Array.new(0) { "" }
        concerns.each { |c| matches << c.concern_name if c.concern_name.split("::").last.to_s == last }
        return nil if matches.empty?

        looked = Array.new(0) { "" }
        nesting.each { |outer| looked << "#{outer}::#{name}" }
        looked << name
        known = matches.size == 1 ? "#{matches[0]} is a concern" : "#{matches.join(" and ")} are concerns"
        fix = matches.size == 1 ? "write include #{matches[0]}" : "write the full name of the one meant"
        msg = "#{place}include #{name}: no concern named #{looked.join(" or ")}, but #{known}; #{fix}"
        raise ArgumentError, msg
      end

      # Raises ArgumentError when an `include` gen cannot read ("LINE CODE",
      # ControllerInfo#unread_includes) names a concern, whose `included`
      # block would be lost; any other module's is plain Ruby. `place` is
      # the file.
      def self.refuse_unread_include(text, concerns, place)
        at = text.index(" ").to_i
        code = text[at + 1, text.size - at - 1].to_s
        words = Array.new(0) { "" }
        word = +""
        "#{code} ".each_char do |ch|
          if SourceText.word_char?(ch)
            word << ch
          else
            words << word unless word == ""
            word = +""
          end
        end
        concerns.each do |c|
          next unless words.include?(c.concern_name.split("::").last.to_s)

          msg = "#{place}:#{text[0, at]}: #{code} -- gen reads the include of a concern (#{c.concern_name}) only as " \
                "`include Name` or `include Name, Other`, on a line of its own"
          raise ArgumentError, msg
        end
        nil
      end

      # The `include` names of each controller rewritten to the concerns'
      # full names (resolve_include), so `include Gate` inside `module
      # Admin` brings in Admin::Gate.
      def self.resolve_controller_includes(infos, concerns)
        infos.each do |info|
          nesting = lookup_nesting(info.class_name, info.module_prefix)
          place = ControllerScan.app_path(info.file)
          info.unread_includes.each { |t| refuse_unread_include(t, concerns, place) }
          info.includes.each_with_index do |name, k|
            info.includes[k] = resolve_include(name, nesting, concerns, "#{place}:#{info.include_lines[k]}: ")
          end
        end
        nil
      end

      # A model concern's lines, with each of its own `include`s on one.
      def self.settled_view(path, source)
        SourceView.of(path, DeclarationLines.of(path, source, ["include"]))
      end

      # nil when the file opens no module. The concern is the module whose
      # body holds the first statement (`module Admin` around `module Gate`
      # is Admin::Gate; a file of empty modules names its innermost one), or
      # the one that extends ActiveSupport::Concern when there is one. A
      # class in its body is skipped whole, and so is a module nested in it.
      def self.scan_source(file, source)
        path = ControllerScan.app_path(file)
        lift = CallbackScan.lifted(file, source)
        view = SourceView.of(path, lift.lift_text)
        raws = lift.lift_text.lines
        # A model's concern has no controller's declarations.
        controllers = !of_models?(path)
        method_lines = controllers ? CallbackScan.method_lines(view) : Array.new(0) { 0 }
        view = ConcernScan.settled_view(path, lift.lift_text) unless controllers
        lines = view.lines
        is_concern = false
        modules = Array.new(0) { "" }
        indents = Array.new(0) { 0 }
        module_lines = Array.new(0) { 0 }
        info = ConcernInfo.new(file, "", 0)
        # A model concern's hook, taken apart before its lines are read.
        hook = controllers ? nil : ConcernHook.new(path, view)
        extends = !hook.nil? && hook.extends?
        visibility = VisibilityReader.new
        found = false
        innermost = ""
        innermost_line = 0
        i = 0
        # Read from its own line on: what stands before it is not of it.
        places = places_in(path, lift.lift_text)
        unless places.empty?
          i = places[0].place_line
          modules << places[0].place_name
          indents << places[0].place_indent
          module_lines << i
          info = ConcernInfo.new(file, places[0].place_name, i)
          places[0].place_scopes.each { |scope| info.concern_scopes << scope }
          found = true
          innermost = places[0].place_name
          innermost_line = i
        end
        wrapper = places.empty? ? wrapper_in(path, lift.lift_text) : ""
        while i < lines.size
          break if modules.empty? && !places.empty?

          raw = lines[i]
          i += 1
          line = raw.strip
          next if line == "" || line.start_with?("#")

          indent = SourceText.indent_of(raw)
          if !indents.empty? && indent <= indents.last && SourceText.closing_end?(line)
            modules.pop
            indents.pop
            module_lines.pop
            next
          end
          if raw.match?(CLASS_METHODS_MODULE) && !controllers && (is_concern || extends) && !modules.empty? &&
             (!found || modules.last == info.concern_name)
            next if SourceText.one_line_block?(line)

            unless found
              info = ConcernInfo.new(file, modules.last.to_s, module_lines.last)
              info.open_in(modules, wrapper)
            end
            found = true
            info.block_starts << i
            i = read_class_methods(info, view, raws, i, indent)
            info.block_ends << i
            next
          end
          if raw.match?(CLASS_METHODS_MODULE) && is_concern
            msg = "#{ControllerScan.app_path(file)}:#{i}: gen does not read a concern's module ClassMethods; write its " \
                  "methods in class_methods do ... end"
            raise ArgumentError, msg
          end
          mm = raw.match(ControllerScan::MODULE_LINE)
          if mm
            outer = modules.empty? ? wrapper : modules.last.to_s
            modules << (outer == "" ? mm[1].to_s : "#{outer}::#{mm[1]}")
            indents << indent
            module_lines << i
            if modules.last.to_s.size > innermost.size
              innermost = modules.last.to_s
              innermost_line = i
            end
            next
          end
          next if modules.empty?

          unless found
            info = ConcernInfo.new(file, modules.last.to_s, module_lines.last)
            info.open_in(modules, wrapper)
            found = true
          end
          # Only the concern's own body.
          next unless modules.last == info.concern_name

          is_concern = true if !places.empty? && i >= places[0].place_extends
          if !hook.nil? && hook.takes?(i)
            i = read_hook(file, info, hook, view, raws)
            next
          end
          if line.start_with?("class ") || line.start_with?("class<<")
            i = skip_block(lines, i, indent) unless line.include?(";")
            next
          end
          if raw.match?(INCLUDED_OPEN)
            info.block_starts << i
            i = read_included(file, info, view, raws, i, indent)
            info.block_ends << i
            next
          end
          if raw.match?(CLASS_METHODS_OPEN)
            info.block_starts << i
            i = read_class_methods(info, view, raws, i, indent)
            info.block_ends << i
            next
          end
          refuse_block(file, i, view.codes[i - 1].to_s.strip)
          if controllers && is_concern && !method_lines.include?(i)
            refuse_outside_included(path, i, view.codes[i - 1].to_s.strip)
          end
          im = raw.match(controllers ? ControllerScan::INCLUDE_LINE : ModelScan::INCLUDE_LINE)
          if im
            # Module#include takes its arguments last to first.
            im[1].to_s.split(",").reverse.each do |name|
              info.concern_includes << name.strip
              info.include_line_numbers << i
            end
            next
          end
          if Unread.include_line?(view.codes[i - 1].to_s.strip)
            info.concern_unread_includes << "#{i} #{view.code_of(i - 1, view.statement_end(i - 1))}"
          end
          written = line
          line = line.sub(ControllerScan::VISIBILITY, "")
          visibility.follow_line(view.codes[i - 1].to_s.strip, indent) unless line.start_with?("def ")
          if line.start_with?("def ")
            start = i
            text = line
            while HelperScan.open_parens(text) > 0 && i < lines.size
              text = "#{text} #{lines[i].strip}"
              i += 1
            end
            one_line = HelperScan.endless?(text) || (line.include?(";") && (HelperScan.strip_comment(line).end_with?(" end") || HelperScan.strip_comment(line).end_with?(";end")))
            i = skip_block(lines, i, indent) unless one_line
            add_ivars(info, view, start - 1, i)
            unless line.start_with?("def self.") || HelperScan.setter?(text) || text.match(HelperScan::DEF_LINE).nil?
              info.concern_defs << def_of(file, start, text, info.concern_def_errors)
              visibility.follow_def(info.concern_defs.last.name, written)
            end
            next
          end
          add_ivars(info, view, i - 1, i)
        end
        return nil if innermost == ""

        info = ConcernInfo.new(file, innermost, innermost_line) unless found
        info.read_from(lift.lift_text)
        info.name_callbacks
        visibility.hidden_names.each { |n| info.concern_hidden_defs << n }
        info
      end

      # The index of the line after the `end`, at `indent` or less, that
      # closes the block opened just before lines[from].
      def self.skip_block(lines, from, indent)
        j = from
        while j < lines.size
          raw = lines[j]
          j += 1
          line = raw.strip
          next if line == "" || line.start_with?("#")
          return j if SourceText.indent_of(raw) <= indent && SourceText.closing_end?(line)
        end
        j
      end

      # Raises ArgumentError for an `included`, `class_methods` or
      # `prepended` block of a shape gen does not read (`included { ... }`,
      # one on a single line): `code` is line `number`, stripped.
      def self.refuse_block(file, number, code)
        BLOCKS.each do |name|
          next unless code.start_with?(name)

          rest = code[name.size, code.size - name.size].to_s.strip
          next unless rest.start_with?("{") || SourceText.word_at(rest, 0) == "do"

          why = name == "prepended" ? "a concern's prepended block is not supported" : "write the block as `#{name} do`, its " \
                "body on the lines below and `end` on a line of its own at the indentation of `#{name}`"
          msg = "#{ControllerScan.app_path(file)}:#{number}: #{why}"
          raise ArgumentError, msg
        end
        nil
      end

      # Raises ArgumentError for a declaration in a concern's own body, where
      # it would be the module's and lost: line `number`, `code` stripped.
      def self.refuse_outside_included(path, number, code)
        macro = Unread.macro_at(code, ControllerScan::MACROS)
        macro = Unread.buried_macro(code, CallbackScan::CALLED) if macro == ""
        macro = SourceText.word_at(code, 0) if macro == "" && code.match?(CallbackScan::BARE_BLOCK)
        return nil if macro == ""

        msg = "#{path}:#{number}: a concern declares #{macro} in its `included do ... end` block"
        raise ArgumentError, msg
      end

      # The ivars assigned on lines from...to of view.
      def self.add_ivars(info, view, from, to)
        j = from
        while j < to && j < view.lines.size
          ControllerScan.ivar_names(view.assignment_code(j)).each do |n|
            info.concern_ivars << n unless info.concern_ivars.include?(n)
          end
          j += 1
        end
        nil
      end

      # A HelperDef with its parameters when HelperScan reads them, else
      # with the name and line alone (a `*rest` or `...` parameter), and
      # HelperScan's message appended to errors ("" when it read them).
      def self.def_of(file, line_no, text, errors)
        name = HelperScan.def_name(file, line_no, text)
        parsed = HelperDef.new(name, line_no, [], [], [], [], "")
        error = ""
        begin
          parsed = HelperScan.parse_def(ControllerScan.app_path(file), line_no, text)
        rescue HelperScan::Error => e
          parsed = HelperDef.new(name, line_no, [], [], [], [], "")
          error = e.message
        end
        errors << error
        parsed
      end

      # Reads the `included do` body opened just before line `from` (an
      # index) of view, copying `raws`, the source's own lines; returns the
      # index after its `end`.
      def self.read_included(file, info, view, raws, from, indent)
        lines = view.lines
        path = ControllerScan.app_path(file)
        reader = CallbackReader.new(path, view, false)
        def_indent = -1
        j = from
        while j < lines.size
          line = lines[j].to_s
          stripped = line.strip
          j += 1
          if SourceText.indent_of(line) <= indent && SourceText.closing_end?(stripped)
            reader.decls.each { |d| info.concern_callback_decls << d }
            return j
          end

          info.included_body << raws[j - 1].to_s
          info.included_line_numbers << j
          next if stripped == ""

          ControllerScan.refuse_unread(file, view, j, def_indent)
          reader.follow_line(j) unless of_models?(path)
          statement = ControllerScan.statement_at(view, j)
          if def_indent >= 0
            def_indent = -1 if SourceText.indent_of(line) <= def_indent && SourceText.closing_end?(stripped)
            next
          end
          if stripped.match?(ControllerScan::DEF_OPEN)
            def_indent = SourceText.indent_of(line) unless ControllerScan.one_line_def?(lines, j)
            next
          end
          decl = ControllerScan.layout_decl(file, j, statement)
          info.concern_layouts << decl unless decl.nil?
        end
        j
      end

      # Reads the `class_methods do` body opened just before line `from` as
      # read_included does.
      def self.read_class_methods(info, view, raws, from, indent)
        path = ControllerScan.app_path(info.concern_file)
        reader = CallbackReader.new(path, view, true)
        j = from
        while j < view.lines.size
          line = view.lines[j].to_s
          j += 1
          if SourceText.indent_of(line) <= indent && SourceText.closing_end?(line.strip)
            reader.decls.each { |d| info.concern_callback_decls << d }
            return j
          end

          text = ConcernMethods.shown(line)
          ConcernMethods.refuse_other(path, j, text, indent) if of_models?(path)
          info.class_method_lines << (text == line ? raws[j - 1].to_s : ConcernMethods.shown(raws[j - 1].to_s))
          info.class_method_body_lines << j
          reader.follow_line(j) unless of_models?(path)
          # `private :a,` and the names on the lines below.
          j = view.statement_end(j - 1) + 1 if text == "\n" && line.strip != ""
          dm = text.match(ControllerScan::DEF_NAME)
          if dm
            info.class_method_names << dm[1].to_s
            info.class_method_line_numbers << j
          end
        end
        j
      end

      # Reads the hook that gen takes apart (ConcernHook): each class_eval
      # body as an `included do` one; answers the index after the hook.
      def self.read_hook(file, info, hook, view, raws)
        from = hook.hook_first
        hook.evals.each_with_index do |line, k|
          if line > from
            info.block_starts << from
            info.block_ends << line - 1
          end
          info.block_starts << line
          indent = SourceText.indent_of(view.lines[line - 1].to_s)
          info.block_ends << read_included(file, info, view, raws, line, indent)
          from = hook.eval_ends[k] + 1
        end
        info.block_starts << from
        info.block_ends << hook.hook_last
        hook.hook_last
      end

      def self.find(concerns, name)
        concerns.each { |c| return c if c.concern_name == name }
        nil
      end

      # The concerns `names` bring in, depth first (a concern's own
      # includes before it), each once. A name that is not a concern
      # (`include Comparable`, a module of lib/) brings in nothing: its
      # `include` stays plain Ruby. Names are full names (resolve_include);
      # one that is not but ends in a concern's name is refused.
      def self.expand(names, concerns)
        out = ConcernScan.no_concern_infos
        names.each { |name| visit(name, concerns, Array.new(0) { "" }, out) }
        out
      end

      def self.visit(name, concerns, stack, out)
        if stack.include?(name)
          chain = Array.new(0) { "" }
          started = false
          stack.each do |s|
            started = true if s == name
            chain << s if started
          end
          chain << name
          msg = "#{include_place(find(concerns, stack.last), name)}concern cycle: #{chain.join(" includes ")}"
          raise ArgumentError, msg
        end
        out.each { |c| return nil if c.concern_name == name }
        concern = find(concerns, name)
        if concern.nil?
          # A name the scan did not resolve (resolve_include) that still
          # ends in a concern's name is refused, not passed to Ruby.
          refuse_unreached(name, Array.new(0) { "" }, concerns, "")
          return nil
        end

        inner = stack.dup
        inner << name
        concern.concern_includes.each { |sub| visit(sub, concerns, inner, out) }
        out << concern
        nil
      end

      # "file:line: " of the concern's `include` that brings in name.
      def self.include_place(concern, name)
        return "" if concern.nil?

        k = concern.concern_includes.index(name).to_i
        "#{ControllerScan.app_path(concern.concern_file)}:#{concern.include_line_numbers[k]}: "
      end

      # The concerns `names` name, in that order; one that is none is left out.
      def self.concerns_named(names, concerns)
        out = ConcernScan.no_concern_infos
        names.each do |name|
          c = find(concerns, name)
          out << c unless c.nil?
        end
        out
      end

      # The concerns a controller brings in that its scanned ancestors have
      # not, in `include` order, each expanded depth first and kept once.
      # `from_include` receives, per concern returned, the index (into
      # info.includes) of the `include` that brought it in. Raises for a
      # cycle; a name that is not a concern brings in nothing.
      def self.own_concerns(info, infos, concerns, from_include = Array.new(0) { 0 })
        inherited = inherited_concerns(info, infos, concerns)
        out = ConcernScan.no_concern_infos
        info.includes.each_with_index do |name, k|
          expand([name], concerns).each do |c|
            next if inherited.include?(c.concern_name)

            seen = false
            out.each { |o| seen = true if o.concern_name == c.concern_name }
            next if seen

            out << c
            from_include << k
          end
        end
        out
      end

      def self.controller_named(infos, class_name)
        infos.each { |i| return i if i.class_name == class_name }
        nil
      end

      # The concern names a controller's scanned ancestors include.
      def self.inherited_concerns(info, infos, concerns)
        names = Array.new(0) { "" }
        seen = Array.new(0) { "" }
        seen << info.class_name
        parent = controller_named(infos, info.superclass_name)
        until parent.nil? || seen.include?(parent.class_name)
          seen << parent.class_name
          parent.includes.each do |name|
            expand([name], concerns).each { |c| names << c.concern_name unless names.include?(c.concern_name) }
          end
          parent = controller_named(infos, parent.superclass_name)
        end
        names
      end
    end
  end
end
