class RaSignupsController < ApplicationController
  def create
    signup = RaSignup.new(params.require(:ra_signup).permit(:email, :title))
    signup.save!
    render plain: "signed up", status: :created
  rescue ActiveModel::ValidationError => e
    render plain: e.model.errors.full_messages.join(", "), status: :unprocessable_entity
  end
end
