class Card
  belongs_to :author

  before_destroy { |card| SAVES << "destroy card #{card.num}" }
end
