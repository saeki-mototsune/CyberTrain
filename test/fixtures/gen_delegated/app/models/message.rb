class Message
  has_one :entry, as: :entryable

  def summary = "message #{subject}"
end
