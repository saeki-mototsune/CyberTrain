# Sends a message to a bot's webhook (Webhook#deliver), as the
# original's Bot::WebhookJob. Queued by User#deliver_webhook_later; a
# message or bot deleted meanwhile, or a bot whose webhook was removed,
# sends nothing. Not retried: Webhook#deliver answers every failure
# with a message in the room.
class BotWebhookJob < Cybertrain::Job::Base
  discard_on Cybertrain::RecordNotFound

  def perform(args)
    bot = User.bot.find(Cybertrain::Cast.int(args["bot_id"]))
    message = Message.find(Cybertrain::Cast.int(args["message_id"]))
    bot.deliver_webhook(message)
    nil
  end
end
