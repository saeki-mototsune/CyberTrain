# Declares :auth, which SignedController declares too.
module Signed
  extend ActiveSupport::Concern

  included do
    before_action :auth, unless: -> { params[:signed] == "1" }
    after_action { mark "signed" }
  end
end
