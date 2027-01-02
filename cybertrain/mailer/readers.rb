# A message read and changed by the names of the mail gem, which Rails' own
# messages have (docs/design.md D293): `mail.to`, `mail.subject`,
# `mail.body.encoded`, `mail["X-Entity"]`, `message.to = [...]` in an
# interceptor. Required by cybertrain/mailer.rb.

module Cybertrain
  # What a mail's `body` and its parts' answer.
  # @api public
  class MailBody
    def initialize(text, encoded)
      @text = text
      @encoded = encoded
    end

    # The text; "" for a message of several parts, whose own bodies have it.
    # @return [String]
    # @api public
    def to_s = @text

    # @return [String] as {#to_s}
    # @api public
    def decoded = @text

    # The text with the line ends of mail (CRLF); of a message of several
    # parts all of them, each below its Content-Type.
    # @return [String]
    # @api public
    def encoded = @encoded

    # @return [String]
    # @api public
    def raw_source = @encoded

    # @return [Boolean]
    # @api public
    def include?(text) = @encoded.include?(text)

    # @return [Boolean]
    # @api public
    def match?(pattern) = @encoded.match?(pattern)

    # @return [Boolean]
    # @api public
    def empty? = @encoded.empty?
  end

  # A part of a mail: the text or the HTML one.
  # @api public
  class MailPart
    # @return [String] "text/plain" or "text/html"
    # @api public
    attr_reader :mime_type

    def initialize(mime_type, text)
      @mime_type = mime_type
      @text = text
    end

    # @return [String] "text/html; charset=UTF-8"
    # @api public
    def content_type = "#{@mime_type}; charset=UTF-8"

    # @return [MailBody]
    # @api public
    def body = MailBody.new(@text, MailPart.with_crlf(@text))

    # @return [String]
    # @api public
    def decoded = @text

    def self.with_crlf(text) = text.gsub("\r\n", "\n").gsub("\n", "\r\n")
  end

  # A header read from a mail: `mail["X-Entity"].to_s`.
  # @api public
  class MailField
    # @return [String]
    # @api public
    attr_reader :name

    def initialize(name, text)
      @name = name
      @text = text
    end

    # @return [String]
    # @api public
    def to_s = @text

    # @return [String]
    # @api public
    def value = @text

    # @return [String]
    # @api public
    def decoded = @text
  end

  class MailMessage
    # The message itself, as a mailer's {MailDelivery#message}.
    # @return [MailMessage]
    # @api public
    def message = self

    # @!method to
    # @!method cc
    # @!method bcc
    # @!method from
    # @!method reply_to
    # The addresses, without their display names; nil for none.
    # @return [Array<String>, nil]
    # @api public
    def to = MailMessage.bare_list(@mail_to)
    def cc = MailMessage.bare_list(@mail_cc)
    def bcc = MailMessage.bare_list(@mail_bcc)
    def from = MailMessage.bare_list(@mail_from)
    def reply_to = MailMessage.bare_list(@mail_reply_to)

    # @!method to=(addresses)
    # @!method cc=(addresses)
    # @!method bcc=(addresses)
    # @!method from=(addresses)
    # @!method reply_to=(addresses)
    # @param addresses [String, Array<String>, nil]
    # @example An interceptor
    #   message.to = ["sandbox@example.com"]
    # @api public
    def to=(addresses)
      set_header("To", addresses)
    end

    def cc=(addresses)
      set_header("Cc", addresses)
    end

    def bcc=(addresses)
      set_header("Bcc", addresses)
    end

    def from=(addresses)
      set_header("From", addresses)
    end

    def reply_to=(addresses)
      set_header("Reply-To", addresses)
    end

    # @return [String, nil]
    # @api public
    def subject = @mail_subject.empty? ? nil : @mail_subject

    # @param text [String]
    # @api public
    def subject=(text)
      @mail_subject = text.to_s
    end

    # The text of a mail of one part; `body.encoded` has every part's.
    # @return [MailBody]
    # @api public
    def body
      return MailBody.new("", encoded_parts) if multipart?

      text = @mail_body.empty? ? @mail_html : @mail_body
      MailBody.new(text, MailPart.with_crlf(text))
    end

    # Makes the mail one of plain text.
    # @param text [String]
    # @api public
    def body=(text)
      @mail_html = ""
      @mail_body = text.to_s
    end

    # Whether the mail has more than one part: a text and an HTML one, or an
    # attachment.
    # @return [Boolean]
    # @api public
    def multipart? = !@mail_attachments.empty? || !(@mail_html.empty? || @mail_body.empty?)

    # The HTML part, and the text one, of a mail of several parts; nil
    # without, as for a mail that is HTML alone.
    # @return [MailPart, nil]
    # @api public
    def html_part = multipart? && !@mail_html.empty? ? MailPart.new("text/html", @mail_html) : nil

    # @return [MailPart, nil]
    # @api public
    def text_part = multipart? && !@mail_body.empty? ? MailPart.new("text/plain", @mail_body) : nil

    # @return [String] "multipart/alternative", "text/html", ...
    # @api public
    def mime_type
      return "multipart/mixed" unless @mail_attachments.empty?
      return "multipart/alternative" if multipart?

      @mail_html.empty? ? "text/plain" : "text/html"
    end

    # @return [String]
    # @api public
    def content_type = "#{mime_type}; charset=UTF-8"

    # The files, by name or in order.
    # @example
    #   mail.attachments["terms.pdf"].decoded
    #   mail.attachments.size
    # @return [Mailer::Attachments]
    # @api public
    def attachments = Mailer::Attachments.new(@mail_attachments)

    # A header by its name, nil without one.
    # @example
    #   mail["List-Unsubscribe"].to_s
    # @return [MailField, nil]
    # @api public
    def [](name)
      text = header_text(name)
      text.nil? ? nil : MailField.new(Mailer.header_title(name), text)
    end

    # As {#set_header}.
    # @api public
    def []=(name, value)
      set_header(name, value)
    end

    # The headers by name, to read and to set.
    # @return [Mailer::MailHeaders]
    # @api public
    def header = Mailer::MailHeaders.new(self)

    # The id without its <>, nil without the header.
    # @return [String, nil]
    # @api public
    def message_id = header_ids("Message-ID").first

    # The ids without their <>: one as a String, several as an Array.
    # @return [String, Array<String>, nil]
    # @api public
    def in_reply_to = MailMessage.one_or_all(header_ids("In-Reply-To"))

    # @return [String, Array<String>, nil]
    # @api public
    def references = MailMessage.one_or_all(header_ids("References"))

    # @return [Boolean] false: delivering sends nothing
    # @api public
    def perform_deliveries = @mail_perform_deliveries

    # @param value [Boolean]
    # @api public
    def perform_deliveries=(value)
      @mail_perform_deliveries = value ? true : false
    end

    def header_ids(name)
      header_text(name).to_s.split(" ").map { |id| id.delete_prefix("<").delete_suffix(">") }
    end

    # Every part as `body.encoded` has it, without the attachments' bytes.
    def encoded_parts
      out = +""
      [["text/plain", @mail_body], ["text/html", @mail_html]].each do |pair|
        next if pair[1].empty?

        out << "--part\r\nContent-Type: " << pair[0] << "; charset=UTF-8\r\n\r\n"
        out << MailPart.with_crlf(pair[1]) << "\r\n"
      end
      @mail_attachments.each do |file|
        out << "--part\r\nContent-Type: " << file.attachment_mime_type << "; filename="
        out << file.attachment_filename << "\r\n\r\n"
      end
      out << "--part--\r\n"
      out
    end

    def self.bare_list(text)
      return nil if text.empty?

      Mailer.address_items(text).map { |item| Mailer.bare_address(item) }
    end

    def self.one_or_all(ids)
      ids.size > 1 ? ids : ids.first
    end
  end
end
