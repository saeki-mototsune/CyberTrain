class MbTagged < ApplicationRecord
  self.abstract_class = true

  normalizes :tag, with: ->(value) { value.downcase }
  attribute :weight, :integer, default: 1
  has_secure_token :key, length: 28

  before_save :mark
  scope :tagged, ->(tag) { where(tag: tag) }

  def self.tags = all.to_a.map { |x| x.tag }

  def mark
    self.tag = title.downcase if tag.nil?
  end
end
