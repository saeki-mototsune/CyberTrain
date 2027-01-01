class FoOrder
  include ActiveModel::Model

  attr_accessor :address, :lines

  def address_attributes=(value)
    @address = FoLate.new(value)
  end

  def lines_attributes=(value)
    @lines = [FoLate.new(value)]
  end

  def gone_attributes=(value)
    @address = value
  end
end
