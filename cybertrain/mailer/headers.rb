# The headers a mail names itself (docs/design.md D292): what
# `headers["List-Unsubscribe"] = "<https://...>"` in a mailer and
# {Cybertrain::MailMessage#set_header} take, and how they are written.
# Required by cybertrain/mailer.rb.

module Cybertrain
  class Mailer
    # The longest word of a header's value, in bytes: a line may have 998
    # (RFC 5322 2.1.1), and only a space can end one.
    MAX_HEADER_WORD = 900
    MAX_HEADER_NAME = 76
    # The headers the message's parts decide.
    WRITTEN_HEADERS = %w[mime-version content-type content-transfer-encoding content-disposition content-id
                         bcc].freeze
    # Those whose value is a list of Message-IDs, each written in <>.
    ID_HEADERS = %w[message-id in-reply-to references].freeze

    # A header's name as it is written: a Symbol's or a lower-case one in
    # capitals (`:in_reply_to` and "in-reply-to" are "In-Reply-To"), any other
    # as given.
    # @return [String]
    def self.header_title(name)
      text = name.to_s.tr("_", "-")
      return "Message-ID" if text.downcase == "message-id"
      return text unless text == text.downcase

      words = Array.new(0) { "" }
      text.split("-").each { |word| words << word.capitalize }
      words.join("-")
    end

    # What a header or an address option is given, as text: an Array's items
    # joined by commas without the blank ones, a Time as the Date header has
    # it, "" for nil.
    # @return [String]
    def self.header_value(value)
      return "" if value.nil?
      return Mailer.date_header(value) if value.is_a?(Time)
      return value.to_s unless value.is_a?(Array)

      items = Array.new(0) { "" }
      value.each do |item|
        text = item.to_s
        items << text unless text.strip.empty?
      end
      items.join(", ")
    end

    # "<a@x> <b@x>" of "a@x, <b@x>".
    def self.message_ids(text)
      ids = Array.new(0) { "" }
      text.tr(",", " ").split(" ").each { |id| ids << (id.start_with?("<") ? id : "<#{id}>") }
      ids.join(" ")
    end

    # Raises ArgumentError for a name or a value no header can have.
    def self.check_header(name, text)
      if name.empty? || name.bytesize > MAX_HEADER_NAME
        message = "a header needs a name of 1 to #{MAX_HEADER_NAME} characters"
        raise ArgumentError, message
      end
      name.each_byte do |b|
        next unless b <= 32 || b >= 127 || b == 58

        message = "the header name #{name.inspect} has a character other than printable ASCII, or a colon or space"
        raise ArgumentError, message
      end
      if WRITTEN_HEADERS.include?(name.downcase)
        raise ArgumentError, "the header #{name} is written by the mailer (mail takes content_type: and bcc:)"
      end
      raise ArgumentError, "the #{name} header is not valid UTF-8" unless Mailer.utf8?(text)

      text.each_byte do |b|
        raise ArgumentError, "the #{name} header contains CR, LF or NUL" if b == 13 || b == 10 || b == 0
      end
      text.split(" ").each do |word|
        next if word.bytesize <= MAX_HEADER_WORD

        message = "the #{name} header has a word longer than #{MAX_HEADER_WORD} bytes"
        raise ArgumentError, message
      end
      nil
    end

    # "Name: value\r\n", folded at a space before the line would pass 78
    # characters; RFC 2047 words when the value is not printable ASCII.
    def self.header_line(name, text)
      ascii = text.index("=?").nil?
      text.each_byte { |b| ascii = false if (b < 32 && b != 9) || b >= 127 }
      words = ascii ? text.split(" ") : Mailer.encoded_words(text)
      out = String.new
      out << name << ":"
      width = name.bytesize + 1
      words.each_with_index do |word, i|
        if i > 0 && width + 1 + word.bytesize > 78
          out << "\r\n"
          width = 0
        end
        out << " " << word
        width += word.bytesize + 1
      end
      out << "\r\n"
      out
    end

    # `text` as RFC 2047 B-encoded words of at most ENCODED_WORD_BYTES bytes
    # each, split between UTF-8 characters.
    # @return [Array<String>]
    def self.encoded_words(text)
      words = Array.new(0) { "" }
      n = text.bytesize
      start = 0
      while start < n
        stop = Cybertrain::Utf8.utf8_boundary(text, start + ENCODED_WORD_BYTES)
        words << "=?UTF-8?B?#{Base64.strict_encode64(text.byteslice(start, stop - start).to_s)}?="
        start = stop
      end
      words
    end

    # The lines of a message's own headers, checked. Its Date takes the place
    # of the mailer's (Mailer.message_for) and its Return-Path is the
    # envelope's sender only, so neither is among them.
    # @param headers [Hash{String => String}]
    # @return [String]
    def self.own_headers(headers)
      out = String.new
      headers.each do |name, text|
        Mailer.check_header(name, text)
        key = name.downcase
        next if key == "date" || key == "return-path"

        if key == "sender"
          out << Mailer.address_header("Sender", Mailer.mailboxes(text, "sender"))
        else
          out << Mailer.header_line(name, text)
        end
      end
      out
    end

    # What `headers` answers in a mailer: a message's headers by name.
    # @api public
    class MailHeaders
      def initialize(message)
        @message = message
      end

      # The header, nil without one: `headers["To"].to_s`. `"To"`, `"Subject"`
      # and the other names `mail` takes answer what the message has so far.
      # @param name [String, Symbol]
      # @return [MailField, nil]
      # @api public
      def [](name)
        @message[name]
      end

      # Sets a header; nil removes it. An Array is joined by commas.
      # @example
      #   headers["List-Unsubscribe"] = "<#{unsubscribe_url(token)}>"
      # @param name [String, Symbol]
      # @param value [Object]
      # @raise [ArgumentError] for a value with a line break
      # @api public
      def []=(name, value)
        @message.set_header(name, value)
      end
    end
  end
end
