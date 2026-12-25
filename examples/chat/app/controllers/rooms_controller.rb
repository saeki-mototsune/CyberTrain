class RoomsController < ApplicationController
  PAGE = 50

  before_action :set_room, only: [:show, :edit, :update, :destroy]

  # GET /: the room visited last, else the first one in the sidebar,
  # else an invitation to make one.
  def index
    last = Cybertrain::Cast.int(cookies[:last_room].to_s)
    room = last > 0 ? Room.find_by(id: last) : nil
    room = nil unless !room.nil? && room.member?(@current_user)
    if room.nil? && !@sidebar_rooms.empty?
      room = @sidebar_rooms.first.room
    end
    if room.nil?
      @rooms_count = 0
      return nil
    end

    redirect_to room_path(room), status: :see_other
  end

  # GET /rooms/:id: the last PAGE messages; older ones load into the
  # lazy frame at the top (MessagesController#index).
  def show
    @messages = @room.messages.order(id: :desc).limit(PAGE).includes(:user, boosts: :user).to_a.reverse
    @earlier_id = @messages.size == PAGE ? @messages.first.id : 0
    @message = Message.new
    @membership = Membership.find_by!(room_id: @room.id, user_id: @current_user.id)
    @members = @room.users.by_name.to_a
    @member_names = @members.map { |u| u.name.to_s }.sort_by { |n| -n.size }
    cookies[:last_room] = @room.id.to_s
    if @membership.unread?
      @membership.mark_read
      RoomActivity.refresh_sidebar_item(@membership)
    end
  end

  def new_action
    @room = Room.new(kind: "open")
    @people = User.not_bot.by_name.to_a
  end

  def create
    @room = Room.new(name: room_params["name"].to_s.strip, kind: room_kind)
    if @room.save
      if @room.open?
        @room.add_all_users
      else
        @room.set_members(member_ids, @current_user)
      end
      RoomActivity.refresh_sidebars(@room)
      redirect_to room_path(@room), status: :see_other
    else
      @people = User.not_bot.by_name.to_a
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @people = User.not_bot.by_name.to_a
    @member_ids = Membership.where(room_id: @room.id).pluck_int(:user_id)
  end

  def update
    before_ids = Membership.where(room_id: @room.id).pluck_int(:user_id)
    @room.name = room_params["name"].to_s.strip unless @room.direct?
    if @room.save
      @room.set_members(member_ids, @current_user) if @room.closed?
      RoomActivity.refresh_sidebars(@room)
      RoomActivity.remove_from_sidebars(@room, before_ids)
      redirect_to room_path(@room), status: :see_other
    else
      @people = User.not_bot.by_name.to_a
      @member_ids = before_ids
      render :edit, status: :unprocessable_entity
    end
  end

  # Only an administrator deletes a room (with its messages).
  def destroy
    unless admin?
      render plain: "Forbidden", status: :forbidden
      return
    end
    member_ids = Membership.where(room_id: @room.id).pluck_int(:user_id)
    @room.destroy
    RoomActivity.remove_from_sidebars(@room, member_ids)
    redirect_to root_path, status: :see_other
  end

  private

  def set_room
    @room = find_room(params[:id])
  end

  def room_params
    params.expect(room: [:name, :kind, user_ids: []])
  end

  def room_kind
    room_params["kind"].to_s == "closed" ? "closed" : "open"
  end

  def member_ids
    Cybertrain::Cast.array(room_params["user_ids"]).map { |v| v.to_s }
  end
end
