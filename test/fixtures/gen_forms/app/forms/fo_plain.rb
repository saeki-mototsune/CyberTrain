class FoPlain
  include ActiveModel::Validations

  attr_accessor :x
  attr_reader :id

  validates :x, presence: true

  def initialize(x = nil, id: nil)
    @x = x
    @id = id
  end
end
