# The code that shows an address is the reader's (cybertrain generate oauth):
# its HTML is app/views/mail/_oauth_code.html.erb, its words are in
# config/locales/oauth.*.yml.
#
# Written by the generator; it is yours to change.
module OauthMailer
  def self.confirmation_code(address, code)
    html = Cybertrain::Views.render_mail("mail/oauth_code", code: code)
    text = +""
    text << I18n.t("mail.oauth_code.intro") << "\n\n" << code << "\n\n"
    text << I18n.t("mail.oauth_code.ignore") << "\n"
    subject = I18n.t("oauth_mailer.confirmation_code.subject")
    Cybertrain::MailMessage.new(to: address, subject: subject, body: text, html: html)
  end
end
