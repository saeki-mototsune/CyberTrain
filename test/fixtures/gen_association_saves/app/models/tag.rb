class Tag
  has_many :taggings

  validates :name, presence: true
  before_destroy { |tag| SAVES << "destroy tag #{tag.name}" }
end
