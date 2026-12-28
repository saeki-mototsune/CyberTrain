class MrNote < MrPost
  SHORT = 3

  scope :short, -> { where("length(title) <= ?", SHORT) }
  scope :famous, ->(least: POPULAR) { short.where("views >= ?", least) }
end
