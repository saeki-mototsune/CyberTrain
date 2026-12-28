class MbCard < ApplicationRecord
  include MbTraced # ApplicationRecord has it: once, as in Rails
  include MbChecked

  # In the place of ApplicationRecord's.
  scope :newest, -> { order(:title) }

  skip_callback :validation, :before, :tidy, if: -> { note == "raw" }
  before_validation -> { trace "checked" }
  validates :note, length: { maximum: 5 }, allow_nil: true
end
