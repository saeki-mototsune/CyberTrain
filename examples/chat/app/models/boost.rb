# A short reaction on a message: an emoji or a word. Columns (content),
# `message` and `user` come from gen/models/boost.rb.
class Boost < ApplicationRecord
  belongs_to :message
  belongs_to :user

  validates :content, presence: true, length: { maximum: 16 }
end
