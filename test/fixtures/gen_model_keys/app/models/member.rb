class Member < ApplicationRecord
  self.primary_key = :member_id

  has_many :badges
end
