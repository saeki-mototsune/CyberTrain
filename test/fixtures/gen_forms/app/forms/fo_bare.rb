class FoBare
  include ActiveModel::Validations

  attr_accessor :x

  validates :x, presence: true
end
