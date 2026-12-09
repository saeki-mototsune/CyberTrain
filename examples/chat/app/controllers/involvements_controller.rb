class InvolvementsController < ApplicationController
  # PATCH /rooms/:room_id/involvement: how much the room's messages
  # involve this user (Membership::INVOLVEMENTS).
  def update
    room = find_room(params[:room_id])
    membership = Membership.find_by!(room_id: room.id, user_id: @current_user.id)
    membership.involvement = params.expect(membership: [:involvement])["involvement"].to_s
    if membership.save
      flash[:notice] = t(".updated")
    else
      flash[:alert] = membership.errors.full_messages.join(", ")
    end
    redirect_to room_path(room), status: :see_other
  end
end
