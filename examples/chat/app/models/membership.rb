# A user's place in a room: whether the room is unread for them and how
# much its messages involve them. Columns (involvement, unread_at),
# `room` and `user` come from gen/models/membership.rb.
class Membership < ApplicationRecord
  INVOLVEMENTS = ["everything", "mentions", "nothing", "invisible"]

  belongs_to :room
  belongs_to :user

  validates :involvement, inclusion: { in: INVOLVEMENTS }

  scope :visible, -> { where.not(involvement: "invisible") }

  def unread? = !unread_at.nil?

  # Whether a message marks the room unread for this member.
  def notified_by?(message)
    return false if message.user_id == user_id

    case involvement
    when "everything" then true
    when "mentions" then message.mentions?(user)
    else false
    end
  end

  def mark_read
    update_columns(unread_at: nil) unless unread_at.nil?
    nil
  end
end
