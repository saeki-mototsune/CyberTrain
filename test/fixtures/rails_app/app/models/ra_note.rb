class RaNote < ApplicationRecord
  validates :title, presence: true

  before_destroy { throw :abort if kept }
end
