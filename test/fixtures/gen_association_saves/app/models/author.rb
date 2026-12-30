class Author
  has_one :profile
  has_one :card, dependent: :destroy
  has_one :vote
  has_one :opinion, class_name: "Review"
  accepts_nested_attributes_for :opinion
  has_many :badges, primary_key: "code", foreign_key: "author_code", inverse_of: :author
  has_many :posts
  has_many :written, class_name: "Review", foreign_key: :author_id

  validates :name, presence: true
  before_save { |author| SAVES << "author #{author.name}" }
end
