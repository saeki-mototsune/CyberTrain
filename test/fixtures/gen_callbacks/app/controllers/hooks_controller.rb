# No forgery check, as in Rails.
class HooksController < ActionController::API
  before_action -> { head :unauthorized unless params[:token] == "t" }

  def create = render(json: { "made" => true })
end
