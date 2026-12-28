class User
  has_many :posts, dependent: :destroy, validate: true, autosave: false
  has_many :edited, class_name: "Post", inverse_of: :editor
  has_many :apart, class_name: "Post", inverse_of: false
  has_many :comments, through: :posts, dependent: nil
  has_one :profile, dependent: :restrict_with_error, required: false
  has_many :pages
  has_many :sites, through: :pages, class_name: "Site"
end
