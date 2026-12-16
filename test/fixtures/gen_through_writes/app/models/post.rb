class Post
  belongs_to :author, optional: true
  has_many :taggings
  has_many :tags, through: :taggings
  has_many :comments, dependent: :destroy
  has_many :notes
  has_one :author_profile, through: :author, source: :profile

  validates :title, presence: true
end
