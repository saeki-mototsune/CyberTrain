class MbBadge < ApplicationRecord
  include MbFindable
  include MbPlainWords
  include Expiring

  validate :short_enough
  validate :counted

  # In the place of MbPlainWords' and MbFindable's.
  def self.shout(text) = "#{text}?"
  def self.firsts = ["none"]

  class << self
    def build(title)
      new(title: clean(title))
    end

    def two = pair(build("a"), build("b"))

    private

    def pair(one, other) = "#{one.title} #{other.title}"
  end
end
