class Cover
  belongs_to :album, optional: true

  validates :art, presence: true
end
