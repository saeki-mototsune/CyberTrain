class Note
  belongs_to :account
  validates :body, presence: true
end
