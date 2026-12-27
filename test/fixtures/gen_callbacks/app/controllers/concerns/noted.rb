# Declares a callback and handlers of its own, with a list of classes.
module Noted
  extend ActiveSupport::Concern

  included do
    before_action { mark "noted" }
    rescue_from KeyError, "ActionController::ParameterMissing" do |error|
      render plain: "noted: #{error.class.name}", status: :bad_request
    end
    skip_forgery_protection if: -> { params[:key] == "noted" }
  end
end
