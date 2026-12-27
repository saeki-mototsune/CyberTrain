# One line of a room's conversation. Columns (body), `room`, `user` and
# `boosts` come from gen/models/message.rb.
class Message < ApplicationRecord
  MAX_BODY = 10_000

  belongs_to :room, counter_cache: true
  belongs_to :user
  has_many :boosts, dependent: :delete_all

  validates :body, presence: true, length: { maximum: MAX_BODY }

  scope :chronological, -> { order(id: :asc) }

  # Whether the body mentions the user as @name (case ignored).
  def mentions?(user)
    name = user.name.to_s
    return false if name.empty?

    body.to_s.downcase.include?("@#{name.downcase}")
  end

  # The bots this message is for, as the original's: in a direct room
  # every bot in it, elsewhere the bots in the room it mentions; never
  # its author.
  def webhook_recipients
    ids = Membership.where(room_id: room_id).pluck_int(:user_id)
    bots = User.bot.where(id: ids).includes(:webhook).to_a.reject { |bot| bot.id == user_id }
    return bots if room.direct?

    bots.select { |bot| mentions?(bot) }
  end

  # Sends the message to the webhooks of the bots it is for
  # (webhook_recipients), in the background: MessagesController#create
  # and Messages::ByBotsController#create, so bots talk to bots too. A
  # bot's reply through its webhook is not sent on.
  def deliver_webhooks
    webhook_recipients.each { |bot| bot.deliver_webhook_later(self) }
    nil
  end

  # The names of a room's members, longest first, so that "@Ann Lee"
  # is marked whole before "@Ann" could be.
  def self.member_names(room_id)
    ids = Membership.where(room_id: room_id).pluck_int(:user_id)
    User.where(id: ids).pluck_str(:name).sort_by { |n| -n.size }
  end
end
