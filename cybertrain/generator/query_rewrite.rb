require "cybertrain/generator/code_view"
require "cybertrain/generator/expect_argument"
require "cybertrain/generator/rails_errors"
require "cybertrain/generator/source_text"

module Cybertrain
  module Gen
    # Two query methods of Rails whose answer hangs on what follows them
    # (docs/design.md D297), as the copy of a file says them
    # (gen/lifted/**, gen/concerns/**, a scope in gen/models/**):
    #
    # - `group` before a calculation answers a Hash, and before anything else
    #   records. The first is Cybertrain::GroupedRelation, a class of its own;
    #   for the second the copy says `group_rows__sql`.
    # - `unscoped { ... }` answers what its block does, `unscoped` a relation;
    #   the copy says `unscoped_block__sql { ... }`.
    #
    # Which `group` it is, is read off the chain it stands in. A chain that
    # ends after it is a method's or a scope's answer, or a variable's value:
    # then the calls of that name say. What nothing says is records.
    module QueryRewrite
      # What keeps a grouped relation one (GroupedRelation's own methods).
      GROUPED = %w[where not rewhere having order reorder in_order_of reverse_order unscope limit offset distinct none
                   joins left_joins left_outer_joins merge group].freeze
      # What answers a Hash of the groups.
      COUNTED = %w[count size sum minimum maximum average calculate async_count async_sum async_minimum async_maximum
                   async_average].freeze
      CALL = /(?<![\w@$:])(group|unscoped)(?![\w?!:=])/
      ENCLOSING = /\b(?:scope|def|has_many|has_one|belongs_to|has_and_belongs_to_many|default_scope)\b/
      SEARCHED = "{app,lib}/**/*.{rb,erb}"

      @root = ""
      @texts = Array.new(0) { "" }
      @read = false

      # The application whose files say what is called on a scope.
      def self.use_root(root)
        @root = root
        @read = false
        nil
      end

      # The Ruby of the application's files, its templates' too.
      def self.texts
        return @texts if @read

        found = Array.new(0) { "" }
        unless @root == ""
          Dir.glob("#{@root}/#{SEARCHED}").sort.each do |path|
            next unless File.file?(path)

            text = SourceText.ruby_text(path)
            found << (path.end_with?(".erb") ? RailsErrors.template_code(text) : text) if text.valid_encoding?
          end
        end
        @read = true
        @texts = found
      end

      # Whether the text may have something to rewrite.
      def self.in?(text) = (text.include?("group") || text.include?("unscoped")) && text.match?(CALL)

      # The text of the file `path` with the two written out, line for line.
      def self.of(path, text)
        return text unless text.valid_encoding? && in?(text)

        code = code_of(text)
        # A method `group` of the application's own.
        own = text.match?(/\bdef\s+(?:self\.)?group(?![\w?!=])/)
        out = +""
        from = 0
        at = 0
        while (m = code[at, code.size - at].to_s.match(CALL))
          start = at + m.begin(0)
          word = m[1].to_s
          stop = start + word.size
          at = stop
          next if defined_at?(code, start) || (!on_receiver?(code, start) && !path.start_with?("app/models/"))

          name = word == "unscoped" ? block_name(code, stop) : group_name(text, code, start, stop, own)
          next if name == word

          out << text[from, start - from].to_s << name
          from = stop
        end
        from == 0 ? text : out << text[from, text.size - from].to_s
      end

      def self.code_of(text) = CodeView.of(text).codes.join

      def self.defined_at?(code, at) = code[0, at].to_s.match?(/\b(?:def|alias|undef)\s+(?:self\.)?\z/)

      def self.on_receiver?(code, at) = code[0, at].to_s.match?(/\.\s*\z/)

      def self.block_name(code, stop)
        code[stop, code.size - stop].to_s.match?(/\A(?:\(\s*\))?[ \t]*(?:\{|do\b)/) ? "unscoped_block__sql" : "unscoped"
      end

      def self.group_name(text, code, start, stop, own)
        rest = code[stop, 2].to_s
        called = rest.start_with?("(") || rest.match?(/\A [^\s=]/)
        return "group" if !called || (own && !on_receiver?(code, start))

        unless rest.start_with?("(")
          # `group :kind` ends its chain.
          return counted_later?(text, code, start, ending(code, stop)) ? "group" : "group_rows__sql"
        end
        stop = after_brackets(code, stop)
        found = follow(code, stop)
        found = :counted if found == :end && counted_later?(text, code, start, chain_end(code, stop))
        found == :counted ? "group" : "group_rows__sql"
      end

      def self.ending(code, from)
        i = from
        i += 1 while i < code.size && code[i, 1] != "\n" && code[i, 1] != "}"
        i
      end

      # What comes of a grouped relation whose call ends at i: :counted for a
      # calculation, :read for another method, :end for none.
      def self.follow(code, i)
        loop do
          name = next_call(code, i)
          return :end if name == ""
          return :counted if COUNTED.include?(name)
          return :read unless GROUPED.include?(name)

          i = after_call(code, i, name)
        end
      end

      # Where the chain that goes on at i ends.
      def self.chain_end(code, i)
        loop do
          name = next_call(code, i)
          return i if name == ""

          i = after_call(code, i, name)
        end
      end

      # The name of the method called on what ends at i, "" for none.
      def self.next_call(code, i)
        k = skip_blank(code, i)
        k += 1 if code[k, 2] == "&."
        return "" unless code[k, 1] == "." && code[k + 1, 1] != "."

        SourceText.word_at(code, skip_blank(code, k + 1))
      end

      def self.after_call(code, i, name)
        k = skip_blank(code, i)
        k += 1 if code[k, 2] == "&."
        k = skip_blank(code, k + 1) + name.size
        k += 1 if "?!".include?(code[k, 1].to_s) && k < code.size
        k = after_brackets(code, k) if code[k, 1] == "("
        # A block in braces is the call's; `do` ends the chain.
        j = k
        j += 1 while code[j, 1] == " "
        code[j, 1] == "{" ? after_brackets(code, j) : k
      end

      def self.skip_blank(code, i)
        k = i
        k += 1 while k < code.size && " \t\r\n".include?(code[k, 1].to_s)
        k
      end

      # Behind the bracket that closes the one at i.
      def self.after_brackets(code, i)
        depth = 0
        k = i
        while k < code.size
          ch = code[k, 1].to_s
          depth += 1 if "([{".include?(ch)
          depth -= 1 if ")]}".include?(ch)
          k += 1
          break if depth == 0
        end
        k
      end

      # Whether what the chain with the `group` at `start`, which ends at
      # `stop`, is the value of is counted elsewhere.
      def self.counted_later?(text, code, start, stop)
        # An argument (`merge(...)`) is a relation's.
        return false if code[skip_blank(code, stop), 1].to_s.match?(/[),\]]/)

        before = code[0, start].to_s.sub(/\.\s*\z/, "")
        whole = on_receiver?(code, start)
        receiver = whole ? ExpectArgument.receiver(before) : ""
        before = before[0, before.rstrip.size - receiver.size].to_s if whole
        given = before.match(/(@?[a-z_]\w*)\s*(?:\|\|)?=\s*\z/)
        method = enclosing(text, code, start)
        return counted?(method) if given.nil?

        name = given[1].to_s
        if name.start_with?("@")
          return texts_counted?(name) || counted_in?(code, name)
        end
        rest = code[stop, code.size - stop].to_s
        close = rest.match(/^\s*(?:def|scope)\b/)
        rest = rest[0, close.begin(0)].to_s unless close.nil?
        # The method's answer may be the variable.
        counted_in?(rest, name) || (rest.match?(/^\s*#{name}\s*$/) && counted?(method))
      end

      # The name of the scope or the method the code at i is in, "" in an
      # association's scope, which is always records.
      def self.enclosing(text, code, i)
        line = 0
        found = ""
        code[0, i].to_s.lines.each_with_index { |one, n| line = n if one.match?(ENCLOSING) }
        m = text.lines[line].to_s.match(/\b(?:scope[\s(]+:?["']?|def\s+(?:self\.)?)([a-z_]\w*[?!]?)/)
        found = m[1].to_s unless m.nil?
        found
      end

      # Whether the application counts what the method of that name answers.
      def self.counted?(name) = name != "" && texts_counted?(name)

      def self.texts_counted?(name) = texts.any? { |text| text.include?(name) && counted_in?(code_of(text), name) }

      def self.counted_in?(code, name)
        from = 0
        while (at = code.index(name, from))
          from = at + name.size
          next if at > 0 && SourceText.word_char?(code[at - 1, 1].to_s)
          next if SourceText.word_char?(code[from, 1].to_s) || defined_at?(code, at)

          k = code[from, 1] == "(" ? after_brackets(code, from) : from
          return true if follow(code, k) == :counted
        end
        false
      end
    end
  end
end
