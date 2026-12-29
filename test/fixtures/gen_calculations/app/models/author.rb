class Author
  has_many :books
  has_many :marks, as: :markable
end
