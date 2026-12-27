module Cybertrain
  # A value a numeric attribute was assigned (`"12abc"`) and what it was cast
  # to (12), for the numericality rules (docs/design.md D188;
  # Model#number_input__cast).
  # @api private
  class NumberInput
    attr_reader :input_attr, :input_value, :input_cast

    def initialize(input_attr, input_value, input_cast)
      @input_attr = input_attr
      @input_value = input_value
      @input_cast = input_cast
    end

    # Every kind of value one may hold (spikes/NOTES.md rule 9).
    KINDS = [NumberInput.new(:base, "", 0), NumberInput.new(:base, 0, 0.0), NumberInput.new(:base, 0.0, nil),
             NumberInput.new(:base, true, 0)].freeze
    # The empty list a record starts with (never written into).
    NONE = KINDS.reject { |x| x.input_attr == :base }
  end
end
