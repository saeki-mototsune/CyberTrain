require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # Whose the `def change`, `def up` and `def down` of a file with a migration
    # of Rails are. Rails runs a public `change` where the class has one, else
    # `up` and `down`; a wrong answer would record the version without a step of
    # it. So the file is read as nested bodies, each closed by its own `end` or
    # brace, and refused with the line where that does not come out even.
    class MigrationSteps
      CHANGE = /\bdef\s+change\b(?!\s*[?!]|=\()/
      UP = /\bdef\s+(?:self\.|[A-Z]\w*\.)?(?:up|down)\b(?!\s*[?!]|=\()/
      # A step that some other line makes, names or takes away.
      MADE = /\b(?:define_method|define_singleton_method|alias_method|alias|undef_method|remove_method|undef)\b(.*)/
      # Of Rails 2, where gen reads `def self.up`.
      SINGLETON = /\bclass\s*<<|\bdef\s+[A-Z]\w*\.(?:up|down)\b/

      TOKEN = /(?:&?\.|::)\s*[A-Za-z_]\w*[?!]?|[@$:][A-Za-z_]\w*|[A-Za-z_]\w*[?!]?(?::(?!:))?|[{}]/
      LOOPS = ["while", "until", "for"].freeze
      # What opens a body, but after a value, where it is a modifier.
      MODIFIERS = ["if", "unless", "while", "until"].freeze
      OPENERS = ["class", "module", "begin", "case", "for"].freeze
      BEFORE_VALUE = /(?:\A|[^\w.:@$])(?:then|do|else|elsif|and|or|not|begin|in|when|while|until|if|unless)\z/
      HOLDER = /\b(?:Struct|Data|Class|Module)\.(?:new|define)\z/
      HOLDER_LINE = /\b(?:Struct|Data|Class|Module)\.(?:new|define)\b[^(;]*\z/
      DEF_NAME = /\A\s+(?:(self|[A-Z]\w*)\s*\.\s*)?([A-Za-z_]\w*(?:[?!]|=(?=\s*\())?|[^\w\s(]+)/

      # One open body. body_kind: "class", "singleton", "module", "holder"
      # (`Struct.new(...) do`), "def", "{" or the word that opened it.
      class Body
        attr_reader :body_kind, :body_name, :body_super, :body_line, :body_indent, :body_mixed, :body_hides

        def initialize(body_kind, body_name, body_super, body_line, body_indent)
          @body_kind = body_kind
          @body_name = body_name
          @body_super = body_super
          @body_line = body_line
          @body_indent = body_indent
          @body_mixed = Array.new(0) { "" }
          @body_hides = false
        end

        def hide_next(hides)
          @body_hides = hides
          nil
        end

        # Whether a def in it is this body's and no other's.
        def owns? = ["class", "singleton", "module", "holder"].include?(@body_kind)
      end

      # A `def` of one of the three. step_sure: nothing stands between it and
      # the body it is in.
      class Step
        attr_reader :step_name, :step_owner, :step_line, :step_sure, :step_receiver, :step_hidden

        def initialize(step_name, step_owner, step_line, step_sure, step_receiver, step_hidden)
          @step_name = step_name
          @step_owner = step_owner
          @step_line = step_line
          @step_sure = step_sure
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
      def self.change_wins?(path, view, name)
        change = view.codes.any? { |code| code.match?(CHANGE) } || made_line(view, "change") > 0
        up = view.codes.any? { |code| code.match?(UP) } || made_line(view, "up") > 0 || made_line(view, "down") > 0
        singleton = view.codes.any? { |code| code.match?(SINGLETON) }
        return false unless up && (change || singleton)

        MigrationSteps.new(path, view, name).change_wins?(change)
      end

      # The first line (1-based) that makes the method in another way than
      # `def`, 0 for none.
      def self.made_line(view, step)
        view.lines.each_with_index do |line, n|
          found = line.match(MADE)
          next if found.nil?
          return n + 1 if found[1].to_s.match?(/(?<![\w@$.])#{step}(?![\w?!=])/)
        end
        0
      end

      def initialize(path, view, name)
        @path = path
        @view = view
        @name = name
        @open = Array.new(0) { Body.new("", "", "", 0, 0) }
        @classes = Array.new(0) { Body.new("", "", "", 0, 0) }
        @steps = Array.new(0) { Step.new("", nil_body, 0, false, "", false) }
        @even = true
        @loop_line = 0
        # "private" or "public" before the def of the same line.
        @given = ""
      end

      # change: whether a step called change is anywhere in the file.
      def change_wins?(change)
        view_bodies
        chain = own_chain
        refuse_singleton(chain)
        return false unless change

        line = first_change
        ["change", "up", "down"].each do |step|
          made = MigrationSteps.made_line(@view, step)
          refuse(made) if made > 0
        end
        refuse(line) if !@even || chain.empty?

        public_one = false
        decided = false
        beside = false
        chain.each do |body|
          here = @steps.select { |step| step.step_owner.body_line == body.body_line }
          here.each do |step|
            beside = true unless step.step_name == "change"
            next unless step.step_name == "change" && step.step_receiver == ""

            refuse(step.step_line) unless step.step_sure
          end
          own = here.select { |step| step.step_name == "change" && step.step_receiver == "" }
          next if decided || own.empty?

          decided = true
          public_one = !own[own.size - 1].step_hidden
        end
        refuse_others(chain)
        beside && public_one
      end

      private

      def nil_body = Body.new("", "", "", 0, 0)

      def first_change
        @view.codes.each_with_index { |code, n| return n + 1 if code.match?(CHANGE) }
        1
      end

      def refuse(line)
        raise ArgumentError, "#{@path}:#{line}: gen cannot tell which of change, up and down Rails would run of " \
                             "#{@name}. Write each class, def and end on a line of its own, the end under the line " \
                             "it closes, outside any if or block, or take out the methods that do not run"
      end

      # `class << self; def up`, which would be left out without a word.
      def refuse_singleton(chain)
        @steps.each do |step|
          next if step.step_name == "change"

          owner = step.step_owner
          held = owner.body_kind == "singleton" || (step.step_receiver != "" && step.step_receiver != "self")
          next unless held
          next unless step.step_receiver == @name || chain.any? { |body| body.body_name == owner.body_name }

          raise ArgumentError, "#{@path}:#{step.step_line}: gen reads the #{step.step_name} of a migration as " \
                               "`def #{step.step_name}` or `def self.#{step.step_name}`; write it so"
        end
        nil
      end

      # A change that a module of the file or a block may give the class.
      def refuse_others(chain)
        @steps.each do |step|
          next unless step.step_name == "change"

          owner = step.step_owner
          refuse(step.step_line) if owner.body_kind == "" && !step.step_sure
          next unless owner.body_kind == "module"

          short = owner.body_name.split("::").last.to_s
          refuse(step.step_line) if chain.any? { |body| body.body_mixed.include?(short) }
        end
        nil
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
        @view.codes.each_with_index { |code, n| read_line(code.chomp, n + 1) }
        @even = false unless @open.empty?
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
          when "def" then done += read_def(after, line, indent)
          when "class", "module" then read_class(word, after, line, indent)
          when "end" then close_end(before, line, indent)
          when "{" then open_block("{", before, line, indent)
          when "}" then close_brace
          when "do"
            if @loop_line == line
              @loop_line = 0
            else
              open_block("do", before, line, indent)
            end
          when "private", "protected", "public" then read_visibility(word, before, after, line)
          when "include", "prepend" then read_mixed(before, after)
          else
            if OPENERS.include?(word) || (MODIFIERS.include?(word) && !modifier?(before, line))
              @open << Body.new(word, "", "", line, indent)
              @loop_line = line if LOOPS.include?(word)
            end
          end
          found = code[done, code.size - done].to_s.match(TOKEN)
        end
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
      def read_def(after, line, indent)
        found = after.match(DEF_NAME)
        if found.nil?
          @even = false
          return 0
        end
        size = found[0].to_s.size
        name = found[2].to_s
        note_step(name, found[1].to_s, line) if ["change", "up", "down"].include?(name)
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
        @open << Body.new("def", "", "", line, indent) unless rest.match?(/\A\s*=(?![=~>])/)
        size
      end

      def note_step(name, receiver, line)
        at = @open.size - 1
        at -= 1 while at >= 0 && !@open[at].owns?
        owner = at < 0 ? nil_body : @open[at]
        hidden = @given == "" ? owner.body_hides : @given != "public"
        @steps << Step.new(name, owner, line, at == @open.size - 1, receiver, hidden)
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

      def close_end(before, line, indent)
        if @open.empty? || @open[@open.size - 1].body_kind == "{"
          @even = false
          return nil
        end
        body = @open.pop
        first = before.strip == ""
        kind = body.body_kind
        aligned = first ? body.body_indent == indent : body.body_line == line
        @even = false if !aligned && (body.owns? || kind == "def")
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
        elsif rest.match?(/\A\(?\s*def\b/)
          @given = word
        else
          text = @view.text_of(line - 1, @view.statement_end(line - 1))
          if text.match?(/[:"'\s(\[]change\b/)
            @steps.each { |step| step.hide(word != "public") if step.step_owner.body_line == body.body_line }
          elsif text.match?(/\*|\(\s*[A-Z]|\s[A-Z]|["']/)
            @even = false
          end
        end
        nil
      end

      def read_mixed(before, after)
        return nil if @open.empty? || !@open[@open.size - 1].owns? || before.strip != ""

        after.scan(/[A-Z][\w:]*/) { |found| @open[@open.size - 1].body_mixed << found.to_s.split("::").last.to_s }
        nil
      end
    end
  end
end
