class Country < ApplicationRecord
  self.primary_key = "code"

  has_many :cities, foreign_key: :country_code
end
