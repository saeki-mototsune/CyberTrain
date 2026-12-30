class FoOddValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, "is #{options[:than]}") if value == options[:than]
  end
end
