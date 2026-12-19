module Messages
  # The bot API, as the original's Messages::ByBotsController: a bot
  # (Admin::BotsController makes one) puts its key, "<id>-<token>", in
  # the path, and sends the message as the request's whole body:
  #
  #   curl -d 'Deployed!' http://HOST/rooms/1/BOT_KEY/messages
  #
  # It sends no CSRF token: the key in its path is what authenticates
  # it. index answers the newest messages as JSON; create answers 201
  # with the message's Location; update and destroy work on the bot's
  # own messages (204). Boosts by bots are Messages::Boosts::ByBotsController.
  class ByBotsController < ApplicationController
    allow_unauthenticated_access
    skip_forgery_protection
    skip_before_action :load_sidebar
    before_action :authenticate_bot
    before_action :set_room
    before_action :set_own_message, only: [:update, :destroy]

    # GET: the newest 20 messages, oldest first.
    def index
      messages = @room.messages.order(id: :desc).limit(20).includes(:user).to_a.reverse
      render json: { "messages" => messages.map { |m| message_json(m) } }
    end

    # POST: the body is the message; an empty one is refused (422).
    def create
      message = Message.new(room_id: @room.id, user_id: @bot.id, body: request.body.to_s.strip)
      if message.save
        RoomActivity.posted(message)
        message.deliver_webhooks
        head :created, location: room_message_url(@room, message)
      else
        head :unprocessable_entity
      end
    end

    # PATCH/PUT: the body is the new text.
    def update
      @message.body = request.body.to_s.strip
      if @message.save
        RoomActivity.edited(@message)
        head :no_content
      else
        head :unprocessable_entity
      end
    end

    def destroy
      target = Cybertrain::Html.dom_id(@message)
      @message.destroy
      Cybertrain::Stream.broadcast_remove_to(@room, target: target)
      head :no_content
    end

    private

    # An unknown key answers 404, as a page that is not there.
    def authenticate_bot
      @bot = User.authenticate_bot(params[:bot_key])
      head :not_found if @bot.nil?
      nil
    end

    def message_json(message)
      message.as_json(only: [:id, :room_id, :body, :created_at], include: { user: { only: [:id, :name] } })
    end

    # Bots post to any room but a direct one they are not in; they join
    # it on the way.
    def set_room
      room = Room.find(params[:room_id])
      raise Cybertrain::RecordNotFound, "room #{room.id}" if room.direct? && !room.member?(@bot)

      room.add_member(@bot)
      @room = room
      nil
    end

    def set_own_message
      @message = @room.messages.where(user_id: @bot.id).find(params[:id])
      nil
    end
  end
end
