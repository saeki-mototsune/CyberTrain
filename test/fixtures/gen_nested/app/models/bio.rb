class Bio
  belongs_to :author

  validates :text, presence: true
  validates :author, presence: true
end
