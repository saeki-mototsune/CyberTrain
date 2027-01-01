require "cybertrain/generator/closure_lift"
require "cybertrain/generator/job_lift"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # The files of app/mailers as the application loads them and MailerScan
    # reads them (docs/design.md D292): the closures of the declarations are
    # methods (ClosureLift), a concern of app/mailers/concerns is a plain
    # module (JobLift.plain_module), and the lines that only gen reads and
    # that name what there is not at run time (`Rails.root`, Rails' url
    # helpers, which every mailer has) are gone.
    module MailerLift
      CONCERNS = "app/mailers/concerns/"
      CALLBACKS = %w[before_action after_action around_action].freeze
      DELIVERIES = %w[before_deliver after_deliver around_deliver].freeze
      SKIPS = %w[skip_before_action skip_after_action skip_around_action].freeze
      VIEW_PATHS = %w[append_view_path prepend_view_path].freeze
      # The declarations of a mailer class that gen reads.
      MACROS = (%w[default layout rescue_from helper helper_method] + CALLBACKS + DELIVERIES + SKIPS +
                VIEW_PATHS).freeze
      URL_HELPERS = /\A(?:include|helper)[\s(]+Rails\.application\.(?:routes\.url_helpers|helpers)\b/

      def self.lift_rules
        rules = ClosureLift.no_rules
        rules << LiftRule.new(%w[before_action after_action before_deliver after_deliver], %w[* & if unless], :self)
        rules << LiftRule.new(%w[around_action around_deliver], %w[* & if unless], :around)
        rules << LiftRule.new(SKIPS, %w[if unless], :self)
        rules << LiftRule.new(%w[rescue_from], %w[& with], :argument, "with")
        rules << LiftRule.new(%w[default], %w[**], :self)
        rules << LiftRule.new(%w[layout], %w[*], :self)
        rules
      end

      # Whether the file is a concern of the mailers.
      def self.concern?(file) = "/#{file}".include?("/#{CONCERNS}")

      # As JobLift.lifted.
      # @return [LiftResult]
      # @raise [ArgumentError] "<file>:<line>: ..." for what cannot be lifted
      def self.lifted(file, source)
        key = "#{file}\n#{source}"
        found = @lifts[key]
        return found unless found.nil?

        found = ClosureLift.lift(file, source, lift_rules)
        SourceView.of(file, found.lift_text).number_lines(found.line_origins) if found.lift_changed?
        @lifts[key] = found
        found
      end

      # What the application loads for the file.
      def self.loaded(file, source)
        text = without_paths(file, lifted(file, source).lift_text)
        concern?(file) ? JobLift.plain_module(file, text, MACROS) : text
      end

      # The text with an empty line for every line of a view path and of
      # Rails' url helpers.
      def self.without_paths(file, text)
        return text unless text.include?("_view_path") || text.include?("Rails.application")

        view = SourceView.of(file, text)
        out = +""
        skip = -1
        text.lines.each_with_index do |line, i|
          code = view.codes[i].to_s.strip
          skip = view.statement_end(i) if Unread.macro_at(code, VIEW_PATHS) != "" || code.match?(URL_HELPERS)
          out << (i <= skip ? "\n" : line)
        end
        out
      end

      @lifts = { "" => ClosureLift.unchanged("") }
    end
  end
end
