module VrStamped
  extend ActiveSupport::Concern

  included do
    attr_accessor :stamp
  end

  def stamped = "stamped #{stamp}"

  private

  def quiet = title.to_s.downcase
end
