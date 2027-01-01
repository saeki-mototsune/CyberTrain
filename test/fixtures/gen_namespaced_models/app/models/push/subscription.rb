class Push::Subscription < ApplicationRecord
  belongs_to :account

  validates :endpoint, presence: true, uniqueness: { scope: :account_id }
end
