require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # Whose the `def change`, `def up` and `def down` of a file with a migration
    # of Rails are. Rails runs a public `change` where the class has one, else
    # `up` and `down`; a wrong answer would record the version without a step of
    # it. So the file is read as nested bodies, each closed by its own `end` or
    # brace, and where it has both kinds, it may hold only the lines gen reads
    # for certain (FIRST); the first line that is none is refused.
    class MigrationSteps
      NAMES = ["change", "up", "down"].freeze
      # How a statement of the class, or outside every class, may begin where
      # the file has both. `[r]equire` keeps CLI::ToolBinary from taking the line
      # for a require it cannot follow, which would have gen compiled every time.
      FIRST = /\A(?:(?:def|end|class|module|private|protected|public|private_constant|[r]equire(?:_relative)?)\b(?!\s*\.)|
                attr_(?:reader|writer|accessor)\b|(?:self\.)?disable_ddl_transaction!|[A-Z]\w*\s*=(?![=~]))/x
      # What gives a class methods that no def of it shows.
      MIXES = /\A(?:include|extend|prepend)\z/
      MAKES = /\A(?:(?:public_)?send|__send__|(?:\w+_)?(?:eval|exec)|define_\w+|alias|alias_method|undef|undef_method|
                remove_method)\z/x
      VISIBILITY = ["private", "protected", "public"].freeze
      # `:a, "b"`, with parentheses or without.
      LISTED = /\A(?:\(\s*)?(?::\w+[?!=]?|"\w+[?!=]?"|'\w+[?!=]?')
                 (?:\s*,\s*(?::\w+[?!=]?|"\w+[?!=]?"|'\w+[?!=]?'))*(?:\s*\))?\z/x
      # `def self.up`, which Rails calls as well: where it is first on its line,
      # gen's copy has `def up`.
      REWRITTEN = /\A\s*def\s+self\.(?:up|down)\b/
      CLASS_STEP = /\bdef\s*\(?\s*(?:self|[A-Z][\w:]*?)\s*\)?\s*(?:\.|::)\s*(up|down)\b(?!\s*[?!]|=\()/

      TOKEN = /(?:&?\.|::)\s*[A-Za-z_]\w*[?!]?|[@$:][A-Za-z_]\w*|[A-Za-z_]\w*[?!]?(?::(?!:))?|[{}]/
      LOOPS = ["while", "until", "for"].freeze
      # What opens a body, but after a value, where it is a modifier.
      MODIFIERS = ["if", "unless", "while", "until"].freeze
      OPENERS = ["class", "module", "begin", "case", "for"].freeze
      BEFORE_VALUE = /(?:\A|[^\w.:@$])(?:then|do|else|elsif|and|or|not|begin|in|when|while|until|if|unless)\z/
      HOLDER = /\b(?:Struct|Data|Class|Module)\.(?:new|define)\z/
      HOLDER_LINE = /\b(?:Struct|Data|Class|Module)\.(?:new|define)\b[^(;]*\z/
      DEF_NAME = /\A\s+(?:(self|[A-Z]\w*)\s*(?:\.|::)\s*)?([A-Za-z_]\w*(?:[?!]|=(?=\s*\())?|[^\w\s(]+)/

      # One open body. body_kind: "class", "singleton", "module", "holder"
      # (`Struct.new(...) do`), "def", "{" or the word that opened it.
      class Body
        attr_reader :body_kind, :body_name, :body_super, :body_line, :body_indent, :body_hides

        def initialize(body_kind, body_name, body_super, body_line, body_indent)
          @body_kind = body_kind
          @body_name = body_name
          @body_super = body_super
          @body_line = body_line
          @body_indent = body_indent
          @body_hides = false
        end

        def hide_next(hides)
          @body_hides = hides
          nil
        end

        # Whether a def in it is this body's and no other's.
        def owns? = ["class", "singleton", "module", "holder"].include?(@body_kind)
      end

      # A `def` of one of the three.
      class Step
        attr_reader :step_name, :step_owner, :step_line, :step_receiver, :step_hidden

        def initialize(step_name, step_owner, step_line, step_receiver, step_hidden)
          @step_name = step_name
          @step_owner = step_owner
          @step_line = step_line
          @step_receiver = step_receiver
          @step_hidden = step_hidden
        end

        def hide(hidden)
          @step_hidden = hidden
          nil
        end
      end

      # Whether Rails runs the `change` of the class `name` and passes over the
      # `up` or `down` beside it.
      # @raise [ArgumentError] when the file does not let gen say
      def self.change_wins?(path, view, name) = MigrationSteps.new(path, view, name).change_wins?

      def initialize(path, view, name)
        @path = path
        @view = view
        @name = name
        @open = Array.new(0) { Body.new("", "", "", 0, 0) }
        @classes = Array.new(0) { Body.new("", "", "", 0, 0) }
        @steps = Array.new(0) { Step.new("", nil_body, 0, "", false) }
        # The lines outside every def; the statements that are not of FIRST, as
        # [the line, that of the class around it].
        @outside = Array.new(0) { 0 }
        @firsts = Array.new(0) { [0, 0] }
        @even = true
        # The first line gen does not read for certain, 0 for none.
        @odd = 0
        @makes = false
        @attr_names = Array.new(0) { "" }
        # The last line of a statement `private :a, :b`.
        @listed_to = 0
        @loop_line = 0
        # "private" or "public" before the def of the same line.
        @given = ""
      end

      def change_wins?
        view_bodies
        chain = own_chain
        refuse_class_steps(chain)
        refuse_extended_steps(chain)
        return false unless named?("change") && (named?("up") || named?("down"))

        lines = chain.map { |body| body.body_line } + [0]
        @firsts.each { |first| odd(first[0]) if lines.include?(first[1]) }
        refuse(@odd) if @odd > 0
        refuse(first_change) if !@even || chain.empty?

        own = @steps.select { |step| lines.include?(step.step_owner.body_line) && step.step_owner.body_line > 0 }
        changes = own.select { |step| step.step_name == "change" && step.step_receiver == "" }
        return false if changes.empty? || own.none? { |step| step.step_name != "change" }

        hidden = changes.count { |step| step.step_hidden }
        refuse(changes[changes.size - 1].step_line) if hidden > 0 && hidden < changes.size
        hidden == 0
      end

      private

      def nil_body = Body.new("", "", "", 0, 0)

      # Whether the file has a method of that name, or a line that may make one.
      def named?(name)
        return true if @steps.any? { |step| step.step_name == name && (name != "change" || step.step_receiver == "") }
        return true if @attr_names.include?(name)

        @makes && @outside.any? { |line| @view.lines[line - 1].to_s.match?(/(?<![\w@$.])#{name}(?![\w?!=])/) }
      end

      def first_change
        @steps.each { |step| return step.step_line if step.step_name == "change" }
        1
      end

      # Notes a line that gen does not read for certain.
      def odd(line)
        @odd = line if @odd == 0 || line < @odd
        nil
      end

      def refuse(line)
        raise ArgumentError, "#{@path}:#{line}: gen cannot tell which of change, up and down Rails would run of " \
                             "#{@name}. Take out the methods that do not run, or leave only defs, constants, classes " \
                             "and private lines beside them, each def and end on a line of its own, the end " \
                             "under its def"
      end

      # A `def self.up` that gen's copy would leave to the class, where nothing
      # runs it; and `class << self; def up`.
      def refuse_class_steps(chain)
        lines = chain.map { |body| body.body_line }
        names = chain.map { |body| body.body_name }
        @view.codes.each_with_index do |code, n|
          found = code.match(CLASS_STEP)
          next if found.nil? || (code.match?(REWRITTEN) && code.scan(CLASS_STEP).size == 1)

          here = @steps.select { |step| step.step_line == n + 1 && step.step_receiver != "" }
          other = @even && !here.empty? && here.none? do |step|
            step.step_receiver == @name || lines.include?(step.step_owner.body_line)
          end
          refuse_class_step(found[1].to_s, n + 1) unless other
        end
        @steps.each do |step|
          next if step.step_name == "change" || step.step_owner.body_kind != "singleton"

          refuse_class_step(step.step_name, step.step_line) if names.include?(step.step_owner.body_name)
        end
        nil
      end

      # A migration with no step of its own whose `up` is the class's by way of
      # a module or a block: Rails runs that one, and here the version would be
      # recorded with nothing done. Silent where another file may have a step.
      def refuse_extended_steps(chain)
        return nil if !@even || chain.empty? || !chain[chain.size - 1].body_super.start_with?("ActiveRecord::Migration")

        lines = chain.map { |body| body.body_line }
        return nil if @steps.any? { |step| step.step_name != "down" && lines.include?(step.step_owner.body_line) }

        at = 0
        @firsts.each do |first|
          next unless lines.include?(first[1]) || first[1] == 0

          code = @view.codes[first[0] - 1].to_s.strip
          return nil if code.match?(/\A(?:include|prepend)\b/)

          at = first[0] if at == 0 && gives_step?(code, first[0], first[1] == 0)
        end
        return nil if at == 0

        raise ArgumentError, "#{@path}:#{at}: gen does not read a step that #{@name} gets this way, so the migration " \
                             "would do nothing here; write `def up` in the class"
      end

      # `extend Steps`, whose module has an `up` or is of another file, or
      # `define_singleton_method(:up)`; outside the class with its name in front.
      def gives_step?(code, line, outside)
        code = code.delete_prefix(outside ? "#{@name}." : "self.") if code.start_with?(outside ? "#{@name}." : "self.")
        return false if outside && code == @view.codes[line - 1].to_s.strip
        return @view.lines[line - 1].to_s.match?(/\bdefine_singleton_method\W+up\b/) if code.match?(/\Adefine_singleton_/)

        found = code.match(/\Aextend\b[\s(]*(?:::)?([A-Z][\w:]*)/)
        return false if found.nil?

        name = found[1].to_s
        here = @view.codes.any? { |other| other.match?(/\bmodule\s+#{name}\b/) }
        !here || @steps.any? { |step| step.step_name == "up" && step.step_owner.body_name.split("::").last == name }
      end

      def refuse_class_step(step, line)
        raise ArgumentError, "#{@path}:#{line}: gen reads the #{step} of a migration as `def #{step}` or " \
                             "`def self.#{step}`, first on its line; write it so"
      end

      # The bodies of the class and of those above it in the file, its own
      # first.
      def own_chain
        out = Array.new(0) { nil_body }
        seen = Array.new(0) { "" }
        wanted = @name
        while wanted != "" && !seen.include?(wanted)
          seen << wanted
          above = ""
          @classes.each do |body|
            next unless body.body_name == wanted

            out << body
            above = body.body_super if body.body_super != ""
          end
          wanted = above
        end
        out
      end

      def view_bodies
        upto = 0
        @view.codes.each_with_index do |code, n|
          @outside << n + 1 unless in_def?
          if n >= upto && code.strip != ""
            upto = @view.statement_end(n) + 1
            note_first(code.strip, n + 1)
          end
          read_line(code.chomp, n + 1)
        end
        @even = false unless @open.empty?
        nil
      end

      def in_def? = @open.any? { |body| body.body_kind == "def" }

      # Whether a statement right in a class, or outside all, is of FIRST.
      def note_first(code, line)
        return nil unless @open.empty? || @open[@open.size - 1].body_kind == "class"
        return nil if code.match?(FIRST) && (code.start_with?("def ") || !code.match?(/;\s*\S/))

        @firsts << [line, @open.empty? ? 0 : @open[@open.size - 1].body_line]
        nil
      end

      def read_line(code, line)
        indent = SourceText.indent_of(code)
        done = 0
        found = code.match(TOKEN)
        until found.nil?
          at = done + found.pre_match.size
          word = found[0].to_s
          done = at + word.size
          before = code[0, at].to_s
          after = code[done, code.size - done].to_s
          case word
          when "def" then done += read_def(before, after, line, indent)
          when "class", "module" then read_class(word, after, line, indent)
          when "end" then close_end(before, after, line, indent)
          when "{" then open_block("{", before, line, indent)
          when "}" then close_brace
          when "do"
            if @loop_line == line
              @loop_line = 0
            else
              open_block("do", before, line, indent)
            end
          when "private", "protected", "public" then read_visibility(word, before, after, line)
          else
            read_word(word, line) unless in_def?
            if OPENERS.include?(word) || (MODIFIERS.include?(word) && !modifier?(before, line))
              @open << Body.new(word, "", "", line, indent)
              @loop_line = line if LOOPS.include?(word)
            end
          end
          found = code[done, code.size - done].to_s.match(TOKEN)
        end
        nil
      end

      # A word outside every def that gives a class methods, or names `change`.
      def read_word(word, line)
        bare = word.sub(/\A(?:&?\.|::)\s*/, "")
        @makes = true if bare.match?(MAKES)
        odd(line) if bare.match?(MAKES) || bare.match?(MIXES)
        odd(line) if bare != word && VISIBILITY.include?(bare)
        odd(line) if bare.delete_prefix(":") == "change" && line > @listed_to
        return nil unless bare.start_with?("attr_")

        text = @view.text_of(line - 1, @view.statement_end(line - 1))
        NAMES.each { |name| @attr_names << name if text.match?(/\b#{name}\b/) }
        nil
      end

      # Whether an `if` after that text of its line belongs to a statement
      # before it.
      def modifier?(before, line)
        text = before.rstrip
        return line > 1 && @view.codes[line - 2].to_s.rstrip.end_with?("\\") if text == ""
        return true if text.match?(/\w[?!]\z/)
        return false if text.match?(BEFORE_VALUE)

        !"=([{,|&!?:;<+-*~>".include?(text[text.size - 1, 1].to_s)
      end

      def read_class(word, after, line, indent)
        own = after.match(/\A\s*<<\s*(\w+)/)
        unless own.nil?
          around = @open.empty? ? "" : @open[@open.size - 1].body_name
          @open << Body.new("singleton", own[1].to_s == "self" ? around : own[1].to_s, "", line, indent)
          return nil
        end
        found = after.match(/\A\s+(?:::)?([A-Z][\w:]*)(?:\s*<\s*(?:::)?([A-Z][\w:]*))?/)
        name = found.nil? ? "" : found[1].to_s
        above = found.nil? ? "" : found[2].to_s
        around = @open.map { |body| body.body_name }.reject { |part| part == "" }
        name = "#{around[around.size - 1]}::#{name}" unless around.empty?
        body = Body.new(word, name, above, line, indent)
        @open << body
        @classes << body if word == "class"
        nil
      end

      # Answers how much of the text the def's name takes.
      def read_def(before, after, line, indent)
        found = after.match(DEF_NAME)
        if found.nil?
          @even = false
          @makes = true
          return 0
        end
        size = found[0].to_s.size
        name = found[2].to_s
        step = NAMES.include?(name)
        note_step(name, found[1].to_s, line) if step
        odd(line) if step && before.strip != "" && !VISIBILITY.include?(before.strip)
        @given = ""
        rest = +""
        rest << after[size, after.size - size].to_s
        n = line
        # Its parameters may run over several lines.
        while rest.lstrip.start_with?("(") && SourceText.matching_close(rest, "(", ")") < 0 && n < @view.codes.size
          rest << "\n" << @view.codes[n].to_s.chomp
          n += 1
        end
        if rest.lstrip.start_with?("(")
          close = SourceText.matching_close(rest, "(", ")")
          @even = false if close < 0
          rest = rest[close + 1, rest.size - close - 1].to_s
        end
        if rest.match?(/\A\s*=(?![=~>])/)
          odd(line) if step || rest.match?(/;\s*\S/)
        else
          @open << Body.new("def", "", "", line, indent)
        end
        size
      end

      def note_step(name, receiver, line)
        at = @open.size - 1
        at -= 1 while at >= 0 && !@open[at].owns?
        owner = at < 0 ? nil_body : @open[at]
        hidden = @given == "" ? owner.body_hides : @given != "public"
        odd(line) unless at == @open.size - 1
        @steps << Step.new(name, owner, line, receiver, hidden)
        nil
      end

      def open_block(word, before, line, indent)
        @open << Body.new(holder?(before, line) ? "holder" : word, "", "", line, indent)
        nil
      end

      # Whether the block after that text is the body of a class of its own.
      def holder?(before, line)
        text = before.rstrip
        return true if text.match?(HOLDER) || text.match?(HOLDER_LINE)
        return false unless text.end_with?(")")

        # Back to the parenthesis that opens its arguments.
        depth = 0
        n = line - 1
        loop do
          i = text.size - 1
          while i >= 0
            depth += 1 if text[i, 1] == ")"
            depth -= 1 if text[i, 1] == "("
            return text[0, i].to_s.rstrip.match?(HOLDER) if depth == 0 && text[i, 1] == "("

            i -= 1
          end
          n -= 1
          return false if n < 0

          text = @view.codes[n].to_s.chomp
        end
      end

      def close_end(before, after, line, indent)
        if @open.empty? || @open[@open.size - 1].body_kind == "{"
          @even = false
          return nil
        end
        body = @open.pop
        first = before.strip == ""
        kind = body.body_kind
        aligned = first ? body.body_indent == indent : body.body_line == line
        @even = false if !aligned && (body.owns? || kind == "def")
        odd(line) if after.strip != "" && ["def", "class", "module"].include?(kind)
        nil
      end

      def close_brace
        if @open.empty? || !["{", "holder"].include?(@open[@open.size - 1].body_kind)
          @even = false
        else
          @open.pop
        end
        nil
      end

      def read_visibility(word, before, after, line)
        return nil if @open.empty? || !@open[@open.size - 1].owns?
        return nil unless before.strip == "" || before.rstrip.end_with?(";")

        rest = after.strip
        body = @open[@open.size - 1]
        if rest == "" || rest.start_with?(";")
          body.hide_next(word != "public")
        elsif rest.match?(/\Adef\b/)
          @given = word
        else
          stop = @view.statement_end(line - 1)
          text = @view.text_of(line - 1, stop).strip.delete_prefix(word).strip
          return odd(line) unless text.match?(LISTED)

          @listed_to = stop + 1
          return nil unless text.match?(/[:"']change\b(?![?!=])/)

          here = @steps.select { |step| step.step_name == "change" && step.step_owner.body_line == body.body_line }
          odd(line) if here.empty?
          here.each { |step| step.hide(word != "public") }
        end
        nil
      end
    end
  end
end
