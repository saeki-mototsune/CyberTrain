module MrPriced
  extend ActiveSupport::Concern

  PRICES = 0.5..9.5

  included do
    validates :price, inclusion: { in: -> { price_range } }, allow_nil: true
    validates :price, exclusion: { in: ->(event) { [event.seats, 7.5] }, message: ->(event, data) do
      # The concern's constant, its includer's class method.
      "#{data[:value]} is no price of #{event.title} in #{PRICES}, but one of #{price_name}"
    end }, allow_nil: true
  end

  class_methods do
    def price_range = PRICES

    def price_name = "a list"
  end
end
