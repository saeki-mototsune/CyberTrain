# Declarations gen writes the methods of.
module MbTyped
  extend ActiveSupport::Concern

  included do
    normalizes :title, with: -> value { value.strip }
    attribute :loud, :boolean, default: false
    store_accessor :settings, :theme
    has_secure_token :key, length: 30
  end
end
