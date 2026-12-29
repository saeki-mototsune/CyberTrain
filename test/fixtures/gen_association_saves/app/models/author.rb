class Author
  has_one :profile
  has_one :card, dependent: :destroy
  has_many :badges, primary_key: "code", foreign_key: "author_code", inverse_of: :author
  has_many :posts

  validates :name, presence: true
  before_save { |author| SAVES << "author #{author.name}" }
end
