# One line of a room's conversation. Columns (body), `room`, `user` and
# `boosts` come from gen/models/message.rb.
class Message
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

  # The names of a room's members, longest first, so that "@Ann Lee"
  # is marked whole before "@Ann" could be.
  def self.member_names(room_id)
    ids = Membership.where(room_id: room_id).pluck_int(:user_id)
    User.where(id: ids).pluck_str(:name).sort_by { |n| -n.size }
  end

  # What the bot API answers for a message.
  def api_json
    {
      "id" => id,
      "room_id" => room_id,
      "user" => { "id" => user_id, "name" => user.name.to_s },
      "body" => body.to_s,
      "created_at" => Cybertrain::Cast.iso8601(created_at)
    }
  end
end
