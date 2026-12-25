class ProfilesController < ApplicationController
  def show
    head 200
  end

  def update
    @seen = params.permit(:nickname)
    head 200
  end
end
