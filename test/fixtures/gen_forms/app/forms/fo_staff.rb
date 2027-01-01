class FoStaff
  include ActiveModel::Model
  include ActiveModel::Attributes
  include FoPhoned

  attr_accessor :role, :note, :rank
  attribute :admin, :boolean
  attribute :age, :integer, default: 3

  validates :note, presence: true, on: :noted

  def list = [1, 2]

  private

  attr_accessor :badge
end
