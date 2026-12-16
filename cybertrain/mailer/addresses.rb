# Display names and the Cc, Bcc and Reply-To lists of Cybertrain::Mailer
# (docs/design.md D156): parsing an address list ("Ada <ada@x>, b@y"),
# the bare addresses SMTP's envelope takes, and the header forms (a name
# quoted, or RFC 2047-encoded when it is not ASCII). The bare address is
# checked as before (Mailer.address_problem); a name may not hold CR, LF
# or NUL and must be UTF-8.

module Cybertrain
  class Mailer
    # The longest display name taken, in bytes.
    MAX_NAME_BYTES = 200

    # `"Ada Lovelace <ada@example.com>"`, quoted when the name needs it,
    # as Rails' email_address_with_name; the address alone for a blank
    # name.
    # @param address [String]
    # @param name [String]
    # @return [String]
    # @api public
    def self.email_address_with_name(address, name)
      bare = address.to_s.strip
      text = name.to_s.strip
      return bare if text.empty?

      "#{Mailer.quoted_name(text)} <#{bare}>"
    end

    # The items of an address list, split at commas outside quotes and
    # angle brackets, each stripped; none for "".
    # @return [Array<String>]
    def self.address_items(list)
      items = Array.new(0) { "" }
      text = list.to_s
      current = +""
      quoted = false
      angle = false
      escaped = false
      text.each_char do |ch|
        if escaped
          current << ch
          escaped = false
        elsif ch == "\\" && quoted
          current << ch
          escaped = true
        elsif ch == "\"" && !angle
          quoted = !quoted
          current << ch
        elsif ch == "<" && !quoted
          angle = true
          current << ch
        elsif ch == ">" && !quoted
          angle = false
          current << ch
        elsif ch == "," && !quoted && !angle
          item = current.strip
          items << item unless item.empty?
          current = +""
        else
          current << ch
        end
      end
      raise ArgumentError, "an address list has an unclosed quote or <" if quoted || angle

      last = current.strip
      items << last unless last.empty?
      items
    end

    # The bare address of an item ("ada@x" of "Ada <ada@x>").
    def self.bare_address(item)
      open = item.rindex("<")
      return item if open.nil?

      close = item.index(">", open).to_i
      item[open + 1, close - open - 1].to_s.strip
    end

    # The display name of an item, unquoted ("" for a bare address).
    def self.display_name(item)
      open = item.rindex("<")
      return "" if open.nil?

      name = item[0, open].to_s.strip
      if name.start_with?("\"") && name.end_with?("\"") && name.size >= 2
        inner = name[1, name.size - 2].to_s
        out = +""
        escaped = false
        inner.each_char do |ch|
          if escaped
            out << ch
            escaped = false
          elsif ch == "\\"
            escaped = true
          else
            out << ch
          end
        end
        return out
      end
      name
    end

    # Raises ArgumentError unless item is an address or `Name <address>`
    # with nothing after the ">".
    def self.check_mailbox(item, field)
      open = item.rindex("<")
      unless open.nil?
        close = item.index(">", open)
        if close.nil? || close != item.size - 1
          raise ArgumentError, "the #{field} address has text after its <...> part or no closing >"
        end

        name = Mailer.display_name(item)
        problem = Mailer.name_problem(name)
        raise ArgumentError, "the #{field} display name #{problem}" unless problem.empty?
      end
      Mailer.check_address(Mailer.bare_address(item), field)
      nil
    end

    # "" when a display name is acceptable, else why not.
    def self.name_problem(name)
      return "is longer than #{MAX_NAME_BYTES} bytes" if name.bytesize > MAX_NAME_BYTES
      return "is not valid UTF-8" unless Mailer.utf8?(name)

      name.each_byte { |b| return "contains CR, LF or NUL" if b == 13 || b == 10 || b == 0 }
      ""
    end

    # The checked items of a list (`field` names it in errors); at most
    # MAX_RECIPIENTS.
    # @return [Array<String>]
    def self.mailboxes(list, field)
      items = Mailer.address_items(list)
      items.each { |item| Mailer.check_mailbox(item, field) }
      raise ArgumentError, "more than #{MAX_RECIPIENTS} #{field} addresses" if items.size > MAX_RECIPIENTS

      items
    end

    # The header form of an item: the bare address, or the name (quoted
    # or RFC 2047-encoded) and the address in <>.
    def self.header_mailbox(item)
      bare = Mailer.bare_address(item)
      name = Mailer.display_name(item)
      return bare if name.empty?

      "#{Mailer.header_name(name)} <#{bare}>"
    end

    # A display name for a header: as it is when it is atoms and spaces,
    # quoted when it has specials, encoded words when it is not ASCII.
    def self.header_name(name)
      ascii = true
      name.each_byte { |b| ascii = false if b >= 127 || b < 32 }
      return Mailer.quoted_name(name) if ascii

      out = +""
      n = name.bytesize
      start = 0
      while start < n
        stop = start + ENCODED_WORD_BYTES
        if stop >= n
          stop = n
        else
          stop -= 1 while stop > start && (name.getbyte(stop) & 0xC0) == 0x80
        end
        out << " " unless out.empty?
        out << "=?UTF-8?B?" << Base64.strict_encode64(name.byteslice(start, stop - start).to_s) << "?="
        start = stop
      end
      out
    end

    # name, or name in double quotes (with " and \ escaped) when it holds
    # an RFC 5322 special.
    def self.quoted_name(name)
      plain = true
      name.each_byte { |b| plain = false if Mailer.special_byte?(b) || b == 64 || b == 46 }
      return name if plain && name.index("=?").nil?

      out = +"\""
      name.each_char do |ch|
        out << "\\" if ch == "\"" || ch == "\\"
        out << ch
      end
      out << "\""
      out
    end

    # "Cc: a, \"B\" <b@x>\r\n", folded as To is; "" for no items.
    def self.address_header(label, items)
      return "" if items.empty?

      forms = Array.new(0) { "" }
      items.each { |item| forms << Mailer.header_mailbox(item) }
      out = String.new
      out << label << ": "
      width = label.bytesize + 2
      i = 0
      while i < forms.size
        form = forms[i]
        if i > 0
          if width + 2 + form.bytesize > 78
            out << ",\r\n "
            width = 1
          else
            out << ", "
            width += 2
          end
        end
        out << form
        width += form.bytesize
        i += 1
      end
      out << "\r\n"
      out
    end

    # The Cc and Reply-To headers of a message ("" without either). Bcc is
    # never written.
    def self.extra_headers(cc, reply_to)
      out = String.new
      out << Mailer.address_header("Cc", Mailer.mailboxes(cc, "cc"))
      out << Mailer.address_header("Reply-To", Mailer.mailboxes(reply_to, "reply_to"))
      out
    end

    # The envelope's recipients: the bare addresses of to, cc and bcc, at
    # least one and at most MAX_RECIPIENTS.
    # @return [Array<String>]
    def self.envelope_recipients(to, cc, bcc)
      list = Array.new(0) { "" }
      Mailer.mailboxes(to, "to").each { |item| list << Mailer.bare_address(item) }
      Mailer.mailboxes(cc, "cc").each { |item| list << Mailer.bare_address(item) }
      Mailer.mailboxes(bcc, "bcc").each { |item| list << Mailer.bare_address(item) }
      raise ArgumentError, "no recipient (to:, cc: and bcc: are empty)" if list.empty?
      raise ArgumentError, "more than #{MAX_RECIPIENTS} recipients" if list.size > MAX_RECIPIENTS

      list
    end

    # Rails' register_interceptor: `klass.delivering_email(message)` runs
    # before every delivery (deliver_now, the deliver_later job, and the
    # test deliveries), in order; it may change the message's mail_ fields
    # or set mail_perform_deliveries to false.
    # @param klass [Class] answers `self.delivering_email(message)`
    # @return [nil]
    # @api public
    def self.register_interceptor(klass)
      @interceptors << klass
      nil
    end

    # Rails' register_observer: `klass.delivered_email(message)` runs after
    # each delivery that sent (or stored) the message.
    # @param klass [Class] answers `self.delivered_email(message)`
    # @return [nil]
    # @api public
    def self.register_observer(klass)
      @observers << klass
      nil
    end

    def self.run_interceptors(message)
      @interceptors.each { |k| k.delivering_email(message) }
      nil
    end

    def self.run_observers(message)
      @observers.each { |k| k.delivered_email(message) }
      nil
    end

    @interceptors = []
    @observers = []
  end
end
