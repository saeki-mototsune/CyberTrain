# Rails' guide example of an ActiveModel::EachValidator.
class EmailValidator < Cybertrain::EachValidator
  def validate_each(record, attribute, value)
    return nil if value.to_s.match?(/\A[^@\s]+@[^@\s]+\z/)

    record.errors.add(attribute, options[:message] || "is not an email")
    nil
  end
end
