class DirectsController < ApplicationController
  # POST /users/:id/direct: the direct room with that person or bot
  # (created the first time). A bot with a webhook gets every message
  # there (Message#webhook_recipients) and answers through it.
  def create
    other = User.find(params[:id])
    people = [@current_user]
    people << other unless other.id == @current_user.id
    room = Room.direct_between(people)
    RoomActivity.refresh_sidebars(room)
    redirect_to room_path(room), status: :see_other
  end
end
