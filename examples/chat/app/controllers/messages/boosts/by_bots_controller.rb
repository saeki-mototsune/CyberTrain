module Messages
  module Boosts
    # Boosts by bots, as the original's Messages::Boosts::ByBotsController:
    # the bot's key in the path, as for its messages
    # (Messages::ByBotsController), and the boost (an emoji or a word, up
    # to 16 characters) as the request's whole body:
    #
    #   curl -d '👀' http://HOST/rooms/1/BOT_KEY/messages/5/boosts
    #
    # create answers 201 with the boost as JSON; destroy takes back one of
    # the bot's own boosts (204). Every page of the room shows the change.
    class ByBotsController < ApplicationController
      allow_unauthenticated_access
      skip_forgery_protection
      skip_before_action :load_sidebar
      before_action :authenticate_bot
      before_action :set_message

      # POST: an empty body, or one over 16 characters, is refused (422).
      def create
        boost = Boost.new(message_id: @message.id, user_id: @bot.id, content: request.body.to_s.strip)
        if boost.save
          RoomActivity.boosted(@message)
          render json: boost_json(boost), status: :created
        else
          head :unprocessable_entity
        end
      end

      # DELETE: only a boost the bot gave; any other is not found.
      def destroy
        boost = Boost.where(message_id: @message.id, user_id: @bot.id).find(params[:id])
        boost.destroy
        RoomActivity.boosted(@message)
        head :no_content
      end

      private

      # An unknown key answers 404, as a page that is not there.
      def authenticate_bot
        @bot = User.authenticate_bot(params[:bot_key])
        head :not_found if @bot.nil?
        nil
      end

      # The message, in a room the bot posts to (any but a direct one it
      # is not in); a message of another room is not found.
      def set_message
        room = Room.find(params[:room_id])
        raise Cybertrain::RecordNotFound, "room #{room.id}" if room.direct? && !room.member?(@bot)

        @message = room.messages.find(params[:message_id])
        nil
      end

      # As the original's: the boost, who gave it and the message's URL.
      def boost_json(boost)
        json = boost.as_json(only: [:id, :content, :created_at])
        json["booster"] = @bot.as_json(only: [:id, :name, :role])
        json["message"] = { "id" => @message.id, "url" => room_message_url(@message.room_id, @message) }
        json
      end
    end
  end
end
