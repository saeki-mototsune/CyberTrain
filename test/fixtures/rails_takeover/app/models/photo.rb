class Photo
  has_many :comments, as: :commentable
  has_many :mentions, class_name: "Comment", as: :subject
end
