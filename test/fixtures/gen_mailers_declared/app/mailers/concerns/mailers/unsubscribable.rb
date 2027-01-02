# A concern that sets headers once the mail is built.
module Mailers::Unsubscribable
  extend ActiveSupport::Concern

  included do
    after_action :set_unsubscribe_headers
    helper_method :unsubscribe_url
  end

  class_methods do
    def unsubscribable? = true
  end

  private

  def unsubscribe_url(format: "html")
    "https://shop.example/off/#{@token}.#{format}"
  end

  def set_unsubscribe_headers
    headers["List-Unsubscribe"] = "<#{unsubscribe_url}>"
    headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
  end
end
