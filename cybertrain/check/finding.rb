module Cybertrain
  module Check
    # A place in a file: line and column count from 1, columns in characters.
    Position = Struct.new(:line, :column)

    # From `from` up to, and not including, `to`. A rule gets one from a
    # source (TemplateSource, RubySource) or from Span.line.
    Span = Struct.new(:file, :from, :to) do
      # The start of a line, for what has no better place.
      def self.line(file, line)
        new(file, Position.new(line, 1), Position.new(line, 1))
      end
    end

    # One replacement of text: applied as it is, the finding is gone.
    Edit = Struct.new(:span, :replacement) do
      def to_h
        { file: span.file, start: span.from.to_h, end: span.to.to_h, replacement: replacement }
      end
    end

    # A way to repair a finding: a command to run, edits to make, or only the
    # words. Offer edits only where making them is certain to be right about
    # the text (the name is there and is all that is replaced).
    Fix = Struct.new(:description, :command, :edits) do
      # "use title": the text of span becomes replacement.
      def self.replace(description, span, replacement)
        new(description, nil, [Edit.new(span, replacement)])
      end

      # A command the reader runs.
      def self.run(description, command)
        new(description, command, [])
      end

      # Words alone.
      def self.hint(description)
        new(description, nil, [])
      end

      def to_h
        { description: description, command: command, edits: edits.map(&:to_h) }
      end
    end

    # What a rule found. severity is "error" or "warning".
    Finding = Struct.new(:rule, :severity, :span, :message, :did_you_mean, :fixes) do
      def error? = severity == "error"
      def file = span.file
      def line = span.from.line
      def column = span.from.column

      def sort_key
        [file, line, column, rule, message]
      end
    end

    # What a family of rules writes to while it runs (Rules).
    class Findings
      # rule: its id; reason: why it did not look everywhere; lasting: whether
      # that is how the application is meant to be, and no mistake in it.
      Gap = Struct.new(:rule, :reason, :lasting)

      attr_reader :list, :unjudged, :gaps

      # @param enabled [Array<String>] the ids of the rules that run
      def initialize(enabled)
        @enabled = enabled
        @list = []
        @unjudged = 0
        @gaps = []
      end

      # Whether rule runs; add ignores the others, so ask only to save work.
      def enabled?(rule)
        @enabled.include?(rule)
      end

      # Reports rule at span. severity: "warning" lowers an error where the
      # rule cannot be sure; without it the rule's own.
      def add(rule, span, message, severity: nil, did_you_mean: [], fixes: [])
        known = Rules.find(rule) || raise(ArgumentError, "no rule #{rule}")
        return nil unless enabled?(rule)

        @list << Finding.new(rule, severity || known.severity, span, message, did_you_mean, fixes)
        nil
      end

      # Counts references a rule had to leave alone (a computed name, an
      # unknown type). The report gives the number, so that silence is not
      # read as proof.
      def leave_unjudged(count = 1)
        @unjudged += count
        nil
      end

      # Says that rules could not look everywhere. What they found stays; the
      # report lists them as skipped, with the reason, and no comment for them
      # is called unused.
      def incomplete(rules, reason, lasting: false)
        rules.each { |rule| @gaps << Gap.new(rule, reason, lasting) if enabled?(rule) }
        nil
      end
    end

    # The names of dictionary closest to name, best first, at most three.
    def self.similar(name, dictionary)
      require "did_you_mean"
      DidYouMean::SpellChecker.new(dictionary: dictionary.map(&:to_s)).correct(name.to_s).first(3)
    end
  end
end
