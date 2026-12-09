require "test_helper"

class DirectsControllerTest < ActionDispatch::IntegrationTest
  test "the direct room with someone is found, or made once" do
    sign_in_as users(:one)
    post user_direct_path(users(:two))
    assert_redirected_to room_path(rooms(:one_two))

    other = User.new(name: "Cy", email_address: "cy@example.com")
    other.password = "password123"
    other.save
    assert_difference(-> { Room.count }, 1) { post user_direct_path(other) }
    assert_no_difference(-> { Room.count }) { post user_direct_path(other) }
    get room_path(Room.last)
    assert_select ".room__header h1", text: "@ Cy"
  end
end
