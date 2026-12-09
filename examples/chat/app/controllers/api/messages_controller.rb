module Api
  # The bot API. A bot (Admin::BotsController makes one) sends its token
  # as `Authorization: Bearer <token>`:
  #
  #   curl -H "Authorization: Bearer $TOKEN" http://HOST/api/rooms/1/messages
  #   curl -H "Authorization: Bearer $TOKEN" -d 'Deployed!' http://HOST/api/rooms/1/messages
  #   curl -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  #        -d '{"body":"Deployed!"}' http://HOST/api/rooms/1/messages
  #
  # The path is outside CSRF (config/app.rb's csrf_exempt_prefixes).
  class MessagesController < ApplicationController
    allow_unauthenticated_access
    skip_before_action :load_sidebar
    before_action :authenticate_bot
    before_action :set_room

    # GET: the newest 20 messages, oldest first.
    def index
      messages = @room.messages.order(id: :desc).limit(20).includes(:user).to_a.reverse
      render json: { "messages" => messages.map { |m| m.api_json } }
    end

    # POST: a message from the bot. The body is the request's text, or
    # "body" of a JSON object.
    def create
      message = Message.new(room_id: @room.id, user_id: @bot.id, body: posted_body)
      if message.save
        RoomActivity.posted(message)
        render json: message.api_json, status: :created
      else
        render json: { "errors" => message.errors.full_messages }, status: :unprocessable_entity
      end
    end

    private

    def authenticate_bot
      header = request.header("authorization").to_s
      token = header.start_with?("Bearer ") ? header.byteslice(7, header.bytesize - 7).to_s.strip : ""
      found = User.find_by_bot_token(token)
      if found.nil?
        render json: { "error" => "unauthorized" }, status: :unauthorized
        return nil
      end
      @bot = found
      nil
    end

    # Bots post to any room but direct ones; they join it on the way.
    def set_room
      room = Room.find(params[:room_id])
      raise Cybertrain::RecordNotFound, "room #{room.id}" if room.direct?

      room.add_member(@bot)
      @room = room
      nil
    end

    def posted_body
      text = request.body.to_s
      if request.header("content-type").to_s.start_with?("application/json")
        doc = Cybertrain::Cast.hash(Cybertrain::Cast.parse_json(text))
        return Cybertrain::Cast.str(doc["body"]).strip
      end
      text.strip
    end
  end
end
