class Track
  belongs_to :album, optional: true

  validates :name, presence: true
end
