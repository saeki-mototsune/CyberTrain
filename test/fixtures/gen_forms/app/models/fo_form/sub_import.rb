class FoForm::SubImport < FoForm::Import
  attr_accessor :more

  validates :more, length: { minimum: 3 }
  validate :more_is_no_data, if: :more

  def summary = "#{more}/#{data}"

  private

  def more_is_no_data
    errors.add(:base, :invalid) if more == data
  end
end
