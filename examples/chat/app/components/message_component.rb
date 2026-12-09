# One message in a room: rendered into the page, and into the
# broadcasts that add or change it on every open page
# (RoomActivity.posted, .edited), so it uses nothing of the request.
# The edit and delete controls are in every copy and shown only on the
# viewer's own messages by the page's script (markMine in
# app/javascript/application.js); the server checks the author anyway.
class MessageComponent < Cybertrain::Component
  # names: the names of the room's members, for marking @mentions
  # (RoomsController#show passes them once for the whole page); without
  # them the component reads them itself.
  def initialize(message:, names: nil)
    @message = message
    @names = names.nil? ? Message.member_names(message.room_id) : names
  end

  def body_html = MessageFormat.html(@message.body.to_s, @names)

  # The time as the server's zone writes it; the page's script shows
  # it in the viewer's own zone from time_iso.
  def time_text = @message.created_at.strftime("%H:%M")
  def time_iso = Cybertrain::Cast.iso8601(@message.created_at)
  def edited? = @message.updated_at.to_i > @message.created_at.to_i + 1
end
