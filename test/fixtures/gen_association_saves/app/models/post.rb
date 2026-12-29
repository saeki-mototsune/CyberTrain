class Post
  belongs_to :author, optional: true
  before_save { |post| SAVES << "before post" }
  has_many :comments
  has_many :notes, dependent: :destroy
  has_many :items, dependent: :delete_all
  has_many :good_items, -> { where(kind: "good") }, class_name: "Item"
  has_many :taggings
  has_many :tags, through: :taggings
  has_and_belongs_to_many :labels
  has_many :reviews
  has_many :votes
  accepts_nested_attributes_for :votes
  after_create { |post| SAVES << "after post" }
  after_commit { |post| SAVES << "commit post" }

  validates :title, presence: true

  def votes_attributes=(value)
    SAVES << "votes_attributes="
    super
  end
end
