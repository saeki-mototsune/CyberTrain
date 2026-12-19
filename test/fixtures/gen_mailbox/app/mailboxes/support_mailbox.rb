class SupportMailbox < ApplicationMailbox
  before_processing :require_known_sender
  after_processing :note_done

  def process
    MAILBOX_LOG << "support #{mail.from.first}: #{mail.subject}"
    raise ArgumentError, "boom" if mail.subject == "explode"
  end

  def require_known_sender
    return unless mail.from.first.to_s.end_with?("@spam.test")

    bounce_with Cybertrain::MailMessage.new(to: mail.from.first.to_s, from: "support@example.com",
                                            subject: "Unknown sender", body: "We could not take your message.")
  end

  def note_done
    MAILBOX_LOG << "support done"
  end
end
