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

    NOT_UTF8 = "it is not valid UTF-8"

    # The place of the first character of text that is not valid.
    def self.encoding_span(file, text)
      text.each_line.with_index(1) do |line, number|
        next if line.valid_encoding?

        at = Position.new(number, line.each_char.find_index { |char| !char.valid_encoding? } + 1)
        return Span.new(file, at, at)
      end
      Span.line(file, 1)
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

    # The names of dictionary closest to name, best first, at most three;
    # never name itself, which is there under some other condition.
    def self.similar(name, dictionary)
      require "did_you_mean"
      names = dictionary.map(&:to_s) - [name.to_s]
      DidYouMean::SpellChecker.new(dictionary: names).correct(name.to_s).first(3)
    end

    # The one of names that is clearly meant by name: a slip or two away,
    # and nearer than every other. nil when there is none: an edit is offered
    # for it alone.
    def self.nearest(name, names)
      near = misspelled(name, names)
      near[0][1] if near.size == 1 || (near.size > 1 && near[0][0] < near[1][0])
    end

    # Those of names that name may be a slip of, as [slips, other], the
    # nearest first.
    def self.misspelled(name, names)
      names.uniq.filter_map { |other| (count = slips(name, other)) && [count, other] }
           .sort_by.with_index { |(count, _), at| [count, at] }
    end

    # How many slips (a letter wrong, missing, too many, or two exchanged)
    # name is from other; nil for none and for more than its length lets pass
    # for a slip. What both have before the last `/` or `.`, and a route
    # helper's ending, make neither longer.
    def self.slips(name, other)
      return nil if name == other

      shared = [name, other].map { |each| each[%r{\A.*[/.]}m].to_s }
      name, other = [name, other].map { |each| each.delete_prefix(shared[0]) } if shared[0] == shared[1]
      ending = name[/_(?:path|url)\z/]
      name, other = [name, other].map { |each| each.delete_suffix(ending) } if ending && other.end_with?(ending)
      least = [name.length, other.length].min
      most = 1 + (least / 6)
      return nil if least < 3 || (name.length - other.length).abs > most

      require "did_you_mean"
      count = exchanged?(name, other) ? 1 : DidYouMean::Levenshtein.distance(name, other)
      count <= most ? count : nil
    end

    def self.exchanged?(name, other)
      return false unless name.length == other.length

      apart = (0...name.length).select { |at| name[at] != other[at] }
      apart.size == 2 && apart[1] == apart[0] + 1 &&
        name[apart[0]] == other[apart[1]] && name[apart[1]] == other[apart[0]]
    end
  end
end
