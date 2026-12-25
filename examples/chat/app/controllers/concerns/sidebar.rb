# The room list beside every page: the signed-in user's rooms and
# direct conversations, unread ones marked. RoomActivityJob keeps an
# open page's list current through the user's own stream
# (Sidebar.stream_name).
module Sidebar
  extend ActiveSupport::Concern

  included do
    before_action :load_sidebar
  end

  # The stream a user's sidebar updates go to. turbo_stream_from signs
  # it, so no one else's page can subscribe to it.
  def self.stream_name(user_id) = "sidebar:#{user_id}"

  private

  def load_sidebar
    @sidebar_rooms = []
    @sidebar_directs = []
    return nil unless authenticated?

    memberships = Membership.visible.where(user_id: @current_user.id).includes(:user, :room).to_a
    @sidebar_rooms = memberships.reject { |m| m.room.direct? }.sort_by { |m| m.room.name.to_s.downcase }
    # Only a direct room is named after its members (RoomsHelper#room_title):
    # an open room's may be everybody, and are not loaded.
    direct_ids = memberships.select { |m| m.room.direct? }.map { |m| m.id }
    directs = Membership.where(id: direct_ids).includes(:user, room: :users).to_a
    @sidebar_directs = directs.sort_by { |m| -m.room.last_message_at.to_i }
    @sidebar_stream = Sidebar.stream_name(@current_user.id)
    nil
  end
end
