# A rule of each kind that refuses what a new record starts with, and
# presence rules that do not.
class Ticket
  STATUSES = ["open", "closed"]

  has_many :taggings, dependent: :destroy
  has_many :tags, through: :taggings
  has_one :receipt
  has_many :parcels, dependent: :destroy
  accepts_nested_attributes_for :receipt, allow_destroy: true

  enum :stage, { triage: "triage", work: "work" }, validate: true
  enum :mood, { calm: "calm", cross: "cross" }, validate: { allow_nil: true }
  enum :source, { web: "web", desk: "desk" }, validate: true
  enum :channel, { mail: 0, phone: 1 }

  attribute :until_on, :date, default: "2030-01-01"

  validates :until_on, comparison: { greater_than: Date.new(2020, 1, 1) }
  validates :status, inclusion: { in: STATUSES }
  validates :code, format: { with: /\A[A-Z]+\z/ }
  validates :note, length: { minimum: 3 }
  validates :channel, presence: true
  validates :level, numericality: { greater_than: 0 }
  validates :priority, :amount, :urgent, :payload, presence: true
  validates :seat, numericality: { only_integer: true }
  validates :rank, inclusion: { in: 1..5 }, allow_nil: true
  validates :opened_on, comparison: { greater_than: Date.new(2000, 1, 1) }
  validates :terms, acceptance: { allow_nil: false }
  validates :code, uniqueness: { scope: :account }
end
