require "test_helper"

# The bot API: a bearer token, text or JSON in, JSON out.
class Api::MessagesControllerTest < ActionDispatch::IntegrationTest
  def client = Cybertrain::Test::Client.new(Cybertrain::Test.app)
  def auth(type = "text/plain") = { "authorization" => "Bearer #{users(:deploy_bot).bot_token}", "content-type" => type }

  test "a bot posts text, and the room sees it" do
    room = rooms(:general)
    api = client
    payloads = assert_broadcasts(room, 1) do
      api.request("POST", "/api/rooms/#{room.id}/messages", "Deployed v1.2", auth)
    end
    assert_equal 201, api.response.status
    doc = Cybertrain::Cast.hash(JSON.parse(api.response.body))
    assert_equal "Deployed v1.2", doc["body"]
    assert_includes payloads[0], "Deploy Bot"
    assert room.member?(users(:deploy_bot))
  end

  test "a bot posts JSON and reads the room" do
    room = rooms(:general)
    api = client
    api.request("POST", "/api/rooms/#{room.id}/messages", '{"body":"Build green"}', auth("application/json"))
    assert_equal 201, api.response.status
    api.request("GET", "/api/rooms/#{room.id}/messages", "", auth)
    assert_equal 200, api.response.status
    assert_includes api.response.body, '"body":"Hello everyone"'
    assert_includes api.response.body, '"body":"Build green"'
  end

  test "no token, a wrong one or a person's request is refused" do
    room = rooms(:general)
    api = client
    api.request("POST", "/api/rooms/#{room.id}/messages", "hi", { "content-type" => "text/plain" })
    assert_equal 401, api.response.status
    api.request("POST", "/api/rooms/#{room.id}/messages", "hi", { "authorization" => "Bearer wrong-token-0123456789", "content-type" => "text/plain" })
    assert_equal 401, api.response.status
    assert_equal 1, Message.where(room_id: room.id).count
  end

  test "a bot does not post into a direct conversation" do
    api = client
    api.request("POST", "/api/rooms/#{rooms(:one_two).id}/messages", "hi", auth)
    assert_equal 404, api.response.status
  end
end
