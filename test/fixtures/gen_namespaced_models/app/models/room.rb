class Room < ApplicationRecord
  scope :opens, -> { where(type: "Rooms::Open") }

  def kind = "room"
end
