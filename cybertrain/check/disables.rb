require "cybertrain/check/finding"

module Cybertrain
  module Check
    # The comments that switch a rule off for one place:
    #
    #   <%# cybertrain:disable RULE[, RULE] -- reason %>    in a template
    #   # cybertrain:disable RULE[, RULE] -- reason         in Ruby and YAML
    #
    # on the line of the finding (for a template, a line of its tag), or alone
    # on the line, or lines, directly above. There is no form for a file or
    # for every rule. A comment that names no such rule is an error; one that
    # hid nothing, or gives no reason, a warning.
    module Disables
      WORD = "cybertrain:disable"

      # Reported by apply, after every family has run.
      RULES = [
        Rules::Rule.new("unknown-rule", "error", "a disable comment names a rule there is not", disableable: false),
        Rules::Rule.new("unused-disable", "warning", "a disable comment that hides nothing", disableable: false),
        Rules::Rule.new("disable-without-reason", "warning", "a disable comment without `-- reason`",
                        disableable: false)
      ].freeze

      # One comment: its source, its span, the rules it names, its reason,
      # and the lines it speaks for.
      Comment = Struct.new(:source, :span, :rules, :reason, :lines, :alone, :used)

      # Takes what the comments hide out of findings and adds what is wrong
      # with the comments.
      # @param app [App]
      # @param findings [Array<Finding>]
      # @param ran [Array<String>] the ids of the rules that ran
      # @return [Array(Array<Finding>, Integer)] what is left, and how many
      #   were hidden
      def self.apply(app, findings, ran)
        comments = app.commented_sources.flat_map { |source| read(source) }
        by_file = comments.group_by { |comment| comment.span.file }
        left = findings.reject { |finding| hidden?(finding, by_file[finding.file] || []) }
        [left + problems(comments, ran), findings.size - left.size]
      end

      # The disable comments of one source.
      def self.read(source)
        lines = source.text.lines
        found = source.comments
        # A comment is alone when its line, or lines, hold nothing else.
        alone = found.select do |_, span|
          before = lines[span.from.line - 1][0, span.from.column - 1]
          after = lines[span.to.line - 1].to_s[span.to.column - 1..].to_s
          before.strip.empty? && after.strip.empty?
        end
        ends = alone.to_h { |_, span| [span.from.line, span.to.line] }
        found.filter_map do |text, span|
          next unless text.match?(/\A#{WORD}(\s|\z)/o)

          names, reason = text.delete_prefix(WORD).split(/(?:\A|\s)--(?:\s|\z)/, 2)
          covered = (span.from.line..span.to.line).to_a
          single = alone.any? { |_, other| other.equal?(span) }
          if single
            below = span.to.line + 1
            below = ends[below] + 1 while ends.key?(below)
            covered << below
          end
          Comment.new(source, span, names.to_s.split(/[\s,]+/).reject(&:empty?), reason.to_s.strip, covered, single, [])
        end
      end

      def self.hidden?(finding, comments)
        return false unless Rules.find(finding.rule).disableable

        by = comments.select do |comment|
          comment.rules.include?(finding.rule) &&
            comment.source.anchor_lines(finding.line).intersect?(comment.lines)
        end
        by.each { |comment| comment.used << finding.rule }
        by.any?
      end

      def self.problems(comments, ran)
        out = Findings.new(RULES.map(&:id))
        comments.each do |comment|
          names_problem(comment, out)
          comment.rules.uniq.each { |name| rule_problem(comment, name, ran, out) }
          next unless comment.reason.empty?

          out.add("disable-without-reason", comment.span, "this comment does not say why",
                  fixes: [Fix.hint("end it with `-- ` and the reason")])
        end
        out.list
      end

      def self.names_problem(comment, out)
        return unless comment.rules.empty?

        out.add("unknown-rule", comment.span, "this comment names no rule",
                fixes: [Fix.hint("write #{WORD} RULE -- reason")])
      end

      def self.rule_problem(comment, name, ran, out)
        rule = Rules.find(name)
        if rule.nil?
          close = Check.similar(name, Rules.all.select(&:disableable).map(&:id))
          fixes = close.map { |other| Fix.hint("write #{other}") }
          out.add("unknown-rule", comment.span, "there is no rule #{name}", did_you_mean: close, fixes: fixes)
        elsif !rule.disableable
          out.add("unused-disable", comment.span, "#{name} cannot be disabled", fixes: removal(comment))
        elsif ran.include?(name) && comment.source.valid? && !comment.used.include?(name)
          out.add("unused-disable", comment.span, "#{name} finds nothing here", fixes: removal(comment))
        end
      end

      # Removing the comment, its line with it when it stands alone.
      def self.removal(comment)
        return [Fix.hint("take the name out of the comment")] if comment.rules.uniq.size > 1

        span = comment.span
        if comment.alone
          span = Span.new(span.file, Position.new(span.from.line, 1), Position.new(span.to.line + 1, 1))
        end
        [Fix.replace("remove the comment", span, "")]
      end
    end
  end
end
