module Api
  # The bot API. A bot (Admin::BotsController makes one) sends its token
  # as `Authorization: Bearer <token>`:
  #
  #   curl -H "Authorization: Bearer $TOKEN" http://HOST/api/rooms/1/messages
  #   curl -H "Authorization: Bearer $TOKEN" -d 'Deployed!' http://HOST/api/rooms/1/messages
  #   curl -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  #        -d '{"body":"Deployed!"}' http://HOST/api/rooms/1/messages
  #
  # It sends no CSRF token: the token in its header is what authenticates it.
  class MessagesController < ApplicationController
    allow_unauthenticated_access
    skip_forgery_protection
    skip_before_action :load_sidebar
    before_action :authenticate_bot
    before_action :set_room

    # GET: the newest 20 messages, oldest first.
    def index
      messages = @room.messages.order(id: :desc).limit(20).includes(:user).to_a.reverse
      render json: { "messages" => messages.map { |m| message_json(m) } }
    end

    # POST: a message from the bot: `body` of a JSON object or a form
    # (both arrive in params), or else the request's whole text.
    def create
      message = Message.new(room_id: @room.id, user_id: @bot.id, body: posted_body)
      if message.save
        RoomActivity.posted(message)
        render json: message_json(message), status: :created
      else
        render json: { "errors" => message.errors.full_messages }, status: :unprocessable_entity
      end
    end

    private

    # A missing or unknown token answers 401 and stops the chain.
    def authenticate_bot
      authenticate_or_request_with_http_token { |token, _options| @bot = User.find_by_bot_token(token) }
    end

    def message_json(message)
      message.as_json(only: [:id, :room_id, :body, :created_at], include: { user: { only: [:id, :name] } })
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
      return params[:body].to_s.strip if params.key?(:body)
      return "" if request.json?

      request.body.to_s.strip
    end
  end
end
