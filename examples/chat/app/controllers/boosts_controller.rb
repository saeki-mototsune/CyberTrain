class BoostsController < ApplicationController
  # POST /messages/:message_id/boosts: adds the boost, or takes it back
  # when this user already gave the same one, then shows the message's
  # boosts afresh on every page of the room.
  def create
    @message = Message.find(params[:message_id])
    find_room(@message.room_id)
    content = params.expect(boost: [:content])["content"].to_s.strip
    if content.empty? || content.size > 16
      head :unprocessable_entity
      return
    end
    existing = @message.boosts.find_by(user: @current_user, content: content)
    if existing.nil?
      @message.boosts.create(user: @current_user, content: content)
    else
      existing.destroy
    end
    RoomActivity.boosted(@message)
    respond_to do |format|
      format.turbo_stream { head :no_content }
      format.html { redirect_to room_path(@message.room_id), status: :see_other }
    end
  end
end
