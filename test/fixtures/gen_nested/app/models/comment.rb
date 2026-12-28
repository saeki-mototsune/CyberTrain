NESTED_LOG = Array.new(0) { "" }

class Comment
  belongs_to :post

  validates :post, presence: true
  validates :body, presence: true
  validates :body, exclusion: { in: ["title"] }, if: :same_as_title?

  before_validation { NESTED_LOG << "checked #{body}" }
  after_create :retitle

  def same_as_title? = !post.nil? && post&.title.to_s == "title"

  # Saves the parent, whose save is still going on.
  def retitle
    parent = post
    parent.update!(title: "retitled") if body == "retitle" && !parent.nil?
  end
end
