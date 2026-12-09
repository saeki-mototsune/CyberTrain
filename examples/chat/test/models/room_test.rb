require "test_helper"

class RoomTest < ActiveSupport::TestCase
  test "a room needs a name, unless it is direct" do
    assert_not Room.new(kind: "open", name: " ").save
    assert Room.new(kind: "direct", name: "").save
    assert_not Room.new(kind: "lobby", name: "x").save
  end

  test "a new person joins every open room, a bot does not" do
    user = User.new(name: "Cy", email_address: "cy@example.com")
    user.password = "password123"
    assert user.save
    assert rooms(:general).member?(user)
    assert_not rooms(:secret).member?(user)

    bot = User.create_bot("Builder")
    assert bot.persisted?
    assert bot.bot?
    assert_not rooms(:general).member?(bot)
  end

  test "direct_between finds the room of exactly those people, or makes it" do
    assert_equal rooms(:one_two), Room.direct_between([users(:two), users(:one)])
    assert_no_difference(-> { Room.count }) { Room.direct_between([users(:one), users(:two)]) }
    alone = Room.direct_between([users(:one)])
    assert_not_equal rooms(:one_two), alone
    assert_equal [users(:one).id], Membership.where(room_id: alone.id).pluck_int(:user_id)
  end

  test "set_members keeps the chosen people and the creator" do
    room = rooms(:secret)
    room.set_members(["#{users(:two).id}"], users(:one))
    assert room.member?(users(:two))
    assert room.member?(users(:one))
    room.set_members([], users(:one))
    assert_not room.member?(users(:two))
  end
end
