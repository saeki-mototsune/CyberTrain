# cybertrain/active_model: the bases of an application's validators by Rails'
# names (docs/design.md D267). gen/app.rb requires it when a file of
# app/validators or app/models names one.
require "cybertrain/validator"

# Rails' namespace of the validations, as far as CyberTrain has it.
# @api public
module ActiveModel
  # {Cybertrain::RecordValidator} by Rails' name:
  # `class GoodnessValidator < ActiveModel::Validator`.
  # @api public
  class Validator < Cybertrain::RecordValidator
  end

  # {Cybertrain::EachValidator} by Rails' name:
  # `class EmailValidator < ActiveModel::EachValidator`.
  # @api public
  class EachValidator < Cybertrain::EachValidator
  end
end
