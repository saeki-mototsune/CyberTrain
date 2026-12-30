class Comment
  belongs_to :post, optional: true

  validates :body, presence: true
  before_save { |comment| SAVES << "comment #{comment.body}" }
  before_destroy { |comment| SAVES << "destroy #{comment.body}" }
  after_commit { |comment| SAVES << "commit #{comment.body}" }
end
