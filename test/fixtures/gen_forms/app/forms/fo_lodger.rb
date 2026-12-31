class FoLodger < FoGuest
  include Comparable

  attr_accessor :role

  Cell = Struct.new(:l) do
    def inner=(value)
      self.l = value
    end
  end
end
