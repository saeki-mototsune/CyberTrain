class Post
  belongs_to :blog, touch: true
  has_many :comments

  validates :title, presence: true

  before_save { |post| TOUCH_LOG << "post before_save" }
  after_touch { |post| TOUCH_LOG << "post #{post.id} touched" }
end
