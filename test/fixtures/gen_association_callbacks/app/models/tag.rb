class Tag < ApplicationRecord
  belongs_to :note
  before_destroy { |tag| CALLS << "a tag of #{tag.note&.title}" }
end
