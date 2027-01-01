class Rooms::Open < Room
  validates :name, length: { maximum: 10 }

  def kind = "open"
end
