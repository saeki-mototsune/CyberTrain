class Comment < ApplicationRecord
  enum :status, { hidden: 0, shown: 1 }

  belongs_to :post, optional: true, counter_cache: true
  belongs_to :user, optional: true
end
