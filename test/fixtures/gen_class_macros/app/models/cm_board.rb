class CmBoard < ApplicationRecord
  has_many :cm_cards

  def open_to?(name, loud: false)
    yield "asked" if block_given?
    loud ? name == owner_name.to_s.upcase : name == owner_name
  end

  def words = name.split(" ")
end
