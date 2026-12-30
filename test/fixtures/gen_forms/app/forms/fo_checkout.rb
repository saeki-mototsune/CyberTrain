class FoCheckout
  include ActiveModel::Model
  include ActiveModel::Attributes
  include ActiveModel::Validations::Callbacks

  attribute :card, :string
  attribute :tries, :integer, default: 0
  attribute :log, default: -> { [] }

  validates :card, presence: true

  before_validation { |form| form.log << "block" }
  before_validation :strip_card, unless: -> { card.nil? }
  before_validation :stop, on: :stopped
  after_validation { log << "after #{errors.count}" }

  def initialize(...)
    super
    log << "new"
  end

  def card=(value)
    super(value.to_s.upcase)
  end

  def tries = super + 1

  def strip_card
    self.card = card.strip
  end

  def stop
    throw :abort
  end
end
