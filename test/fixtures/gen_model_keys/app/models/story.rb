class Story < ApplicationRecord
  has_one :story_text, foreign_key: :id, dependent: :delete
end
