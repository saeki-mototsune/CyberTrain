# Cybertrain::Mailer's :log delivery method (docs/design.md D254): the mail
# written to the log instead of sent, so that in development a sign-in or
# reset link can be followed without an SMTP server. Required by
# cybertrain/mailer.rb.
require "cybertrain/logger"

module Cybertrain
  class Mailer
    # Writes a checked message to the log at info, tagged `mail`, and
    # answers {LOGGED_REPLY}. A log line holds no line feed (the text format
    # writes one as `\n`, which would glue a link to the text after it), so
    # each line of the body is a line of the log.
    # @param message [MailMessage]
    # @param sender [String] the sender used
    # @param text [String] the text body, from {.normalize_body}
    # @return [String]
    def self.log_delivery(message, sender, text)
      lines = Mailer.delivery_lines(message, sender, text)
      Cybertrain.logger.tagged("mail") do
        lines.each { |line| Cybertrain.logger.info(line) }
      end
      LOGGED_REPLY
    end

    # What {.log_delivery} logs. The HTML body only when there is no text
    # one: a link is easier to read, and to copy, from the text.
    # @return [Array<String>]
    def self.delivery_lines(message, sender, text)
      lines = ["Mail logged, not sent (mail_delivery_method :log)", "From: #{sender}"]
      lines << "To: #{message.mail_to}" unless message.mail_to.empty?
      lines << "Cc: #{message.mail_cc}" unless message.mail_cc.empty?
      lines << "Bcc: #{message.mail_bcc}" unless message.mail_bcc.empty?
      lines << "Subject: #{message.mail_subject}"
      message.mail_headers.each { |name, text| lines << "#{name}: #{text}" }
      message.mail_attachments.each do |a|
        size = a.attachment_content.bytesize
        lines << "Attachment: #{a.attachment_filename} (#{a.attachment_mime_type}, #{size} bytes)"
      end
      html_only = text.strip.empty? && !message.mail_html.empty?
      lines << (html_only ? "Body (HTML):" : "Body:")
      body = html_only ? Mailer.normalize_body(message.mail_html) : text
      body.split("\r\n").each { |line| lines << line }
      lines
    end
  end
end
