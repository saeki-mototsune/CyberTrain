class MrEvent < ApplicationRecord
  include MrPriced

  KINDS = %w[talk party]
  FIRST_DAY = Date.new(2026, 1, 1)

  enum :state, { draft: "draft", ready: "ready" }

  validates_presence_of :title, message: "is needed", except_on: [:import]
  validates_length_of :title, :code, maximum: :title_limit, allow_nil: true, too_long: "is over %{count}"
  validates_size_of :code, minimum: 2, on: %i[publish archive],
                           if: -> { code && seats != 13 }
  validates :kind, inclusion: { in: ->(event) { event.kinds } }, allow_nil: true, if: [:titled?, -> { seats != 13 }]
  validates :seats, numericality: {
    only_integer: true,
    less_than_or_equal_to: ->(event) { event.room },
    message: lambda do |event, data|
      next "are too many" if data[:value] == 1000

      "#{data[:attribute]}: #{data[:value]} of #{event.title} is over #{data[:count]}"
    end
  }, allow_nil: true
  validates :floor, numericality: { in: 0..9, even: true }, allow_nil: true
  validates :starts_on, inclusion: { in: -> { first_day.. }, message: :blank }, allow_nil: true
  validates :starts_on, exclusion: Date.new(2026, 5, 1)..Date.new(2026, 5, 5)
  validates :ends_on, comparison: { greater_than: :starts_on, less_than: ->(event) { event.last_day } }, allow_nil: true
  validates :open, inclusion: [true, false], on: :publish
  validates :code, format: { with: ->(event) { event.kind == "party" ? /\AP/ : /\A[^P]/ } }, allow_nil: true
  validates :code, mr_upper: true, allow_nil: true
  validates_uniqueness_of :floor, scope: %i[seats starts_on], on: :archive, allow_nil: true
  validates_with MrPrefixValidator, prefix: "X", on: :archive

  validates_each :code, :kind, allow_nil: true do |record, attr, value|
    next if record.seats == 13

    record.errors.add(attr, "shouts of #{record.title}") if value == shout(value) && attr != :code
  end

  validate on: [:create, :publish] do
    errors.add(:base, "#{validation_context} without a title") if title.nil?
  end
  validate { |event| event.errors.add(:base, "is bad") if event.title == "bad" }
  validate :open_day, on: :publish, if: %i[titled? open]

  before_validation(on: :publish) { self.kind ||= "talk" }

  def self.first_day = FIRST_DAY

  def self.shout(text) = text.upcase

  def self.human_name = "Event"

  def kinds = seats == 1 ? ["talk"] : KINDS

  def room = kind == "party" ? 100 : 10

  def last_day = Date.new(2027, 1, 1)

  private

  def title_limit = seats == 13 ? 3 : 8

  def titled? = !title.nil?

  def open_day
    errors.add(:starts_on, "is missing") if starts_on.nil?
  end
end
