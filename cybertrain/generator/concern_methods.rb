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
    # methods are written into each model instead.
    module ConcernMethods
      # What gen does not copy as a method of the class.
      NOT_DEFS = %w[attr_accessor attr_reader attr_writer alias alias_method delegate define_method include extend
                    mattr_accessor cattr_accessor class_attribute scope].freeze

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
