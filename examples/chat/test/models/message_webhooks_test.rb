require "test_helper"

# Which bots a message goes to (Message#webhook_recipients), as the
# original's: the bots it mentions in the room, every bot in a direct
# room, never its author nor a bot without a webhook.
class MessageWebhooksTest < ActiveSupport::TestCase
  def bot = users(:deploy_bot)

  setup do
    Webhook.create(user_id: bot.id, url: "https://example.com/hook")
    rooms(:general).add_member(bot)
  end

  test "a mention of a bot in the room queues its webhook" do
    message = Message.create(room_id: rooms(:general).id, user_id: users(:one).id, body: "@deploy bot status?")
    message.deliver_webhooks
    assert_enqueued_with "BotWebhookJob", { "bot_id" => bot.id, "message_id" => message.id }
  end

  test "a message without a mention, or a mention outside the room, queues nothing" do
    Message.create(room_id: rooms(:general).id, user_id: users(:one).id, body: "status?").deliver_webhooks
    Message.create(room_id: rooms(:secret).id, user_id: users(:one).id, body: "@Deploy Bot status?").deliver_webhooks
    assert_no_enqueued_jobs "BotWebhookJob"
  end

  test "a bot's own message is not sent back to it" do
    Message.create(room_id: rooms(:general).id, user_id: bot.id, body: "@Deploy Bot hi me").deliver_webhooks
    assert_no_enqueued_jobs "BotWebhookJob"
  end

  test "a bot without a webhook is sent nothing" do
    Webhook.where(user_id: bot.id).delete_all
    Message.create(room_id: rooms(:general).id, user_id: users(:one).id, body: "@Deploy Bot status?").deliver_webhooks
    assert_no_enqueued_jobs "BotWebhookJob"
  end

  test "every message in a direct room with the bot goes to it" do
    room = Room.direct_between([users(:one), bot])
    message = Message.create(room_id: room.id, user_id: users(:one).id, body: "deploy please")
    message.deliver_webhooks
    assert_enqueued_with "BotWebhookJob", { "bot_id" => bot.id, "message_id" => message.id }
  end

  test "a new bot joins the open rooms, so it can be mentioned there" do
    pager = User.create_bot("Pager")
    assert rooms(:general).member?(pager)
    assert_not rooms(:secret).member?(pager)
  end
end
