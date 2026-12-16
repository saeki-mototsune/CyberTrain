# Rails' guide example of an ActiveModel::Validator.
class GoodnessValidator < Cybertrain::RecordValidator
  def validate(record)
    return nil unless options[:fields].any? { |f| record.read_attribute(f) == "Evil" }

    record.errors.add(:base, "This person is evil")
    nil
  end
end
