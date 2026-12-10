module Admin
  # Bots, for administrators: each is a user that posts through the bot
  # API with its token (Api::MessagesController).
  class BotsController < ApplicationController
    before_action :require_admin

    def index
      @bots = User.bots.by_name.to_a
      @bot = User.new
    end

    def create
      @bot = User.create_bot(params.expect(user: [:name])["name"].to_s)
      if @bot.persisted?
        flash[:notice] = t(".created")
        redirect_to admin_bots_path, status: :see_other
      else
        @bots = User.bots.by_name.to_a
        render :index, status: :unprocessable_entity
      end
    end

    def destroy
      bot = User.bots.find(params[:id])
      Message.where(user_id: bot.id).delete_all
      bot.destroy
      flash[:notice] = t(".destroyed")
      redirect_to admin_bots_path, status: :see_other
    end
  end
end
