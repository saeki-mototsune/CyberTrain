require "test_helper"

# The bot API, at the original's paths: the bot's key in the path, the
# message as the whole body; JSON out from index.
class Messages::ByBotsControllerTest < ActionDispatch::IntegrationTest
  def key = users(:deploy_bot).bot_key
  def text = { "Content-Type" => "text/plain" }

  test "a bot posts text, and the room sees it" do
    room = rooms(:general)
    payloads = assert_broadcasts(room, 1) do
      post "/rooms/#{room.id}/#{key}/messages", params: "Deployed v1.2", headers: text
    end
    assert_response :created
    message = Message.where(room_id: room.id).order(id: :desc).first
    assert_equal "Deployed v1.2", message.body
    assert_equal users(:deploy_bot).id, message.user_id
    assert_equal room_message_url(room, message), response.header("Location")
    assert_equal "", response.body
    assert_includes payloads[0], "Deploy Bot"
    assert_includes payloads[0], "Deployed v1.2"
    assert room.member?(users(:deploy_bot))
  end

  test "a bot reads the room as JSON" do
    room = rooms(:general)
    post "/rooms/#{room.id}/#{key}/messages", params: "Build green", headers: text
    get "/rooms/#{room.id}/#{key}/messages"
    assert_response :success
    assert_includes response.body, '"body":"Hello everyone"'
    assert_includes response.body, '"body":"Build green"'
    assert_equal "Deploy Bot", response.parsed_body["messages"][-1]["user"]["name"]
  end

  test "a bot edits and deletes its own messages, not others'" do
    room = rooms(:general)
    post "/rooms/#{room.id}/#{key}/messages", params: "v1", headers: text
    mine = Message.where(room_id: room.id).order(id: :desc).first
    put "/rooms/#{room.id}/#{key}/messages/#{mine.id}", params: "v2", headers: text
    assert_response :no_content
    assert_equal "v2", Message.find(mine.id).body
    other = Message.where(room_id: room.id).where.not(user_id: users(:deploy_bot).id).first
    delete "/rooms/#{room.id}/#{key}/messages/#{other.id}"
    assert_response :not_found
    assert Message.where(id: other.id).exists?
    delete "/rooms/#{room.id}/#{key}/messages/#{mine.id}"
    assert_response :no_content
    refute Message.where(id: mine.id).exists?
  end

  test "an empty body is refused" do
    room = rooms(:general)
    before = Message.where(room_id: room.id).count
    assert_broadcasts(room, 0) do
      post "/rooms/#{room.id}/#{key}/messages", params: "  ", headers: text
    end
    assert_response :unprocessable_entity
    assert_equal before, Message.where(room_id: room.id).count
  end

  test "a wrong key, a person's id or a malformed key is refused" do
    room = rooms(:general)
    bot = users(:deploy_bot)
    ["#{bot.id}-wrongtoken12", "#{users(:one).id}-#{bot.bot_token}", bot.bot_token, "-#{bot.bot_token}",
     "#{bot.id}x-#{bot.bot_token}"].each do |bad|
      post "/rooms/#{room.id}/#{bad}/messages", params: "hi", headers: text
      assert_response :not_found
    end
    assert_equal 1, Message.where(room_id: room.id).count
  end

  test "a reset key stops the old one" do
    room = rooms(:general)
    old = key
    users(:deploy_bot).reset_bot_key
    post "/rooms/#{room.id}/#{old}/messages", params: "hi", headers: text
    assert_response :not_found
    post "/rooms/#{room.id}/#{User.find(users(:deploy_bot).id).bot_key}/messages", params: "hi", headers: text
    assert_response :created
  end

  test "a bot does not post into a direct conversation" do
    room = rooms(:one_two)
    before = Message.where(room_id: room.id).count
    post "/rooms/#{room.id}/#{key}/messages", params: "hi", headers: text
    assert_response :not_found
    assert_equal before, Message.where(room_id: room.id).count
    refute room.member?(users(:deploy_bot))
  end

  test "a bot posts into a direct room it is in" do
    room = Room.direct_between([users(:one), users(:deploy_bot)])
    post "/rooms/#{room.id}/#{key}/messages", params: "On it", headers: text
    assert_response :created
    assert_equal "On it", Message.where(room_id: room.id).order(id: :desc).first.body
  end

  test "a bot's message that mentions another bot goes to its webhook" do
    other = User.create_bot("Echo", "https://example.com/echo")
    post "/rooms/#{rooms(:general).id}/#{key}/messages", params: "@Echo hello", headers: text
    assert_response :created
    message = Message.where(room_id: rooms(:general).id).order(id: :desc).first
    assert_enqueued_with "BotWebhookJob", { "bot_id" => other.id, "message_id" => message.id }
  end
end
