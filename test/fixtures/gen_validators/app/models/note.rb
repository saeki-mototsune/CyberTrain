class Note
  belongs_to :person

  validates :body, presence: true
end
