require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/model_callback_scan"
require "cybertrain/generator/literal_scan"

module Cybertrain
  module Gen
    # Cybertrain::Gen::ClassMacros -- Active Support's `delegate`,
    # `class_attribute` and `mattr_accessor` with their kin, written out as
    # methods (docs/design.md D284). Each of them defines methods by names that
    # are only known at run time, which a compiled program cannot do, so gen
    # writes the `def`s in the copy of the file that the application loads
    # (LiftedFiles, and ConcernsEmitter for a concern).
    #
    # The methods stand on the line of the macro, all of them on one line,
    # and the lines of a longer statement become empty: every other line
    # keeps its number, and a backtrace names the line of the macro.
    #
    # Only Active Support's forms are read: a `delegate` without `to:`
    # (Forwardable's) and a macro that the file defines itself are left alone.
    module ClassMacros
      ATTRIBUTES = %w[class_attribute].freeze
      MODULE_ATTRIBUTES = %w[mattr_accessor mattr_reader mattr_writer cattr_accessor cattr_reader cattr_writer].freeze
      MACRO = /\A((?:private|protected|public)[ (]\s*)?
               (delegate|class_attribute|[mc]attr_(?:accessor|reader|writer))(?=[ (])/x
      # A word of MACRO anywhere: what a file without one is spared.
      WORD = /^\s*(?:(?:private|protected|public)[ (]\s*)?
              (?:delegate|class_attribute|[mc]attr_(?:accessor|reader|writer))[ (]/x
      OPERATOR = /\A:(?:"|')?(\[\]=?|<=>|===?|=~|<<|>>|<=|>=|\*\*|[-+*\/%<>&|^])(?:"|')?\z/
      NAME = /\A(?::([A-Za-z_]\w*[?!=]?)|:?"([A-Za-z_]\w*[?!=]?)"|:?'([A-Za-z_]\w*[?!=]?)')\z/
      # Ruby's words, each no call by itself.
      KEYWORDS = %w[class self end for next then begin in do if unless when or and not].freeze
      # What nil answers itself, so that delegating it to nil is no mistake.
      NIL_ANSWERS = %w[to_s to_a to_h to_i to_f to_r to_c inspect nil? ! == != === =~ & | ^ hash class is_a? kind_of?
                       instance_of? respond_to? blank? present? presence try try! in? to_param to_query to_json as_json
                       dup clone freeze frozen? object_id itself then tap].freeze
      BARE = /\A(private|protected|public)\z/
      DELEGATE_OPTIONS = %w[to prefix allow_nil private].freeze
      ATTRIBUTE_OPTIONS = %w[instance_accessor instance_reader instance_writer instance_predicate default].freeze
      MODULE_OPTIONS = %w[instance_accessor instance_reader instance_writer default].freeze

      # Whether `text` may hold a macro.
      def self.in?(text) = text.match?(WORD)

      # `text`, code of the file `path`, with the macros written out. Raises
      # ArgumentError for one that gen cannot read. `first`: the line of the
      # file that `text` starts at; `names`: the source whose constants a
      # `*NAMES` may be. With `taken` the methods go there, a statement's
      # each, and its lines become empty.
      def self.expand(path, text, first = 1, names = text, taken = nil)
        return text unless in?(text)

        view = SourceView.of(path, text)
        lines = text.lines
        hidden = bare_sections(view.codes)
        i = 0
        while i < lines.size
          code = view.codes[i].to_s
          if code.strip.match?(MACRO)
            stop = view.statement_end(i)
            place = "#{path}:#{first + i}"
            written = statement(view.text_of(i, stop), view.code_of(i, stop), place, hidden[i], path, names)
            if written != ""
              ending = lines[stop].to_s.end_with?("\n") ? "\n" : ""
              (i..stop).each { |n| lines[n] = n < stop ? "\n" : ending }
              if taken.nil?
                lines[i] = "#{" " * SourceText.indent_of(code)}#{written}#{lines[i]}"
              else
                taken << written
              end
            end
            i = stop
          end
          i += 1
        end
        lines.join
      end

      # The `included` body of a concern without its macros, whose methods go
      # into `taken`: LiftedFiles writes them on the line that includes the
      # concern, where Ruby would define them, so that the class's own lines
      # below may call them (`self.limit = 3`) or replace them.
      def self.body_without(concern, taken)
        body = concern.included_body.join
        return body unless in?(body)

        first = concern.included_line_numbers.first || concern.concern_line
        expand(ControllerScan.app_path(concern.concern_file), body, first, concern.concern_lift_text, taken)
      end

      # Raises ArgumentError for a macro other than `delegate` in the concern
      # `path` of the jobs or the mailers: it is loaded as a plain module
      # (JobLift.plain_module), and the class that includes it would not get
      # the methods of the class.
      def self.refuse_attributes(path, text)
        return nil unless in?(text)

        SourceView.of(path, text).codes.each_with_index do |code, i|
          macro = code.strip.match(MACRO).to_a[2].to_s
          next if macro == "" || macro == "delegate"

          kind = path.start_with?("app/mailers/") ? "mailer" : "job"
          raise ArgumentError, "#{path}:#{i + 1}: gen does not read #{macro} in a concern of app/#{kind}s: write it " \
                               "in the class of the #{kind}"
        end
        nil
      end

      # Whether each line stands below a bare `private` or `protected` of its
      # class. The methods of Active Support's macros are public there too.
      def self.bare_sections(codes)
        out = Array.new(0) { false }
        depth = -1
        codes.each do |code|
          word = code.strip
          indent = SourceText.indent_of(code)
          depth = -1 if word != "" && indent < depth
          m = word.match(BARE)
          depth = m[1] == "public" ? -1 : indent unless m.nil?
          out << (depth >= 0)
        end
        out
      end

      # The methods of one statement; "" for one that is not Active Support's.
      def self.statement(text, code, place, hidden, path, source)
        m = code.match(MACRO)
        return "" if m.nil?

        macro = m[2].to_s
        from = ModelCallbackScan.arguments_from(code, m[0].to_s.size)
        to = ModelCallbackScan.arguments_end(code, from)
        parts = ModelCallbackScan.split_arguments(text[from, to - from].to_s, code[from, to - from].to_s)
        options = { "" => "" }
        names = Array.new(0) { "" }
        given = Array.new(0) { "" }
        parts.each do |part|
          next if part == ""

          key = ModelCallbackScan.option_key(part)
          key == "" ? given << part : options[key] = ModelCallbackScan.option_value(part)
        end
        return "" if macro == "delegate" && !options.key?("to")
        # `delegate(task, to: user)`, a call of a method that is the class's own.
        return "" if given.empty? || !given[0].to_s.match?(/\A[:"'*]/)

        rest = code[to, code.size].to_s.delete_prefix(")").strip.delete_prefix(")").strip
        unless rest == "" || rest.start_with?(";")
          raise ArgumentError, "#{place}: gen writes the methods of #{macro} out and cannot read `#{rest}` after its " \
                               "arguments: write the methods themselves (such as def name = owner.name)"
        end
        given.each { |part| names_of(part, macro, place, path, source).each { |name| names << name } }
        known = ATTRIBUTES.include?(macro) ? ATTRIBUTE_OPTIONS : MODULE_OPTIONS
        known = DELEGATE_OPTIONS if macro == "delegate"
        options.each_key do |key|
          next if key == "" || known.include?(key)

          raise ArgumentError, "#{place}: #{macro} has no option #{key}:"
        end
        shown = m[1].to_s.strip.delete_suffix("(")
        shown = "public" if shown == "" && hidden
        out = Array.new(0) { "" }
        if macro == "delegate"
          shown = "private" if flag(options, "private", false, macro, place)
          names.each { |name| out << delegation(name, options, shown, place) }
        elsif ATTRIBUTES.include?(macro)
          names.each { |name| out << class_attribute(name, options, shown, place) }
        else
          names.each { |name| out << module_attribute(name, options, macro, shown, place) }
        end
        "#{out.join("; ")}#{text[code.size - rest.size, rest.size] if rest != ""}"
      end

      # The public methods that an instance gets from the macro on line `i` (an
      # index) of `view`, the file `path`: what a template may read. None
      # for a line without one.
      def self.methods_at(view, i, path, source)
        none = Array.new(0) { "" }
        return none unless view.codes[i].to_s.strip.match?(MACRO)

        stop = view.statement_end(i)
        written = statement(view.text_of(i, stop), view.code_of(i, stop), "#{path}:#{i + 1}", false, path, source)
        written.scan(/(?:\A|; )(?:public )?def ([A-Za-z_]\w*[?!=]?)(?=[ (])/) { |found| none << found[0].to_s }
        none
      end

      # The names of one argument: `:a`, `"a"`, `*%i[a b]` or `*NAMES`, a
      # constant of `source`.
      def self.names_of(part, macro, place, path, source)
        name = name_of(part)
        return [name] if name != ""

        if part.start_with?("*") && !part.start_with?("**")
          value = part[1, part.size].to_s.strip
          list = ModelCallbackScan.literal_list(value)
          return list unless list.empty?

          if value.match?(/\A[A-Z]\w*\z/)
            read = LiteralReader.new(path, source, Array.new(0) { ["", ""] }).value_in(value)
            if !read.nil? && read.literal_kind == :list && read.literal_items.all? { |item| item.names? }
              return read.literal_items.map { |item| item.literal_text }
            end
          end
        end
        raise ArgumentError, "#{place}: gen cannot read the names of #{macro} #{part}: write them in the line, or in " \
                             "a constant of the file (NAMES = %i[one two])"
      end

      def self.name_of(part)
        m = part.match(NAME)
        return "#{m[1]}#{m[2]}#{m[3]}" unless m.nil?

        m = part.match(OPERATOR)
        m.nil? ? "" : m[1].to_s
      end

      # Whether the option `key` is on; `default` without it.
      def self.flag(options, key, default, macro, place)
        value = options.fetch(key, default ? "true" : "false")
        return true if value == "true"
        return false if value == "false" || value == "nil"

        raise ArgumentError, "#{place}: #{macro} takes true or false for #{key}:, and gen cannot read #{value}"
      end

      # --- delegate ----------------------------------------------------------

      def self.delegation(name, options, shown, place)
        value = options["to"].to_s
        target = name_of(value)
        target = value[1, value.size].to_s.delete("\"'") if target == "" && value.match?(/\A:["']?@@?[a-z_]\w*["']?\z/)
        target = value if target == "" && value.match?(/\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/)
        target = value.delete("\"'") if target == "" && value.match?(/\A:?(["'])[A-Za-z_@][\w.@:]*\1\z/)
        if target == ""
          raise ArgumentError, "#{place}: delegate takes the name of a method, of an instance variable or a class " \
                               "for to:, and gen cannot read #{value}"
        end

        method = "#{prefix_of(options, target, place)}#{name}"
        receiver = KEYWORDS.include?(target) ? "self.#{target}" : target
        receiver = "self" if target == "self"
        sure = receiver.match?(/\A(?:::)?[A-Z][\w:]*\z/) || receiver == "self" || receiver == "self.class"
        # Spinel takes `*args` to a class's method on the class as written, not
        # on a variable that holds it.
        object = sure ? receiver : "target__"
        if name.match?(/\A\W/)
          given = name == "[]=" ? "key, value" : "other"
          call = operator_call(object, name)
        elsif name.end_with?("=")
          given = "value"
          call = "#{object}.#{name.delete_suffix("=")} = value"
        else
          given = "*args, **opts, &block"
          call = "#{object}.#{name}(*args, **opts, &block)"
        end
        out = +""
        out << "#{shown} " if shown != ""
        out << "def #{method}(#{given}); "
        out << "target__ = #{receiver}; " unless sure
        unless sure || NIL_ANSWERS.include?(name)
          nothing = "raise Cybertrain::DelegationError, \"#{method} delegated to #{target}, but #{target} is nil\""
          nothing = "return nil" if flag(options, "allow_nil", false, "delegate", place)
          out << "#{nothing} if target__.nil?; "
        end
        out << "#{call}; end"
        out
      end

      def self.operator_call(object, name)
        return "#{object}[other]" if name == "[]"
        return "#{object}[key] = value" if name == "[]="

        "#{object} #{name} other"
      end

      # "user_" of `to: :user, prefix: true`.
      def self.prefix_of(options, target, place)
        value = options.fetch("prefix", "false")
        return "" if value == "false" || value == "nil"

        if value == "true"
          return "#{target}_" if target.match?(/\A[a-z_]\w*\z/)

          raise ArgumentError, "#{place}: delegate takes prefix: true only with the name of a method for to:; write " \
                               "the prefix (prefix: :owner)"
        end
        name = name_of(value)
        return "#{name}_" if name.match?(/\A[A-Za-z_]\w*\z/)

        raise ArgumentError, "#{place}: delegate takes true or a name for prefix:, and gen cannot read #{value}"
      end

      # --- class_attribute ---------------------------------------------------

      # The class that declares it has a value from the start, so that looking
      # for one up the classes ends there.
      def self.class_attribute(name, options, shown, place)
        plain!(name, "class_attribute", place)
        reader = accessor?(options, "instance_reader", "class_attribute", place)
        writer = accessor?(options, "instance_writer", "class_attribute", place)
        asks = flag(options, "instance_predicate", true, "class_attribute", place)
        value = "@#{name}__value"
        set = "@#{name}__set"
        write = "#{set} = true; #{value} = value; end"
        out = ["#{value} = #{options.fetch("default", "nil")}", "#{set} = true",
               "def self.#{name} = #{set} ? #{value} : superclass.#{name}", "def self.#{name}=(value); #{write}"]
        out << "def self.#{name}? = #{name} ? true : false" if asks
        lead = shown == "" ? "" : "#{shown} "
        own = writer ? "#{set} ? #{value} : self.class.#{name}" : "self.class.#{name}"
        out << "#{lead}def #{name} = #{own}" if reader
        out << "#{lead}def #{name}=(value); #{write}" if writer
        out << "#{lead}def #{name}? = #{name} ? true : false" if reader && asks
        out.join("; ")
      end

      # --- mattr_accessor and its kin ------------------------------------------

      def self.module_attribute(name, options, macro, shown, place)
        plain!(name, macro, place)
        lead = shown == "" ? "" : "#{shown} "
        reads = !macro.end_with?("_writer")
        writes = !macro.end_with?("_reader")
        out = ["@@#{name} = #{options.fetch("default", "nil")}"]
        out << "def self.#{name} = @@#{name}" if reads
        out << "def self.#{name}=(value); @@#{name} = value; end" if writes
        out << "#{lead}def #{name} = @@#{name}" if reads && accessor?(options, "instance_reader", macro, place)
        if writes && accessor?(options, "instance_writer", macro, place)
          out << "#{lead}def #{name}=(value); @@#{name} = value; end"
        end
        out.join("; ")
      end

      # instance_reader: and instance_writer:, which instance_accessor: sets
      # both of.
      def self.accessor?(options, key, macro, place)
        flag(options, key, flag(options, "instance_accessor", true, macro, place), macro, place)
      end

      def self.plain!(name, macro, place)
        return nil if name.match?(/\A[a-z_]\w*\z/)

        raise ArgumentError, "#{place}: #{macro} :#{name} is no name of an attribute"
      end
    end
  end
end
