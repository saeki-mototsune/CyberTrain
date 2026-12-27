require "cybertrain/generator/source_text"
require "cybertrain/generator/closure_lift"
require "cybertrain/generator/controller_scan"

module Cybertrain
  module Gen
    # The methods a model's concern gives the class: those of `class_methods
    # do ... end` or `module ClassMethods` (docs/design.md D267).
    #
    # gen writes them as methods of the concern's module, with a forwarder in
    # each model. That does for a method that uses its arguments and the
    # concern's constants alone. In one that needs the model (`where(...)`,
    # `new`, `self`, `@cache`), `self` would be the module: such a concern's
    # methods are written into each model instead, where the concern's
    # constants are read by their full names.
    module ConcernMethods
      # What gen does not copy as a method of the class.
      NOT_DEFS = %w[attr_accessor attr_reader attr_writer alias alias_method delegate define_method include extend
                    mattr_accessor cattr_accessor class_attribute scope].freeze

      # The words that say who may call a method. gen does not hold a class
      # method of a concern to them.
      VISIBILITY = %w[private protected public private_class_method public_class_method].freeze

      # A method (or a constant) of the block's own level: its name and the
      # lines (1-based, of the block's body) from its first to its last.
      class Part
        attr_reader :part_name, :part_first, :part_last

        def initialize(part_name, part_first, part_last)
          @part_name = part_name
          @part_first = part_first
          @part_last = part_last
        end

        def holds?(line) = line >= @part_first && line <= @part_last
      end

      # A line of the block without the word that says who may call its
      # method: `private def x` is `def x`, `private :x` an empty line.
      def self.shown(line)
        text = line.strip
        word = SourceText.word_at(text, 0)
        return line unless VISIBILITY.include?(word)

        rest = text[word.size, text.size].to_s.strip
        return line if rest == "" || rest.start_with?("#")
        return "\n" if rest.start_with?(":", "*", "\"", "'", "(:", "(*", "(\"", "('", "[", "%")

        "#{" " * SourceText.indent_of(line)}#{rest}\n"
      end

      # The methods written in the block, or its constants.
      # @raise [ArgumentError] for a method inside an `if` or another block,
      #   which would be no class method
      def self.parts(concern, constants)
        out = Array.new(0) { Part.new("", 0, 0) }
        return out if concern.class_method_lines.empty?

        path = ControllerScan.app_path(concern.concern_file)
        tokens = LiftTokens.new(path, concern.class_method_lines.join)
        k = 0
        inside = -1
        while k < tokens.token_words.size
          w = tokens.word(k)
          last = last_of(tokens, k)
          if w == "def" && tokens.keyword?(k)
            n = tokens.word(k + 1) == "self" && tokens.word(k + 2) == "." ? k + 3 : k + 1
            if k < inside
              line = concern.class_method_body_lines[tokens.line_of(tokens.from_of(k)) - 1]
              raise ArgumentError, "#{path}:#{line}: gen copies the methods that stand in class_methods itself, and " \
                                   "def #{tokens.word(n)} is inside another block; move it out"
            end
            out << part_of(tokens, tokens.word(n), k, last) unless constants
            k = last
          elsif constants && k > inside && tokens.starts_line?(k) && constant?(w) && tokens.word(k + 1) == "="
            out << part_of(tokens, w, k, last)
          elsif tokens.close_of(k) > inside
            inside = tokens.close_of(k)
          end
          k += 1
        end
        out
      end

      def self.part_of(tokens, name, from, to)
        Part.new(name, tokens.line_of(tokens.from_of(from)), tokens.line_of(tokens.from_of(to)))
      end

      # The last token of the method or the statement that token k begins.
      def self.last_of(tokens, k)
        return tokens.close_of(k) if tokens.word(k) == "def" && tokens.close_of(k) >= 0

        while k + 1 < tokens.token_words.size
          break if tokens.word(k + 1) == "\n" && tokens.ends_statement?(k + 1)

          k = tokens.close_of(k) > k ? tokens.close_of(k) : k + 1
        end
        k
      end

      def self.constant?(word) = word >= "A" && word < "["

      # The constants of the concern's module, those its class_methods set
      # included: a block sets its constants in the module around it.
      def self.constants_of(concern)
        path = ControllerScan.app_path(concern.concern_file)
        names = parts(concern, true).map { |part| part.part_name }
        tokens = LiftTokens.new(path, concern.concern_lift_text)
        k = 0
        k += 1 while k < tokens.token_words.size && !opens_module?(tokens, k, concern.concern_line)
        hidden = Array.new(0) { "" }
        constants_in(tokens, k, hidden).each { |name| names << name }
        names.reject { |name| hidden.include?(name) || name == "ClassMethods" }
      end

      # The constants that the body of the class or module of token k sets,
      # the names of its private_constant lines added to `hidden`.
      def self.constants_in(tokens, k, hidden)
        names = Array.new(0) { "" }
        last = tokens.close_of(k)
        k += 1
        while k < last
          w = tokens.word(k)
          if tokens.starts_line?(k)
            names << w if constant?(w) && tokens.word(k + 1) == "="
            names << tokens.word(k + 1) if (w == "class" || w == "module") && constant?(tokens.word(k + 1))
            names_after(tokens, k).each { |name| hidden << name } if w == "private_constant"
          end
          k = [k, tokens.close_of(k)].max + 1
        end
        names
      end

      # Whether the constant's name at token k is read there: no part of
      # `A::B`, no key and no method's name.
      def self.names_constant?(tokens, k)
        return false if tokens.word(k - 1) == "::" || !tokens.keyword?(k)

        !(tokens.word(k + 1) == "(" && tokens.joined?(k))
      end

      def self.opens_module?(tokens, k, line)
        tokens.word(k) == "module" && tokens.line_of(tokens.from_of(k)) == line && tokens.close_of(k) > k
      end

      # The Symbols of a line, from token k on.
      def self.names_after(tokens, k)
        names = Array.new(0) { "" }
        until tokens.word(k) == "\n" || tokens.word(k) == ""
          names << tokens.word(k + 1) if tokens.word(k) == ":"
          k += 1
        end
        names
      end

      # `text`, code of the concern written elsewhere, with each constant of
      # `names` under the name of its module, which the class it goes to or
      # another concern may have a constant of its own for.
      def self.qualified(concern, text, names)
        return text if names.none? { |name| text.include?(name) }

        tokens = LiftTokens.new(ControllerScan.app_path(concern.concern_file), text)
        ats = Array.new(0) { 0 }
        tokens.token_words.each_with_index do |w, k|
          next unless names.include?(w) && names_constant?(tokens, k)

          ats << tokens.from_of(k)
        end
        out = +""
        n = 0
        at = 0
        text.each_line do |line|
          n += 1
          if tokens.text_line?(n)
            out << qualified_text(line, concern.concern_name, names)
          else
            line.chars.each_with_index do |ch, i|
              out << "#{concern.concern_name}::" if ats.include?(at + i)
              out << ch
            end
          end
          at += line.size
        end
        out
      end

      # The same of a heredoc's line, in its `#{...}` alone.
      def self.qualified_text(line, owner, names)
        out = +""
        depth = 0
        i = 0
        while i < line.size
          ch = line[i, 1].to_s
          depth += 1 if ch == "{" && (depth > 0 || (i > 0 && line[i - 1, 1] == "#"))
          depth -= 1 if ch == "}" && depth > 0
          word = SourceText.word_char?(ch) ? SourceText.word_at(line, i) : ""
          if word == ""
            out << ch
            i += 1
            next
          end
          before = i.zero? ? "" : line[i - 1, 1].to_s
          out << "#{owner}::" if depth > 0 && names.include?(word) && before != ":" && before != "."
          out << word
          i += word.size
        end
        out
      end

      # Whether a method of the concern reads its class.
      def self.needs_class?(concern)
        return false unless ControllerScan.app_path(concern.concern_file).start_with?("app/models/")

        source = concern.class_method_lines.join
        return false if concern.class_method_names.empty?

        tokens = LiftTokens.new(ControllerScan.app_path(concern.concern_file), source)
        starts = Array.new(0) { 0 }
        tokens.token_words.each_with_index { |w, k| starts << k if w == "def" && tokens.starts_line?(k) }
        starts.each_with_index do |from, n|
          to = n + 1 < starts.size ? starts[n + 1] : tokens.token_words.size
          return true if reads_class?(tokens, source, from, to, concern.class_method_names)
        end
        false
      end

      # Whether tokens from...to, a method, use `self`, an `@x`, `super` or a
      # name that is none of Ruby's, of the method's locals and of methods.
      def self.reads_class?(tokens, source, from, to, methods)
        known = methods + locals_of(tokens, from, to)
        lines = source.lines
        k = from + 2
        # `def self.x`.
        k += 2 if tokens.word(from + 1) == "self" && tokens.word(from + 2) == "."
        while k < to
          w = tokens.word(k)
          return true if w.start_with?("@") || ((w == "self" || w == "super") && tokens.keyword?(k))
          return true if name?(tokens, k) && !known.include?(w)
          # A heredoc's text is no tokens.
          return true if w.start_with?("<<") && lines.any? { |line| line.include?("\#{") }

          k += 1
        end
        false
      end

      # Whether token k is a name written without a receiver.
      def self.name?(tokens, k)
        w = tokens.word(k)
        return false unless local?(w) && tokens.keyword?(k) && tokens.word(k - 1) != "::"

        !ClosureLift::RUBY_WORDS.include?(w)
      end

      def self.local?(word) = (word >= "a" && word < "{") || word.start_with?("_")

      # The parameters of the method, those of its blocks, and what it
      # assigns.
      def self.locals_of(tokens, from, to)
        names = Array.new(0) { "" }
        k = from + 1
        k += 2 if tokens.word(k) == "self" && tokens.word(k + 1) == "."
        k += 1
        k += 1 if ["?", "!", "="].include?(tokens.word(k))
        close = tokens.word(k) == "(" ? tokens.close_of(k) : -1
        i = k
        while i < to
          w = tokens.word(i)
          if i < close
            names << w if local?(w) && ["(", ",", "*", "**", "&", "\n"].include?(tokens.word(i - 1))
          elsif w == "|" || w == "->"
            i = note_parameters(tokens, i + 1, to, names)
            next
          elsif local?(w) && tokens.word(i - 1) != "."
            after = tokens.word(i + 1)
            assigns = after == "=" || %w[||= &&= += -= *= /= <<=].include?(after)
            names << w if assigns || tokens.word(i - 1) == "=>" || (after == "," && listed?(tokens, i, to))
          end
          i += 1
        end
        names
      end

      # Whether token i is among the names of `a, b = pair`.
      def self.listed?(tokens, i, to)
        k = i
        k += 2 while k + 2 < to && tokens.word(k + 1) == "," && local?(tokens.word(k + 2))
        tokens.word(k + 1) == "="
      end

      # Adds the parameters from token k on, up to the closing `|` or `)`;
      # answers the token after them.
      def self.note_parameters(tokens, k, to, names)
        while k < to && !["|", ")", "{", "do", "\n"].include?(tokens.word(k))
          names << tokens.word(k) if local?(tokens.word(k)) && !["=", ":"].include?(tokens.word(k - 1))
          k += 1
        end
        k + 1
      end

      # Raises ArgumentError for a line of the block's own level that makes a
      # method some other way: `line`, line `number`, is one of a block
      # opened at `indent`.
      def self.refuse_other(path, number, line, indent)
        return nil if SourceText.indent_of(line) > indent + 2

        word = SourceText.word_at(line.strip, 0)
        return nil unless NOT_DEFS.include?(word)

        raise ArgumentError, "#{path}:#{number}: gen copies the methods of a concern's class_methods that are written " \
                             "with def, and not #{word}; write def ... for each"
      end
    end
  end
end
