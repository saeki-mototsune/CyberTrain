require "test_helper"

# Boosts by bots, at the original's paths: the bot's key in the path,
# the boost as the whole body; the boost back as JSON.
class Messages::Boosts::ByBotsControllerTest < ActionDispatch::IntegrationTest
  def key = users(:deploy_bot).bot_key
  def text = { "Content-Type" => "text/plain" }
  def room = rooms(:general)
  def message = messages(:hello)

  test "a bot boosts a message, and the room sees it" do
    payloads = assert_broadcasts(room, 1) do
      post "/rooms/#{room.id}/#{key}/messages/#{message.id}/boosts", params: "👀", headers: text
    end
    assert_response :created
    boost = Boost.where(message_id: message.id, user_id: users(:deploy_bot).id).first
    assert_equal "👀", boost.content
    json = response.parsed_body
    assert_equal boost.id, json["id"]
    assert_equal "👀", json["content"]
    assert_equal users(:deploy_bot).id, json["booster"]["id"]
    assert_equal "Deploy Bot", json["booster"]["name"]
    assert_equal message.id, json["message"]["id"]
    assert_equal room_message_url(room, message), json["message"]["url"]
    assert_includes payloads[0], "👀"
  end

  test "a word is a boost too" do
    post "/rooms/#{room.id}/#{key}/messages/#{message.id}/boosts", params: "Nice!", headers: text
    assert_response :created
    assert Boost.where(message_id: message.id, content: "Nice!").exists?
  end

  test "an empty or too long boost is refused" do
    ["", "   ", "x" * 17].each do |body|
      post "/rooms/#{room.id}/#{key}/messages/#{message.id}/boosts", params: body, headers: text
      assert_response :unprocessable_entity
    end
    assert_equal 1, Boost.where(message_id: message.id).count
  end

  test "a wrong key is refused" do
    bot = users(:deploy_bot)
    ["#{bot.id}-wrongtoken12", "#{users(:one).id}-#{bot.bot_token}", "invalid-bot-key"].each do |bad|
      post "/rooms/#{room.id}/#{bad}/messages/#{message.id}/boosts", params: "👀", headers: text
      assert_response :not_found
    end
    assert_equal 1, Boost.where(message_id: message.id).count
  end

  test "a message of another room, or a direct room the bot is not in, is not found" do
    post "/rooms/#{room.id}/#{key}/messages/#{messages(:secret_note).id}/boosts", params: "👀", headers: text
    assert_response :not_found
    direct = Message.create(room_id: rooms(:one_two).id, user_id: users(:one).id, body: "psst")
    post "/rooms/#{rooms(:one_two).id}/#{key}/messages/#{direct.id}/boosts", params: "👀", headers: text
    assert_response :not_found
    assert_not Boost.where(user_id: users(:deploy_bot).id).exists?
  end

  test "a bot takes back its own boost, not others'" do
    post "/rooms/#{room.id}/#{key}/messages/#{message.id}/boosts", params: "👍", headers: text
    mine = response.parsed_body["id"]
    delete "/rooms/#{room.id}/#{key}/messages/#{message.id}/boosts/#{boosts(:party).id}"
    assert_response :not_found
    assert Boost.where(id: boosts(:party).id).exists?
    assert_broadcasts(room, 1) do
      delete "/rooms/#{room.id}/#{key}/messages/#{message.id}/boosts/#{mine}"
    end
    assert_response :no_content
    assert_not Boost.where(id: mine).exists?
  end
end
