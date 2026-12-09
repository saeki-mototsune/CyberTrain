require "test_helper"

class RoomsControllerTest < ActionDispatch::IntegrationTest
  test "a visitor is sent to sign in" do
    get room_path(rooms(:general))
    assert_redirected_to "/session/new"
  end

  test "the root opens the last room visited, else the first" do
    sign_in_as users(:one)
    get "/"
    assert_redirected_to room_path(rooms(:general))
    get room_path(rooms(:secret))
    get "/"
    assert_redirected_to room_path(rooms(:secret))
  end

  test "a room shows its messages, the sidebar and the stream" do
    sign_in_as users(:one)
    get room_path(rooms(:general))
    assert_response :success
    assert_select "#messages article.message", count: 1
    assert_select "#sidebar_rooms li", count: 2
    assert_select "#sidebar_directs li a", text: "@ Bob"
    assert_select "turbo-cable-stream-source, turbo-stream-source", count: 2
  end

  test "a closed room is not found by a non-member; an open one lets them in" do
    sign_in_as users(:two)
    get room_path(rooms(:secret))
    assert_response :not_found
    general = Room.create(name: "random", kind: "open")
    get room_path(general)
    assert_response :success
    assert general.member?(users(:two))
  end

  test "opening an unread room marks it read" do
    memberships(:one_general).update_columns(unread_at: Time.current)
    sign_in_as users(:one)
    assert_broadcasts(Sidebar.stream_name(users(:one).id), 1) do
      get room_path(rooms(:general))
    end
    assert_not memberships(:one_general).reload.unread?
  end

  test "an open room takes everyone in; a closed one the people chosen" do
    sign_in_as users(:one)
    post rooms_path, params: { room: { name: "announcements", kind: "open" } }
    open = Room.last
    assert_redirected_to room_path(open)
    assert open.member?(users(:two))

    post rooms_path, params: { room: { name: "plans", kind: "closed", user_ids: [users(:two).id.to_s] } }
    closed = Room.last
    assert_equal "closed", closed.kind
    assert closed.member?(users(:one))
    assert closed.member?(users(:two))
  end

  test "a room without a name is refused" do
    sign_in_as users(:one)
    assert_no_difference(-> { Room.count }) do
      post rooms_path, params: { room: { name: "", kind: "open" } }
    end
    assert_response :unprocessable_entity
  end

  test "only an administrator deletes a room" do
    sign_in_as users(:two)
    delete room_path(rooms(:general))
    assert_response :forbidden
    sign_out
    sign_in_as users(:one)
    general = rooms(:general)
    delete room_path(general)
    assert_redirected_to "/"
    assert_nil Room.find_by(id: general.id)
  end
end
