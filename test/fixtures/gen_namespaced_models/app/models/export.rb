class Export < ApplicationRecord
  belongs_to :account, optional: true
end
