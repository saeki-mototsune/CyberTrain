module Rooms
  class Closed < Room
    scope :named, ->(name) { where(name: name) }

    def kind = "closed"
  end
end
