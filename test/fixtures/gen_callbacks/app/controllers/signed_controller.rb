class SignedController < ApplicationController
  before_action :auth

  private

  def auth
    mark "auth"
    head :forbidden
  end
end
