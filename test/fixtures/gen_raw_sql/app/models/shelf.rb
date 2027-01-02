class Shelf < ApplicationRecord
  has_many :placings
  has_many :books, through: :placings
end
