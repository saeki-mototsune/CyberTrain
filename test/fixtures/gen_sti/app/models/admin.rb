class Admin < User
  scope :named, ->(n) { where(name: n) }
  validates :level, numericality: { greater_than: 0 }
  before_save { |a| STI_LOG << "Admin before_save #{a.name}" }

  attr_accessor :badge

  def kind = "admin"
  def can_moderate? = true
end
