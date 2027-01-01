# The tests give errors.add a text with `%{value}`, so gen writes its tables.
class FoOddValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, "is #{options[:than]}") if value == options[:than]
  end
end
