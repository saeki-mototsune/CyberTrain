class Author
  has_one :bio
  accepts_nested_attributes_for :bio, update_only: true
end
