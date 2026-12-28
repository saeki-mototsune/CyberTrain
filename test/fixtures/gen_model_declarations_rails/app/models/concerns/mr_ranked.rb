module MrRanked
  extend ActiveSupport::Concern

  LEAST = 10

  included do
    scope :ranked, ->(least = LEAST) do
      where("views >= ?", least)
    end
  end
end
