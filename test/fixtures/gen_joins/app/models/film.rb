class Film
  belongs_to :studio, optional: true
  has_many :critiques
  has_many :castings
  has_many :genres, through: :castings
  has_many :posters, as: :showable

  # Scopes that end in select, whose answer is a relation all the same.
  scope :light, -> { select(:id, :title) }
  scope :light_of, ->(year) { where(year: year).select(:title) if year }

  def caption = "#{title} (#{year})"

  def self.titles = select(:title)
end
