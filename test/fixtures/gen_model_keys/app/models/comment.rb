class Comment < ApplicationRecord
  belongs_to :post, touch: true
  has_one :reaction, as: :record
end
