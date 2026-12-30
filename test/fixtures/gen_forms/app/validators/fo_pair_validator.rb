class FoPairValidator < ActiveModel::Validator
  def validate(record)
    record.errors.add(:base, "a #{options[:of]}") if record.name == "a" && record.email == "b"
  end
end
