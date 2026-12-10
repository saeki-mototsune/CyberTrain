require "test_helper"

class MembershipTest < ActiveSupport::TestCase
  test "whether a message concerns a member follows the involvement" do
    membership = memberships(:two_general)
    mention = Message.new(room_id: rooms(:general).id, user_id: users(:one).id, body: "hey @Bob")
    plain = Message.new(room_id: rooms(:general).id, user_id: users(:one).id, body: "hey all")
    own = Message.new(room_id: rooms(:general).id, user_id: users(:two).id, body: "hey @Bob")

    assert membership.notified_by?(plain)
    assert_not membership.notified_by?(own)
    membership.involvement = "mentions"
    assert membership.notified_by?(mention)
    assert_not membership.notified_by?(plain)
    membership.involvement = "nothing"
    assert_not membership.notified_by?(mention)
  end

  test "the involvement is one of four" do
    membership = memberships(:two_general)
    membership.involvement = "loud"
    assert_not membership.save
  end
end
