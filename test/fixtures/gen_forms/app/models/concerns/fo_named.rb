module FoNamed
  extend ActiveSupport::Concern

  included do
    attr_accessor :nick

    validates :nick, presence: true, on: :named
    validate :nick_is_short
  end

  def shout = nick.to_s.upcase

  private

  def nick_is_short
    errors.add(:nick, :too_long, count: 3) if nick.to_s.size > 3
  end
end
