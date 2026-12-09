# Marks a new message's room unread for the members it concerns and
# updates their sidebars (RoomActivity.mark_unread). Queued by
# RoomActivity.posted; run by `./chat worker`, or by the server itself
# unless CYBERTRAIN_WORKER=0. Running it twice marks nothing twice.
class RoomActivityJob < Cybertrain::Job::Base
  discard_on Cybertrain::RecordNotFound
  retry_on StandardError, wait: 10, attempts: 3

  def perform(args)
    message = Message.find(Cybertrain::Cast.int(args["message_id"]))
    RoomActivity.mark_unread(message)
    nil
  end
end
