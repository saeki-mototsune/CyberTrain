class CmWordValidator < ActiveModel::EachValidator
  mattr_accessor :words, default: %w[no never]

  def validate_each(record, attribute, value)
    record.errors.add(attribute, "is refused") if words.include?(value)
  end
end
