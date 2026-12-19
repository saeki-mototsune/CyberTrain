class BillingMailbox < ApplicationMailbox
  def process
    MAILBOX_LOG << "billing #{mail.text_part.decoded.strip}"
  end
end
