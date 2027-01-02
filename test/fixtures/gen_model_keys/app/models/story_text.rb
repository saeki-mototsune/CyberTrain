class StoryText < ApplicationRecord
  belongs_to :story, foreign_key: :id
end
