class DirectsController < ApplicationController
  # POST /users/:id/direct: the direct room with that person (created
  # the first time).
  def create
    other = User.not_bot.find(params[:id])
    people = [@current_user]
    people << other unless other.id == @current_user.id
    room = Room.direct_between(people)
    RoomActivity.refresh_sidebars(room)
    redirect_to room_path(room), status: :see_other
  end
end
