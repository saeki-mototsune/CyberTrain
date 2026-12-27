class Event
  belongs_to :venue
  has_many :slots
  has_one :badge
  accepts_nested_attributes_for :slots, allow_destroy: true
  accepts_nested_attributes_for :badge

  enum :state, { draft: "draft", published: "published" }
  attribute :notify, :boolean, default: false

  validates :name, presence: true, length: { maximum: 40 }
  validates :state, presence: true
  validate :doors_open_in_time

  def doors_open_in_time
    errors.add(:doors_at, "is after midnight") if false
  end
end
