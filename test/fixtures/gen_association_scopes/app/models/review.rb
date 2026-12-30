class Review < ApplicationRecord
  belongs_to :user, -> { where(active: true) }
  belongs_to :post, -> { where(title: "a") }, optional: true
end
