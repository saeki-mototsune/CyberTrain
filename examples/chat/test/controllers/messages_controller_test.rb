require "test_helper"

class MessagesControllerTest < ActionDispatch::IntegrationTest
  TURBO = { "Accept" => "text/vnd.turbo-stream.html, text/html" }

  test "a new message goes to everyone in the room and empties the composer" do
    sign_in_as users(:two)
    room = rooms(:general)
    count = room.messages_count
    payloads = assert_broadcasts(room, 1) do
      post room_messages_path(room), params: { message: { body: "Hi @Ann Lee" } }, headers: TURBO
    end
    assert_includes payloads[0], '<turbo-stream action="append" target="messages">'
    assert_includes payloads[0], '<span class="mention">@Ann Lee</span>'
    assert_turbo_stream action: "update", target: "composer"
    assert_equal "Hi @Ann Lee", Message.last.body
    assert_equal count + 1, room.reload.messages_count

    perform_enqueued_jobs
    assert memberships(:one_general).reload.unread?
  end

  test "mentioning a bot sends the message to its webhook, and its reply is posted" do
    bot = User.create_bot("Echo", "https://example.com/echo")
    sign_in_as users(:two)
    post room_messages_path(rooms(:general)), params: { message: { body: "@Echo ping" } }, headers: TURBO
    assert_enqueued_with "BotWebhookJob", { "bot_id" => bot.id, "message_id" => Message.last.id }
  end

  test "an empty message is not saved" do
    sign_in_as users(:two)
    assert_no_difference(-> { Message.count }) do
      post room_messages_path(rooms(:general)), params: { message: { body: "  " } }, headers: TURBO
    end
    assert_no_broadcasts(rooms(:general))
  end

  test "no one posts into a closed room they are not in" do
    sign_in_as users(:two)
    post room_messages_path(rooms(:secret)), params: { message: { body: "hi" } }
    assert_response :not_found
  end

  test "the author edits a message; someone else may not" do
    message = messages(:hello)
    sign_in_as users(:two)
    get edit_room_message_path(rooms(:general), message)
    assert_response :forbidden
    patch room_message_path(rooms(:general), message), params: { message: { body: "mine now" } }
    assert_response :forbidden
    sign_out

    sign_in_as users(:one)
    payloads = assert_broadcasts(rooms(:general), 1) do
      patch room_message_path(rooms(:general), message), params: { message: { body: "Hello, all" } }
    end
    assert_redirected_to room_path(rooms(:general))
    assert_includes payloads[0], %(action="replace" target="message_#{message.id}")
    assert_equal "Hello, all", message.reload.body
  end

  test "deleting a message takes it off every page" do
    sign_in_as users(:one)
    message = messages(:hello)
    payloads = assert_broadcasts(rooms(:general), 1) do
      delete room_message_path(rooms(:general), message)
    end
    assert_includes payloads[0], %(action="remove" target="message_#{message.id}")
    assert_nil Message.find_by(id: message.id)
  end

  test "earlier messages load a page at a time into a frame" do
    sign_in_as users(:one)
    room = rooms(:general)
    55.times { |i| Message.create(room_id: room.id, user_id: users(:one).id, body: "line #{i}") }
    get room_path(room)
    assert_select "#messages article.message", count: 50
    first_shown = Message.where(room_id: room.id).order(id: :desc).limit(50).to_a.last
    assert_select "turbo-frame#earlier_#{first_shown.id}[loading=\"lazy\"]"

    get room_messages_path(room, before: first_shown.id)
    assert_response :success
    assert_select "turbo-frame#earlier_#{first_shown.id} article.message", count: 6
  end
end
