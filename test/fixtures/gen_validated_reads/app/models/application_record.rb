class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true

  attr_accessor :mark

  validates :marker, exclusion: { in: ["bad"] }, on: :marker

  def marker = "good"

  private

  def base_hidden = "base"
end
