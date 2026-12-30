class FoTypes
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :s, :string
  attribute :i, :integer, default: 3
  attribute :b, :boolean
  attribute :f, :float
  attribute :d, :decimal
  attribute :on, :date
  attribute :at, :datetime
  attribute :raw
  attribute :list, default: -> { [1] }
  attribute :size, :big_integer, default: "7"
end
