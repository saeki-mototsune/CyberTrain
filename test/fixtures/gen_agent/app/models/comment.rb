class Comment
  belongs_to :article

  validates :commenter, :body, presence: true
end
