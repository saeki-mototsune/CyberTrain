module Cybertrain
  # A value a numeric attribute was assigned (`"12abc"`) and what it was cast
  # to (12), for the numericality rules (docs/design.md D48;
  # Model#number_input__cast).
  # @api private
  class NumberInput
    # input_scale: a decimal column's, -1 for none.
    attr_reader :input_attr, :input_value, :input_cast, :input_scale

    def initialize(input_attr, input_value, input_cast, input_scale)
      @input_attr = input_attr
      @input_value = input_value
      @input_cast = input_cast
      @input_scale = input_scale
    end

    # Whether the value is none that starts with a number, which Rails counts
    # as a change even where it was cast to what the attribute had (`"x"`
    # over 0).
    def unread?
      case @input_value
      when Integer, Float then false
      else !@input_value.to_s.match?(/\A\s*[+-]?\d/)
      end
    end

    # Every kind of value one may hold (spikes/NOTES.md rule 9).
    KINDS = [NumberInput.new(:base, "", 0, -1), NumberInput.new(:base, 0, 0.0, 2),
             NumberInput.new(:base, 0.0, nil, -1), NumberInput.new(:base, true, 0, -1)].freeze
    # The empty list a record starts with (never written into).
    NONE = KINDS.reject { |x| x.input_attr == :base }
  end
end
