require "cybertrain/generator/closure_lift"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # The files of app/jobs as the application loads them and JobScan reads
    # them (docs/design.md D291): the closures of the declarations are methods
    # (ClosureLift), and a concern of app/jobs/concerns is a plain module, its
    # `included do` taken away, whose declarations JobScan reads for the
    # classes that include it.
    module JobLift
      CONCERNS = "app/jobs/concerns/"
      CALLBACKS = %w[before_perform after_perform around_perform before_enqueue after_enqueue around_enqueue].freeze
      # The declarations of a job class that gen reads.
      MACROS = (%w[retry_on discard_on rescue_from after_discard limits_concurrency queue_as queue_with_priority] +
                CALLBACKS).freeze
      # `included do`, or the `prepended do` of a concern that is prepended.
      INCLUDED = /\A(\s*)(?:included|prepended) do\s*\z/
      CLASS_METHODS = /\A(\s*)class_methods do\s*\z/
      EXTENDED = /\A\s*extend\s+ActiveSupport::Concern\s*\z/

      def self.lift_rules
        rules = ClosureLift.no_rules
        rules << LiftRule.new(%w[retry_on discard_on], %w[& wait], :pair, "block")
        rules << LiftRule.new(%w[after_discard], %w[* &], :pair)
        rules << LiftRule.new(%w[rescue_from], %w[& with], :argument, "with")
        rules << LiftRule.new(%w[queue_as queue_with_priority], %w[&], :nothing, "block")
        rules << LiftRule.new(%w[limits_concurrency], %w[key], :own)
        rules << LiftRule.new(%w[around_perform around_enqueue], %w[* & if unless], :around)
        rules << LiftRule.new(CALLBACKS - %w[around_perform around_enqueue], %w[* & if unless], :self)
        rules
      end

      # Whether the file is a concern of the jobs.
      def self.concern?(file) = "/#{file}".include?("/#{CONCERNS}")

      # The file with its closures as methods; every refusal of it and every
      # line of the scan names the file's own.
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
        text = lifted(file, source).lift_text
        concern?(file) ? plain_module(file, text) : text
      end

      # A concern's text as a module that needs no ActiveSupport: what stands
      # in its `included do` beside the declarations (`attr_reader :account`)
      # is the module's own, and its `class_methods do` the module
      # ClassMethods, which the generated half of a job extends.
      def self.plain_module(file, text, macros = MACROS)
        view = SourceView.of(file, text)
        out = +""
        closing = Array.new(0) { 0 }
        included = false
        skip = -1
        text.lines.each_with_index do |line, i|
          code = view.codes[i].to_s.rstrip
          if i <= skip
            out << "\n"
            next
          end
          opened = code.match(INCLUDED)
          if code.match?(EXTENDED)
            out << "\n"
          elsif !opened.nil?
            included = true
            closing << opened[1].to_s.size
            out << "\n"
          elsif included && !closing.empty? && SourceText.indent_of(code) == closing.last && code.strip == "end"
            included = false
            closing.pop
            out << "\n"
          elsif included && Unread.macro_at(code.strip, macros) != ""
            skip = view.statement_end(i)
            out << "\n"
          elsif (m = code.match(CLASS_METHODS))
            out << "#{m[1]}module ClassMethods\n"
          else
            out << line
          end
        end
        out
      end

      @lifts = { "" => ClosureLift.unchanged("") }
    end
  end
end
