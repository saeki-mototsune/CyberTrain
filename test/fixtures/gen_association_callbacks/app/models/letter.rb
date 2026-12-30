# A letter and its envelope destroy each other.
class Letter < ApplicationRecord
  has_one :envelope, as: :content, dependent: :destroy
  before_destroy { CALLS << "letter before" }
  after_destroy { CALLS << "letter after" }
end
