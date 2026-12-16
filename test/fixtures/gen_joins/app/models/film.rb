class Film
  belongs_to :studio, optional: true
  has_many :critiques
  has_many :castings
  has_many :genres, through: :castings
  has_many :posters, as: :showable
end
