require "cybertrain/generator/closure_lift"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/model_callback_scan"

module Cybertrain
  module Gen
    # The closures of a model's declarations as methods (ClosureLift, whose
    # contract this fills in for a model; docs/design.md D267): the callback
    # macros take closures, blocks and callback objects, `validate` closures,
    # and every `if:` and `unless:` one. The application loads the rewritten
    # copy (gen/lifted/models/**, for a concern gen/concerns/**), and
    # ModelScan and ConcernScan read it.
    #
    # A callback's block that does not need the record for `self` is left as
    # it is: `before_save { |post| post.slug = "x" }` gets the record at run
    # time without a method.
    module ModelLift
      AROUND = %w[around_save around_create around_update around_destroy].freeze
      VALIDATIONS = %w[validates validates_associated validates_with validates_each].freeze

      # A name gen gives a method it makes of a closure, which an application
      # may not use (the callback chain treats it as a closure's).
      RESERVED = /(?:before|after|around|validates?|skip|with)_[a-z_]*l\d+(?:_\d+)?__[a-z]/

      def self.lift_rules
        rules = ClosureLift.no_rules
        rules << LiftRule.new(ModelCallbackScan::NAMES - AROUND - [ModelCallbackScan::SKIP],
                              %w[* &self object if unless], :self)
        rules << LiftRule.new(AROUND, %w[* &self object if unless], :around)
        rules << LiftRule.new([ModelCallbackScan::SKIP], %w[if unless], :self)
        rules << LiftRule.new(["validate"], %w[* & if unless], :self)
        rules << LiftRule.new(VALIDATIONS, %w[if unless], :self, "", true)
        rules
      end

      # The file as the application loads it and the scans read it.
      # @param file [String]
      # @param source [String]
      # @return [LiftResult]
      # @raise [ArgumentError] "<file>:<line>: ..." for what cannot be lifted
      def self.lifted(file, source)
        path = ControllerScan.app_path(file)
        key = "#{path}\n#{source}"
        found = @lifts[key]
        return found unless found.nil?

        source.lines.each_with_index do |line, n|
          next unless line.include?("__") && line.match?(RESERVED)

          raise ArgumentError, "#{path}:#{n + 1}: names like before_save_l3__post are gen's, for the methods it makes " \
                               "of blocks; choose another"
        end
        found = ClosureLift.lift(path, source, lift_rules)
        SourceView.of(path, found.lift_text).number_lines(found.line_origins) if found.lift_changed?
        @lifts[key] = found
        found
      end

      # What lifted answered, by the path and the source: the scans of one
      # run read a file several times.
      @lifts = { "" => ClosureLift.unchanged("") }
    end
  end
end
