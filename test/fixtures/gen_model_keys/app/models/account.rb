class Account < ApplicationRecord
  self.implicit_order_column = "created_at"

  has_many :posts, dependent: :destroy
  has_many :comments, through: :posts
  has_secure_password validations: false
  generates_token_for :invite, expires_in: 3600

  validates :name, presence: true, uniqueness: true
end
