class Article
  has_many :comments, dependent: :destroy
end
