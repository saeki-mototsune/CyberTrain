class Comment
  belongs_to :post

  validates :body, presence: true
end
