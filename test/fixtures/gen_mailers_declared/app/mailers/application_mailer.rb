# The base: Rails' name, defaults of every kind, view paths.
class ApplicationMailer < ActionMailer::Base
  default from: "Shop <shop@example.com>",
          reply_to: %w[help@example.com desk@example.com],
          "X-Shop" => "main"
  layout "mailer"
  append_view_path Rails.root.join("app/views/mailers")
  helper :application
  helper Rails.application.routes.url_helpers

  rescue_from ArgumentError, with: :note_failure
  before_action :note_start

  private

  def note_start
    MailTrail.note("start #{action_name}")
  end

  def note_failure(error)
    MailTrail.note("failed: #{error.message}")
  end
end
