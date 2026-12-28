module VrNoted
  extend ActiveSupport::Concern

  included do
    attr_accessor :note

    validates :note, length: { maximum: 3 }, on: :note
    validates :shout, inclusion: { in: %w[A B] }, on: :shout
  end

  def shout = title.to_s.upcase
end
