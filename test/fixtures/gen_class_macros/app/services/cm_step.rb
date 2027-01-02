class CmStep
  class_attribute :retries, :queue, default: 3
  class_attribute :tags, default: []
  class_attribute :owner

  attr_reader :card

  delegate :title, :title=, to: :card
  delegate :title, to: :@card, prefix: "card"
  delegate :size, :first, :each, to: :tags

  def initialize(card) = @card = card
end

class CmSlowStep < CmStep
  self.retries = 9
  self.tags += %w[slow late]
end

class CmSlowerStep < CmSlowStep
  self.owner = "ann"
end
