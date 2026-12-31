# The tests give errors.add a text with `%{value}`, so gen writes its tables.
class VrBigValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, "is not big") if value.nil? || value.to_s.size < 2
  end
end
