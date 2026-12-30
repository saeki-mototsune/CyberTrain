class Tag
  belongs_to :origin, class_name: "Post", optional: true
  has_many :taggings

  validates :name, presence: true
  before_save { |tag| throw :abort if tag.name == "stop" }
  before_destroy { |tag| SAVES << "destroy tag #{tag.name}" }
end
