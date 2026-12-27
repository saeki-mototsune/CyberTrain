# examples/blog's Article, without its cover.
class Article
  validates :title, presence: true
  validates :title, uniqueness: true
  validates :body, presence: true, length: { minimum: 10 }

  has_many :comments, dependent: :destroy

  scope :recent, -> { order(created_at: :desc) }
end
