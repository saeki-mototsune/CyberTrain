class MrPrefixValidator < ActiveModel::Validator
  def validate(record)
    code = record.read_attribute(:code)
    return if code.nil? || code.to_s.start_with?(options[:prefix].to_s)

    record.errors.add(:code, "starts with no #{options[:prefix]}")
  end
end
