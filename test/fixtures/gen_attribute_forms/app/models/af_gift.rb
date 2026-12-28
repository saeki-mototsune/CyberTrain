class AfGift < AfItem
  attribute :quantity, default: 2
  attribute :wrapped, :boolean, default: true
  attribute :card, :string, default: -> { greeting }
  normalizes :card, with: ->(card) { card.capitalize }
  attribute :motto, :string
  attribute :verse, :string
  attribute :shout, :string
  alias_attribute :refrain, :verse
  normalizes :motto, with: AfTidy
  normalizes :refrain, with: AfTidy.method(:words)
  normalizes :shout, with: :swapcase.to_proc
  store_accessor :settings, :ribbon
  alias_attribute :label, :slug
  alias_attribute :paper, :wrapped
  attr_readonly :slug, :status

  generates_token_for(:gift) { slug }

  def self.greeting = "to you"
end
