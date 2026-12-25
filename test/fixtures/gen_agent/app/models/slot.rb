class Slot
  belongs_to :event

  validates :title, presence: true
  validates :minutes, numericality: { greater_than: 0 }, allow_nil: true
end
