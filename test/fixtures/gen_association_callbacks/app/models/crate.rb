class Crate < ApplicationRecord
  has_many :bottles, dependent: :destroy, inverse_of: false
  has_one :lid, dependent: :nullify
  has_one :seal, dependent: :delete
end
