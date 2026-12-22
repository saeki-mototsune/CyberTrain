class Post
  belongs_to :shop
  has_many :comments, as: :commentable
end
