# A room people talk in. Columns (name, kind, messages_count,
# last_message_at), `memberships` and `messages` (from their foreign
# keys) come from gen/models/room.rb.
#
# kind is "open" (every user, bots included, is a member, and new users join it),
# "closed" (the members its creator picked) or "direct" (a conversation
# between two or more people, named after them: see RoomsHelper#room_title).
class Room < ApplicationRecord
  KINDS = ["open", "closed", "direct"]

  has_many :memberships, dependent: :delete_all
  has_many :messages, dependent: :delete_all
  has_many :users, through: :memberships

  validates :kind, inclusion: { in: KINDS }
  validate :name_unless_direct

  scope :ordered, -> { order(name: :asc) }

  def open? = kind == "open"
  def closed? = kind == "closed"
  def direct? = kind == "direct"

  def name_unless_direct
    errors.add(:name, I18n.error_message("room", :name, :blank)) if !direct? && name.to_s.strip.empty?
  end

  # Makes every user a member (an open room), bots too (so they can be
  # mentioned there), skipping those who are.
  def add_all_users
    User.all.to_a.each { |user| add_member(user) }
    nil
  end

  # The membership of user in this room, created when there is none.
  def add_member(user)
    memberships.find_or_create_by(user: user)
  end

  # Keeps exactly these users (by id) as members; the creator is always kept.
  def set_members(user_ids, creator)
    keep = user_ids.map { |s| Cybertrain::Cast.int(s) }
    keep << creator.id
    memberships.each do |m|
      m.destroy unless keep.include?(m.user_id)
    end
    User.where(id: keep).to_a.each { |user| add_member(user) }
    nil
  end

  def member?(user)
    memberships.exists?(user: user)
  end

  # The direct room between exactly these users, created when there is none.
  def self.direct_between(users)
    ids = users.map { |u| u.id }.uniq.sort
    Room.where(kind: "direct").includes(:memberships).to_a.each do |room|
      member_ids = room.memberships.to_a.map { |m| m.user_id }.sort
      return room if member_ids == ids
    end
    Room.create(kind: "direct", name: "", users: users.uniq)
  end
end
