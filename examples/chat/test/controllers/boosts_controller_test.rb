require "test_helper"

class BoostsControllerTest < ActionDispatch::IntegrationTest
  test "a boost is given, then taken back, and every page sees it" do
    sign_in_as users(:one)
    message = messages(:hello)
    payloads = assert_broadcasts(rooms(:general), 1) do
      post message_boosts_path(message), params: { boost: { content: "👍" } }
    end
    assert_includes payloads[0], %(target="boosts_message_#{message.id}")
    assert_equal 2, message.boosts.count

    post message_boosts_path(message), params: { boost: { content: "👍" } }
    assert_equal 1, message.boosts.count
  end

  test "a boost is short and not empty" do
    sign_in_as users(:one)
    post message_boosts_path(messages(:hello)), params: { boost: { content: "" } }
    assert_response :unprocessable_entity
    post message_boosts_path(messages(:hello)), params: { boost: { content: "x" * 17 } }
    assert_response :unprocessable_entity
  end

  test "no one boosts in a closed room they are not in" do
    sign_in_as users(:two)
    post message_boosts_path(messages(:secret_note)), params: { boost: { content: "👍" } }
    assert_response :not_found
  end
end
