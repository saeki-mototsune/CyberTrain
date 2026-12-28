class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true

  validates :marker, exclusion: { in: ["bad"] }, on: :marker

  def marker = "good"
end
