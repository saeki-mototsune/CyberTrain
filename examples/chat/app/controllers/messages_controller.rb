class MessagesController < ApplicationController
  before_action :set_room
  before_action :set_own_message, only: [:edit, :update, :destroy]
  layout false, only: [:index]

  # GET /rooms/:room_id/messages?before=ID: the page before a message,
  # into the lazy <turbo-frame id="earlier_ID"> at the top of the room.
  def index
    @before = Cybertrain::Cast.int(params[:before].to_s)
    @messages = @room.messages.where("id < ?", @before).order(id: :desc).limit(RoomsController::PAGE)
                     .includes(:user, boosts: :user).to_a.reverse
    @earlier_id = @messages.size == RoomsController::PAGE ? @messages.first.id : 0
    @member_names = Message.member_names(@room.id)
  end

  # POST /rooms/:room_id/messages: everyone in the room gets the message
  # through the room's stream, the poster too; the form is emptied by
  # create.turbo_stream.erb. The bots it mentions (every bot, in a
  # direct room) get it through their webhooks.
  def create
    @message = Message.new(room_id: @room.id, user_id: @current_user.id, body: params.expect(message: [:body])["body"].to_s.strip)
    if @message.save
      RoomActivity.posted(@message)
      @message.deliver_webhooks
    end
    @new_message = Message.new
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to room_path(@room), status: :see_other }
    end
  end

  def edit
  end

  def update
    @message.body = params.expect(message: [:body])["body"].to_s.strip
    if @message.save
      RoomActivity.edited(@message)
      redirect_to room_path(@room), status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    target = Cybertrain::Html.dom_id(@message)
    @message.destroy
    Cybertrain::Stream.broadcast_remove_to(@room, target: target)
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.remove(target) }
      format.html { redirect_to room_path(@room), status: :see_other }
    end
  end

  private

  def set_room
    @room = find_room(params[:room_id])
  end

  # The author edits and deletes a message; an administrator deletes too.
  def set_own_message
    @message = @room.messages.find(params[:id])
    return nil if @message.user_id == @current_user.id || admin?

    render plain: "Forbidden", status: :forbidden
    nil
  end
end
