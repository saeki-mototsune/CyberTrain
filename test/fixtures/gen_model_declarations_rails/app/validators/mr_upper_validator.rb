class MrUpperValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, "is not in capitals") unless value.to_s == value.to_s.upcase
  end
end
