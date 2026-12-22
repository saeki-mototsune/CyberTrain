class LedgerEntry
  belongs_to :ledger_account

  validates :fee, comparison: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :fee, uniqueness: { case_sensitive: false }, allow_nil: true

  scope :priced_from, ->(low) { where_between(:amount, low, nil) }

  def net = fee.nil? ? amount : amount - fee
end
