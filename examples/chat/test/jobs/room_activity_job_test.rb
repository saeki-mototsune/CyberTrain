require "test_helper"

# RoomActivityJob: a new message marks its room unread for the members
# it concerns, and redraws their sidebar entry over their own stream.
class RoomActivityJobTest < ActiveSupport::TestCase
  test "marks the room unread for the other members and tells their sidebars" do
    message = Message.create(room_id: rooms(:general).id, user_id: users(:one).id, body: "Lunch?")
    payloads = assert_broadcasts(Sidebar.stream_name(users(:two).id), 1) do
      RoomActivityJob.perform_now("message_id" => message.id)
    end
    assert_includes payloads[0], 'target="sidebar_rooms"'
    assert_includes payloads[0], "sidebar__item--unread"
    assert memberships(:two_general).reload.unread?
    assert_not memberships(:one_general).reload.unread?
    assert_no_broadcasts(Sidebar.stream_name(users(:one).id))
  end

  test "a member who wants mentions only is marked for a mention alone" do
    memberships(:two_general).update_columns(involvement: "mentions")
    plain = Message.create(room_id: rooms(:general).id, user_id: users(:one).id, body: "Lunch?")
    RoomActivityJob.perform_now("message_id" => plain.id)
    assert_not memberships(:two_general).reload.unread?

    mention = Message.create(room_id: rooms(:general).id, user_id: users(:one).id, body: "Lunch, @bob?")
    RoomActivityJob.perform_now("message_id" => mention.id)
    assert memberships(:two_general).reload.unread?
  end
end
