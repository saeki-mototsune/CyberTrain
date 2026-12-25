module Admin
  # Bots, for administrators: each is a user that posts through the bot
  # API with its key (Messages::ByBotsController) and, with a webhook
  # URL, is sent the messages that mention it (Webhook).
  class BotsController < ApplicationController
    before_action :require_admin

    def index
      @bots = User.bot.by_name.includes(:webhook).to_a
      @bot = User.new
    end

    def create
      attrs = params.expect(user: [:name, :webhook_url])
      @bot = User.create_bot(attrs["name"].to_s, attrs["webhook_url"].to_s)
      if @bot.persisted?
        flash[:notice] = t(".created")
        redirect_to admin_bots_path, status: :see_other
      else
        @bots = User.bot.by_name.includes(:webhook).to_a
        render :index, status: :unprocessable_entity
      end
    end

    def edit
      @bot = User.bot.find(params[:id])
    end

    # A new name or webhook URL; a blank URL removes the webhook.
    def update
      @bot = User.bot.find(params[:id])
      attrs = params.expect(user: [:name, :webhook_url])
      if @bot.update_bot(attrs["name"].to_s, attrs["webhook_url"].to_s)
        flash[:notice] = t(".updated")
        redirect_to admin_bots_path, status: :see_other
      else
        render :edit, status: :unprocessable_entity
      end
    end

    # A new token for the bot, so its old key stops working.
    def reset_key
      User.bot.find(params[:id]).reset_bot_key
      flash[:notice] = t(".reset")
      redirect_to admin_bots_path, status: :see_other
    end

    def destroy
      bot = User.bot.find(params[:id])
      # One transaction: a post the bot makes meanwhile either lands
      # before (and goes with it) or waits and fails, never leaving the
      # bot without its messages.
      User.transaction do |c|
        Message.where(user_id: bot.id).delete_all
        bot.destroy
      end
      flash[:notice] = t(".destroyed")
      redirect_to admin_bots_path, status: :see_other
    end
  end
end
