module MrLeveled
  extend ActiveSupport::Concern

  LEVELS = %w[low high].freeze

  included do
    enum :level, LEVELS.index_by(&:itself),
         default: :low, scopes: false
  end
end
