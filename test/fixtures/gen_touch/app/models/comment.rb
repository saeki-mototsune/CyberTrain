class Comment
  belongs_to :post, touch: :last_comment_at
end
