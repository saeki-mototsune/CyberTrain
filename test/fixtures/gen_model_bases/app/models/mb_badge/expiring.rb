# In the class's own name, the short way.
module MbBadge::Expiring
  extend ActiveSupport::Concern

  EXPIRED = "expired"

  included do
    before_save { self.note = EXPIRED if title? && lapsed? }
    scope :expired, -> { where(note: EXPIRED) }
  end

  class_methods do
    def expired_word = "#{EXPIRED} #{File.basename(__FILE__)}"
    def expired_titles = expired.order(:id).to_a.map { |x| x.title }
  end

  def lapsed? = title == "Old"
end
