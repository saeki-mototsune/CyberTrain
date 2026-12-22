class Comment
  belongs_to :commentable, polymorphic: true
  belongs_to :subject, polymorphic: true, optional: true
end
