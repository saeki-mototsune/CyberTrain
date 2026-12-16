class Bio
  belongs_to :author

  validates :text, presence: true
end
