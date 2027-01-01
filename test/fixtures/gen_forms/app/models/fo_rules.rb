class FoRules
  include ActiveModel::API

  attr_accessor :name, :email, :password, :age, :plan, :code, :from, :to, :old_code

  validates :name, presence: { message: "is needed" }, length: { in: 2..5 }, allow_blank: true
  validates_length_of :code, is: 3, allow_nil: true
  validates :email, format: { with: /@/, message: ->(rules, data) { "#{data[:value]} of #{rules.name} is no address" } },
                    unless: -> { email.nil? }
  validates :password, confirmation: true
  validates :terms, acceptance: true
  validates :age, numericality: { greater_than: 17, only_integer: true }, if: :adult?
  validates :plan, inclusion: { in: :plans }, allow_nil: true
  validates :label, exclusion: { in: %w[bad] }
  validates_each :old_code do |record, attr, value|
    record.errors.add(attr, "is old") if value == "old"
  end
  with_options on: :go do
    validates :from, presence: true
    validates :to, comparison: { greater_than: :from }, if: :from
  end
  validates :code, fo_odd: { than: "111" }
  validates_with FoPairValidator, of: "pair"
  validate do
    errors.add(:base, "never") if name == "never"
  end

  def label = name == "worst" ? "bad" : "good"

  private

  def adult? = !age.nil?
  def plans = %w[free paid]
end
