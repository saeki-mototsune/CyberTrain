class ApplicationMailer < ActionMailer::Base
  default from: "Shop <shop@example.com>"

  rescue_from(KeyError) { |error| ParcelTrail.note("rescued #{error.message}") }
  after_deliver { ParcelTrail.note("after #{action_name}") }
end
