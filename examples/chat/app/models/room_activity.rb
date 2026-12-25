# What happens around a room when something changes in it: the
# broadcasts that update every open page, and the unread marks.
#
# Pages subscribe to two kinds of stream (rooms/show.html.erb and the
# layout): the room's own (`rooms:<id>`), which carries its messages and
# boosts, and each user's sidebar (Sidebar.stream_name), which carries
# that user's room list. A broadcast is a row in the database, so it
# reaches every server process; RoomActivityJob runs the part that
# touches every member outside the request.
module RoomActivity
  # A new message: shown in the room at once; the members it concerns
  # are marked unread by the job.
  def self.posted(message)
    room = message.room
    Room.where(id: room.id).update_all(last_message_at: Time.current)
    Cybertrain::Stream.broadcast_append_to(room, target: "messages",
                                                 component: MessageComponent.new(message: message))
    RoomActivityJob.perform_later("message_id" => message.id)
    nil
  end

  def self.edited(message)
    Cybertrain::Stream.broadcast_replace_to(message.room, target: message,
                                                          component: MessageComponent.new(message: message))
    nil
  end

  def self.boosted(message)
    Cybertrain::Stream.broadcast_replace_to(message.room, target: "boosts_#{Cybertrain::Html.dom_id(message)}",
                                            partial: "messages/boosts", locals: { message: message })
    nil
  end

  # Marks the room unread for the members a message concerns (the job's
  # perform) and updates their sidebars.
  def self.mark_unread(message)
    now = Time.current
    members_of(message.room).each do |membership|
      next unless membership.notified_by?(message)

      if membership.unread_at.nil?
        membership.update_columns(unread_at: now)
      end
      refresh_sidebar_item(membership)
    end
    nil
  end

  # One member's sidebar entry for the room, drawn afresh (unread or not,
  # renamed); the entry is added when the page does not have it yet.
  def self.refresh_sidebar_item(membership)
    stream = Sidebar.stream_name(membership.user_id)
    list = membership.room.direct? ? "sidebar_directs" : "sidebar_rooms"
    Cybertrain::Stream.broadcast_append_to(stream, target: list,
                                                   partial: "rooms/sidebar_item", locals: { membership: membership })
    nil
  end

  # Every member's sidebar entry for the room (a new room, a rename, new
  # members).
  def self.refresh_sidebars(room)
    members_of(room).each { |m| refresh_sidebar_item(m) }
    nil
  end

  # The room's memberships, with what a sidebar entry shows: of a direct
  # room its members too, which name it.
  def self.members_of(room)
    memberships = Membership.where(room_id: room.id).includes(:user, :room)
    memberships = memberships.includes(room: :users) if room.direct?
    memberships.to_a
  end

  # Takes the room out of the sidebars of these users when they are no
  # longer members (removed from a closed room, or the room deleted).
  def self.remove_from_sidebars(room, user_ids)
    staying = Membership.where(room_id: room.id).pluck_int(:user_id)
    user_ids.each do |user_id|
      next if staying.include?(user_id)

      Cybertrain::Stream.broadcast_remove_to(Sidebar.stream_name(user_id), target: "sidebar_room_#{room.id}")
    end
    nil
  end
end
