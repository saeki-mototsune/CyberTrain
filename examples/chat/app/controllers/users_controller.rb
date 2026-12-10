class UsersController < ApplicationController
  def index
    @users = User.people.by_name.to_a
  end

  def show
    @user = User.find(params[:id])
  end
end
