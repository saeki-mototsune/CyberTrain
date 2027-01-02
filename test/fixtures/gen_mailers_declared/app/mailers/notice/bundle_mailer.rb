# Named inside a class of the application, its views under the appended path.
class Notice::BundleMailer < ApplicationMailer
  include Mailers::Unsubscribable

  default to: -> { @recipient }

  def news(recipient, *rest, **options)
    @recipient = recipient
    @token = "t#{rest.size}#{options.size}"
    mail subject: default_i18n_subject(name: recipient)
  end
end
