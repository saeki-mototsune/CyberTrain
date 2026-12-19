require "test_helper"
require "cybertrain/test/http_receiver"

# Webhook#deliver, as the original's: the message goes to the bot as
# JSON, and what the bot answers is posted to the room as the bot.
class WebhookTest < ActiveSupport::TestCase
  def bot = users(:deploy_bot)
  def room = rooms(:general)

  def hook_for(receiver)
    Webhook.create(user_id: bot.id, url: receiver.url("/hooks/chat?secret=s3"))
    Webhook.find_by(user_id: bot.id)
  end

  def mention
    Message.create(room_id: room.id, user_id: users(:one).id, body: "@Deploy Bot  ship it")
  end

  def last_message = Message.where(room_id: room.id).order(id: :desc).first

  test "the bot is sent who wrote what where, as JSON" do
    receiver = Cybertrain::Test::HttpReceiver.new(status: 200, body: "")
    receiver.start
    message = mention
    hook_for(receiver).deliver(message)
    req = receiver.received_request
    assert_equal "POST", req.http_method
    assert_equal "/hooks/chat?secret=s3", req.http_target
    assert_equal "application/json", req.http_header("Content-Type")
    json = JSON.parse(req.http_body)
    assert_equal users(:one).id, json["user"]["id"]
    assert_equal "Ann Lee", json["user"]["name"]
    assert_equal room.id, json["room"]["id"]
    assert_equal "general", json["room"]["name"]
    assert_equal "/rooms/#{room.id}/#{bot.bot_key}/messages", json["room"]["path"]
    assert_equal message.id, json["message"]["id"]
    assert_equal "ship it", json["message"]["body"]["plain"]
    assert_includes json["message"]["body"]["html"], "ship it"
    assert_equal "/rooms/#{room.id}/messages/#{message.id}", json["message"]["path"]
    assert_equal message.id, last_message.id
  end

  test "a text reply is posted to the room as the bot" do
    receiver = Cybertrain::Test::HttpReceiver.new(status: 200, headers: { "Content-Type" => "text/plain; charset=utf-8" },
                                                  body: "Shipped!\n")
    receiver.start
    payloads = assert_broadcasts(room, 1) { hook_for(receiver).deliver(mention) }
    assert_equal "Shipped!", last_message.body
    assert_equal bot.id, last_message.user_id
    assert_includes payloads[0], "Shipped!"
  end

  test "an html reply is posted as its text" do
    receiver = Cybertrain::Test::HttpReceiver.new(status: 200, headers: { "Content-Type" => "text/html" }, body: "<b>ok</b>")
    receiver.start
    hook_for(receiver).deliver(mention)
    assert_equal "<b>ok</b>", last_message.body
  end

  def assert_reply_posts_nothing(status, type, body)
    receiver = Cybertrain::Test::HttpReceiver.new(status: status, headers: { "Content-Type" => type }, body: body)
    receiver.start
    message = mention
    Webhook.where(user_id: bot.id).delete_all
    hook_for(receiver).deliver(message)
    assert_equal message.id, last_message.id
    receiver.stop
  end

  test "an empty or blank reply, an error and another type post nothing" do
    assert_reply_posts_nothing(200, "text/html; charset=utf-8", "")
    assert_reply_posts_nothing(200, "text/plain", " \r\n")
    assert_reply_posts_nothing(500, "text/html", "<h1>Error</h1>")
    assert_reply_posts_nothing(200, "application/json", "{}")
  end

  test "a bot that cannot be reached is answered for" do
    receiver = Cybertrain::Test::HttpReceiver.new
    receiver.start
    hook = hook_for(receiver)
    receiver.stop
    hook.deliver(mention)
    assert_equal "Failed to respond", last_message.body
    assert_equal bot.id, last_message.user_id
  end

  test "a bot that does not answer in time is answered for" do
    receiver = Cybertrain::Test::HttpReceiver.new(read_timeout: 10.0)
    receiver.respond_with(mode: :silent)
    receiver.start
    hook_for(receiver).deliver(mention)
    assert_equal "Failed to respond within 7 seconds", last_message.body
  end

  test "the URL must be http or https" do
    assert Webhook.new(user_id: bot.id, url: "https://example.com/hook").valid?
    assert_not Webhook.new(user_id: bot.id, url: "ftp://example.com/hook").valid?
    assert_not Webhook.new(user_id: bot.id, url: "").valid?
    assert_not Webhook.url?("https://")
    assert_not Webhook.url?("http:///x")
    assert_not Webhook.url?("https://a b/")
  end
end
