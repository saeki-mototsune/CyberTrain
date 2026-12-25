require "json"
require "cybertrain/check/disables"

module Cybertrain
  module Check
    # What a run answers, for people and as JSON.
    class Report
      # The JSON's shape. A reader may count on every key being there; a
      # change that takes one away, or changes what one means, raises it.
      VERSION = 1

      # A rule that did not run, or not everywhere. expected: off, or not part
      # of this command, which the text output does not mention. lasting: that
      # is how the application is meant to be, and no mistake in it.
      Skip = Struct.new(:rule, :reason, :expected, :lasting)

      attr_reader :findings, :disabled, :unjudged, :skipped

      # @param failure [String, nil] why nothing could be checked
      def initialize(findings: [], disabled: 0, unjudged: 0, skipped: [], strict: false, failure: nil)
        @findings = findings.uniq.sort_by(&:sort_key)
        @disabled = disabled
        @unjudged = unjudged
        @skipped = skipped
        @strict = strict
        @failure = failure
      end

      def errors = @findings.count(&:error?)
      def warnings = @findings.size - errors

      # Whether some rule was stopped by what should not be so: finding
      # nothing is then no answer for it.
      def incomplete? = @skipped.any? { |skip| !skip.expected && !skip.lasting }

      # The exit status: 0, 1 for an error (or, strict, a warning), 2 for no
      # answer.
      def exit_status
        return 2 if @failure

        errors.positive? || (@strict && warnings.positive?) ? 1 : 0
      end

      def to_json(*)
        status = { 0 => incomplete? ? "incomplete" : "passed", 1 => "failed", 2 => "unavailable" }.fetch(exit_status)
        JSON.pretty_generate(
          version: VERSION, status: status, reason: @failure,
          summary: { errors: errors, warnings: warnings, disabled: @disabled, unjudged: @unjudged },
          skipped: @skipped.map { |skip| { rule: skip.rule, reason: skip.reason } },
          findings: @findings.map { |finding| finding_hash(finding) }
        )
      end

      # The text output, "" when there is nothing to say.
      def to_text
        lines = @findings.flat_map { |finding| finding_lines(finding) }
        @skipped.reject(&:expected).group_by(&:reason).each do |reason, skips|
          lines << "not checked: #{skips.map(&:rule).join(", ")}: #{reason}"
        end
        lines << counts unless @findings.empty?
        lines.map { |line| "#{line}\n" }.join
      end

      # "1 error, 2 warnings (1 disabled)".
      def counts
        text = "#{errors} #{errors == 1 ? "error" : "errors"}, #{warnings} #{warnings == 1 ? "warning" : "warnings"}"
        text += " (#{@disabled} disabled)" if @disabled.positive?
        text
      end

      private

      def finding_lines(finding)
        out = ["#{finding.file}:#{finding.line}:#{finding.column}: #{finding.severity}: " \
               "#{finding.message.gsub("\n", "\n    ")} [#{finding.rule}]"]
        if finding.fixes.empty? && finding.did_you_mean.any?
          out << "  did you mean: #{finding.did_you_mean.join(", ")}"
        end
        finding.fixes.each do |fix|
          out << "  fix: #{fix.description}#{" (#{fix.command})" if fix.command}"
        end
        out
      end

      def finding_hash(finding)
        { rule: finding.rule, severity: finding.severity, file: finding.file, line: finding.line,
          column: finding.column, message: finding.message, did_you_mean: finding.did_you_mean,
          fixes: finding.fixes.map(&:to_h), disable: comment_for(finding) }
      end

      # The comment that would switch the finding off, nil where none does.
      def comment_for(finding)
        return nil unless Rules.find(finding.rule).disableable

        text = "#{Disables::WORD} #{finding.rule} -- reason"
        case File.extname(finding.file)
        when ".erb" then "<%# #{text} %>"
        when ".rb", ".rake", ".yml" then "# #{text}"
        end
      end
    end
  end
end
