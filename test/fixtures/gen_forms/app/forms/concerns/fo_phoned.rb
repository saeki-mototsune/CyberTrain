module FoPhoned
  extend ActiveSupport::Concern

  included do
    attr_accessor :phone

    validates :phone, length: { maximum: 5 }, allow_nil: true
  end

  def dial = "tel:#{phone}"
end
