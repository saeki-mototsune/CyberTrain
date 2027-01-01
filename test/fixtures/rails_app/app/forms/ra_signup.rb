class RaSignup
  include ActiveModel::Model

  attr_accessor :email, :title

  validates :email, format: { with: /@/, message: "%{value} is no address" }

  # The note's own validations answer for a title that is blank.
  def save!
    validate!
    RaNote.create!(title: title)
  end
end
