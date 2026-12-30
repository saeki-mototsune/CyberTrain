class Post
  belongs_to :user, optional: true
  belongs_to :creator, class_name: "User", optional: true, default: -> { user }
  belongs_to :editor, class_name: "User", optional: true, inverse_of: :edited
  has_many :comments, dependent: :restrict_with_error
  has_many :notes, as: :about, foreign_type: :about_kind, foreign_key: :about_key, inverse_of: :about,
                   dependent: :restrict_with_exception
  has_one :badge, as: :owner, dependent: :delete
end
