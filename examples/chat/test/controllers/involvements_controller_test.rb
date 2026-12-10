require "test_helper"

class InvolvementsControllerTest < ActionDispatch::IntegrationTest
  test "a member chooses how much a room involves them" do
    sign_in_as users(:two)
    patch room_involvement_path(rooms(:general)), params: { membership: { involvement: "mentions" } }
    assert_redirected_to room_path(rooms(:general))
    assert_equal "mentions", memberships(:two_general).reload.involvement

    patch room_involvement_path(rooms(:general)), params: { membership: { involvement: "loud" } }
    assert_equal "mentions", memberships(:two_general).reload.involvement
  end

  test "a hidden room leaves the sidebar" do
    sign_in_as users(:two)
    patch room_involvement_path(rooms(:general)), params: { membership: { involvement: "invisible" } }
    get users_path
    assert_select "#sidebar_rooms li", count: 0
  end
end
