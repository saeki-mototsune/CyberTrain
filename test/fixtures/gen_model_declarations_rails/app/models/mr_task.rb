# The enums Rails applications write.
class MrTask < ApplicationRecord
  include MrLeveled

  SIZES = { small: 1, large: 1_000 }.freeze
  ANDROID = "Android".freeze
  KINDS = [
    :note, # the usual one
    :"to do",
  ].freeze

  enum :state, %w[ open shut ].index_by(&:itself), default: :open, prefix: :is
  enum :size, SIZES, suffix: true
  enum :device, { android: ANDROID, ios: MrDevice::IOS }, instance_methods: false
  enum :kind, KINDS + %i[draft], validate: { allow_nil: true }, prefix: true
  enum :rank, first_class: 1, second_class: 2
  enum(:mood, {
    good: 0,
    "so so" => 1,
  }, default: 1)
end
