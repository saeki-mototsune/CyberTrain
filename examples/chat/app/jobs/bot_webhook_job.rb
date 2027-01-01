# Sends a message to a bot's webhook (Webhook#deliver), as the
# original's Bot::WebhookJob. Queued by User#deliver_webhook_later; a
# message or bot deleted meanwhile, or a bot whose webhook was removed,
# sends nothing. Not retried: Webhook#deliver answers every failure
# with a message in the room.
class BotWebhookJob < ApplicationJob
  def perform(bot, message)
    bot.deliver_webhook(message)
  end
end
