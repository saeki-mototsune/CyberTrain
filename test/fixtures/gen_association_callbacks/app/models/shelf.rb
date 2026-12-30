class Shelf < ApplicationRecord
  has_many :books, dependent: :destroy
  has_many :labels
  has_one :label
  after_touch { |shelf| CALLS << "touched #{shelf.name}" }
end
