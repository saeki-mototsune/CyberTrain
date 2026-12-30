class Mark < ApplicationRecord
  belongs_to :note
  before_destroy { |mark| CALLS << "a mark of #{mark.note&.title}" }
  before_destroy { |mark| throw :abort if mark.note&.title == "kept" }
end
