MAILBOX_LOG = Array.new(0) { "" }

class ApplicationMailbox < Cybertrain::Mailbox::Base
  routing /^support@/i => :support
  routing "billing@example.com" => :billing
end
