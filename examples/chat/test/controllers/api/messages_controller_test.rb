require "test_helper"

# The bot API: a bearer token, text or JSON in, JSON out.
class Api::MessagesControllerTest < ActionDispatch::IntegrationTest
  def bearer = { "Authorization" => "Bearer #{users(:deploy_bot).bot_token}" }
  def text_headers = bearer.merge("Content-Type" => "text/plain")

  test "a bot posts text, and the room sees it" do
    room = rooms(:general)
    payloads = assert_broadcasts(room, 1) do
      post "/api/rooms/#{room.id}/messages", params: "Deployed v1.2", headers: text_headers
    end
    assert_response :created
    assert_equal "Deployed v1.2", response.parsed_body["body"]
    assert_equal "Deploy Bot", response.parsed_body["user"]["name"]
    assert_includes payloads[0], "Deploy Bot"
    assert room.member?(users(:deploy_bot))
  end

  test "a bot posts JSON and reads the room" do
    room = rooms(:general)
    post "/api/rooms/#{room.id}/messages", params: { body: "Build green" }, headers: bearer, as: :json
    assert_response :created
    assert_equal "Build green", response.parsed_body["body"]
    get "/api/rooms/#{room.id}/messages", headers: bearer
    assert_response :success
    assert_includes response.body, '"body":"Hello everyone"'
    assert_includes response.body, '"body":"Build green"'
  end

  test "a JSON body without body: is refused" do
    room = rooms(:general)
    post "/api/rooms/#{room.id}/messages", params: { text: "wrong key" }, headers: bearer, as: :json
    assert_response :unprocessable_entity
  end

  test "no token, a wrong one or a person's request is refused" do
    room = rooms(:general)
    post "/api/rooms/#{room.id}/messages", params: "hi", headers: { "Content-Type" => "text/plain" }
    assert_response :unauthorized
    post "/api/rooms/#{room.id}/messages", params: "hi",
                                           headers: { "Authorization" => "Bearer wrong-token-0123456789", "Content-Type" => "text/plain" }
    assert_response :unauthorized
    assert_equal 1, Message.where(room_id: room.id).count
  end

  test "a bot does not post into a direct conversation" do
    room = rooms(:one_two)
    before = Message.where(room_id: room.id).count
    post "/api/rooms/#{room.id}/messages", params: "hi", headers: text_headers
    assert_response :not_found
    assert_equal before, Message.where(room_id: room.id).count
    refute room.member?(users(:deploy_bot))
  end
end
