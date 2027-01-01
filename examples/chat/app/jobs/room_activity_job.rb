# Marks a new message's room unread for the members it concerns and
# updates their sidebars (RoomActivity.mark_unread). Queued by
# RoomActivity.posted; run by `./chat worker`, or by the server itself
# unless CYBERTRAIN_WORKER=0. Running it twice marks nothing twice.
class RoomActivityJob < ApplicationJob
  retry_on StandardError, wait: 10, attempts: 3
  discard_on ActiveJob::DeserializationError

  def perform(message)
    RoomActivity.mark_unread(message)
  end
end
