# Rules asked of blank values and of numbers as they were assigned.
class MrCount < ApplicationRecord
  attribute :places, :integer

  validates :label, :done, :extras, presence: true, on: :presence
  validates :label, absence: true, on: :absence
  validates :label, comparison: { greater_than: "a" }, on: :comparison
  validates :label, format: { with: /\A[a-z]*\z/ }, on: :format
  validates :label, length: { minimum: 3 }, on: :least
  validates :label, length: { is: 3 }, on: :exactly
  validates :label, length: { in: 2..4 }, on: :between
  validates :label, length: { maximum: 3 }, on: :most
  validates :label, length: { maximum: 3 }, allow_nil: false, on: :most_not_nil
  validates :label, length: { maximum: 3 }, allow_blank: false, on: :most_not_blank
  validates :label, length: { minimum: 3 }, allow_blank: true, on: :least_or_blank
  validates :size, numericality: true, on: :number
  validates :size, numericality: { only_integer: true }, on: :whole
  validates :size, numericality: { greater_than: 9_007_199_254_740_992 }, on: :large
  validates :size, numericality: { in: 1.5..3 }, on: :range
  validates :size, numericality: { odd: true, message: "%{value} is off" }, on: :odd
  validates :ratio, numericality: { only_integer: true }, on: :whole_ratio
  validates :ratio, numericality: { equal_to: 0.3 }, on: :third
  validates_numericality_of :amount, only_integer: true, on: :whole_amount
  validates :amount, numericality: { greater_than: 0 }, on: :paid
  validates :places, numericality: { only_integer: true }, allow_nil: true, on: :places
  validates! :label, length: { minimum: 3 }, if: -> { size == 3 }, on: :strict

  validate on: :added do
    errors.add(:label, :blank)
    errors.add(:label, :too_short, count: 1)
    errors.add(:size, "is odd")
    errors.add(:base, :invalid)
  end
end
