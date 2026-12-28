class MrParty < MrEvent
  SIZES = [2, 4, nil].freeze

  validates_presence_of :code, if: -> { seats == 4 }
  validates :floor, inclusion: { in: ->(party) { party.class::SIZES }, message: ->(party, _data) { "is odd for #{party.title}" } }
  validates :kind, mr_upper: true, unless: :titled?
  validates_each(:title) { |party, _, title| party.errors.add(:title, "is no party") if title == "work" }
  validate :guests

  def guests
    errors.add(:seats, "are for nobody") if seats == 0
  end
end
